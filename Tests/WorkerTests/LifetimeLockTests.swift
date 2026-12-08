import Foundation
import Darwin
import Testing
@testable import SignalboxWorker

// The journal and the artifact cache each hold a lock for as long as their owner lives, and the next owner is
// refused while it is held. These tests are about the moment one owner goes and the next arrives while this
// process is starting a child: a child being started holds, for a moment, a copy of everything its parent has
// open, and a lock that a copy can keep alive is still held after its owner has let go (B-08).

/// An owned scratch area. Storage roots must be canonical and BuildDrive is a link, so it is resolved first.
private final class Scratch {
    let root: String
    init() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-lifetime-lock-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
    func directory(_ name: String) throws -> URL {
        guard mkdir(root + "/" + name, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return URL(fileURLWithPath: root + "/" + name, isDirectory: true)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var stored = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return stored }
    func add() { lock.lock(); stored += 1; lock.unlock() }
}

/// Starts `/usr/bin/true` and waits for it to leave. It asks for every descriptor to be closed in the child, as
/// carefully as a child can be started, and the child still holds its copies until it becomes that program.
/// `waiting` makes the child open each path for reading, in order, before it does: opening a FIFO for reading
/// waits for a writer, so the child stays half made for as long as the caller likes.
@discardableResult private func startChild(waiting: [(descriptor: Int32, path: String)] = []) -> Bool {
    var actions: posix_spawn_file_actions_t?
    var attributes: posix_spawnattr_t?
    guard posix_spawn_file_actions_init(&actions) == 0 else { return false }
    defer { posix_spawn_file_actions_destroy(&actions) }
    guard posix_spawnattr_init(&attributes) == 0 else { return false }
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT))
    for entry in waiting { posix_spawn_file_actions_addopen(&actions, entry.descriptor, entry.path, O_RDONLY, 0) }
    let name = strdup("true")
    defer { free(name) }
    var child: pid_t = 0, status: Int32 = 0
    guard posix_spawn(&child, "/usr/bin/true", &actions, &attributes, [name, nil], [nil]) == 0 else { return false }
    while waitpid(child, &status, 0) < 0, errno == EINTR {}
    return true
}

/// One child of this process held half made: it exists and has its copies of this process's descriptors, and it
/// has not yet become the program it was started to be. `hold` returns only once that is so, and it stays so
/// until `release`.
private final class HalfMadeChild: @unchecked Sendable {
    private let announce: String, wait: String
    /// Two descriptors of this object's own. The child's FIFOs take their numbers, so they can never land on,
    /// and so close, the child's copy of the lock under test.
    private let places: [Int32]
    private let lock = NSLock()
    private var writers: [Int32] = [], started = false, finished = false

    init(beside root: String) throws {
        let name = UUID().uuidString
        announce = root + "/announce-" + name; wait = root + "/wait-" + name
        places = [open("/dev/null", O_RDONLY | O_CLOEXEC), open("/dev/null", O_RDONLY | O_CLOEXEC)]
        guard places.allSatisfy({ $0 >= 0 }), mkfifo(announce, 0o600) == 0, mkfifo(wait, 0o600) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
    deinit {
        release()
        for descriptor in places where descriptor >= 0 { close(descriptor) }
        unlink(announce); unlink(wait)
    }
    /// True once the child has become its program and left, or could not be started.
    var hasLeft: Bool { lock.lock(); defer { lock.unlock() }; return finished }

    /// A FIFO opens for writing without waiting only once someone is waiting to read it.
    private func wake(_ path: String) -> Bool {
        let writer = open(path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
        guard writer >= 0 else { return false }
        lock.lock(); writers.append(writer); lock.unlock()
        return true
    }
    func hold() throws {
        lock.lock(); started = true; lock.unlock()
        Thread.detachNewThread { [self] in
            startChild(waiting: [(places[0], announce), (places[1], wait)])
            lock.lock(); finished = true; lock.unlock()
        }
        // The child reaches its first FIFO after it has its copies, and cannot pass the second until `release`.
        let until = Date().addingTimeInterval(10)
        while !wake(announce) {
            guard !hasLeft, Date() < until else { throw CocoaError(.fileReadUnknown) }
            usleep(1000)
        }
    }
    func release() {
        lock.lock(); let begun = started; started = false; lock.unlock()
        guard begun else { return }
        let until = Date().addingTimeInterval(10)
        var announced = true, waited = false
        while !hasLeft, Date() < until {
            if !announced { announced = wake(announce) }
            if !waited { waited = wake(wait) }
            usleep(1000)
        }
        lock.lock(); let open = writers; writers = []; lock.unlock()
        for writer in open { close(writer) }
    }
}

/// Serialized: each test starts real, harmless child processes, and one holds a child half made.
@Suite(.serialized) struct LifetimeLockTests {
    @Test func aJournalClosedWhileAChildIsStillBeingStartedIsOpenedAgainAtOnce() throws {
        let scratch = try Scratch(), directory = try scratch.directory("journal")
        let child = try HalfMadeChild(beside: scratch.root)
        defer { child.release() }

        var first: RecoveryJournal? = try RecoveryJournal(directory: directory)
        try child.hold()
        // Still one owner at a time, whatever a child is doing.
        #expect(first != nil)
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: directory) }
        first = nil
        // The owner has gone and the child has not. The next lifetime gets the journal, not "held by another".
        let again = try? RecoveryJournal(directory: directory)
        #expect(again != nil, "the journal's lock outlived its owner while a child was being started")
        #expect(!child.hasLeft, "the child was not half made when the journal was reopened, so this showed nothing")
        // And it is the new owner's alone.
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: directory) }
        child.release()
        #expect(child.hasLeft)
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: directory) }
    }

    @Test func anArtifactCacheClosedWhileAChildIsStillBeingStartedIsOpenedAgainAtOnce() throws {
        let scratch = try Scratch(), root = URL(fileURLWithPath: scratch.root + "/cache", isDirectory: true)
        let child = try HalfMadeChild(beside: scratch.root)
        defer { child.release() }
        func refusal() -> ArtifactCacheFailure? {
            do { _ = try ArtifactCache(root: root); return nil } catch { return error as? ArtifactCacheFailure }
        }

        var first: ArtifactCache? = try ArtifactCache(root: root)
        try child.hold()
        #expect(first != nil && refusal() == .occupied)
        first = nil
        let again = try? ArtifactCache(root: root)
        #expect(again != nil, "the cache's lock outlived its owner while a child was being started")
        #expect(!child.hasLeft, "the child was not half made when the cache was reopened, so this showed nothing")
        #expect(refusal() == .occupied)
        child.release()
        #expect(child.hasLeft && refusal() == .occupied)
    }

    /// The shape the full gate failed in: one directory closed and opened again, again and again, while other
    /// threads of the same process start children as fast as they can.
    @Test func aJournalReopenedHundredsOfTimesWhileOtherThreadsStartProcessesIsNeverRefused() throws {
        let scratch = try Scratch(), directory = try scratch.directory("journal")
        let stop = Counter(), started = Counter(), ended = Counter()
        let threads = 3
        for _ in 0..<threads {
            Thread.detachNewThread {
                while stop.value == 0 { if startChild() { started.add() } else { usleep(1000) } }
                ended.add()
            }
        }
        var cycles = 0, refused = 0, other = 0
        let until = Date().addingTimeInterval(20)
        // At least four hundred reopenings, and no fewer than two hundred children started beside them.
        while cycles < 400 || started.value < 200, Date() < until {
            do { _ = try RecoveryJournal(directory: directory) }
            catch JournalFailure.storage { refused += 1 }
            catch { other += 1 }
            cycles += 1
        }
        stop.add()
        let quiet = Date().addingTimeInterval(10)
        while ended.value < threads, Date() < quiet { usleep(1000) }
        #expect(refused == 0, "\(refused) of \(cycles) reopenings were refused while \(started.value) children were started")
        #expect(other == 0 && cycles >= 400 && started.value >= 200 && ended.value == threads)
    }
}
