import Foundation
import Darwin
import SignalboxCore
import Testing
@testable import SignalboxWorker
// The recovery journal, a kept receipt and an owner record must survive a power loss once they are written
// (B-38). A power loss cannot be made in a test, so these tests record the calls a write makes and check their
// order: the new file is flushed through the drive's own cache before it is renamed into place, and its folder
// is flushed after. Everything is written in an owned scratch folder; no real journal or owner record is touched.

/// An owned scratch area. Storage roots must be canonical and BuildDrive is a link, so it is resolved first.
private final class Scratch {
    let root: String
    private var made = 0
    init() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-durable-file-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
    func folder() throws -> URL {
        made += 1
        let path = root + "/folder-" + String(made)
        guard mkdir(path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

/// The real calls, each written down before it is made, and any of them refused on request.
private final class Recorder: @unchecked Sendable {
    enum Call: Hashable, CustomStringConvertible {
        case fullSync(String), sync(String), rename(String, String)
        var description: String {
            switch self {
            case .fullSync(let what): "F_FULLFSYNC " + what
            case .sync(let what): "fsync " + what
            case .rename(let from, let to): "rename " + from + " -> " + to
            }
        }
    }
    private let lock = NSLock()
    private var made: [Call] = []
    /// Answered with -1 and `errno` set, without making the call.
    private let refused: Set<Call>
    init(refusing refused: Set<Call> = []) { self.refused = refused }
    var calls: [Call] { lock.lock(); defer { lock.unlock() }; return made }

    /// A temporary file is "temporary", the folder is "folder", and a record is its own name.
    private static func label(_ name: String) -> String {
        name.hasPrefix(".") ? "temporary" : name.hasPrefix("folder-") ? "folder" : name
    }
    private static func label(_ descriptor: Int32) -> String {
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &path) == 0 else { return "unknown" }
        return label((String(cString: path) as NSString).lastPathComponent)
    }
    private func make(_ call: Call, _ real: () -> Int32) -> Int32 {
        lock.lock(); made.append(call); lock.unlock()
        guard !refused.contains(call) else { errno = EIO; return -1 }
        return real()
    }
    var durable: DurableFile {
        .init(calls: .init(fullSync: { fd in self.make(.fullSync(Self.label(fd))) { DurableFile.system.calls.fullSync(fd) } },
                           sync: { fd in self.make(.sync(Self.label(fd))) { DurableFile.system.calls.sync(fd) } },
                           rename: { folder, from, to in
                               self.make(.rename(Self.label(from), Self.label(to))) { DurableFile.system.calls.rename(folder, from, to) } }))
    }
}

private func names(_ url: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
private func mode(_ path: String) -> mode_t {
    var info = stat()
    return lstat(path, &info) == 0 ? info.st_mode & 0o7777 : 0
}
private let receiptName = "receipt-" + EvidenceReceipt.reference(header) + ".json"
private let header = Data(#"{"receipt":"durable"}"#.utf8)
private let first = RecoveryRecord(controller: AdmissionFixture.controller)
private var second: RecoveryRecord {
    var record = first
    record.admission = .draining
    return record
}

/// The order every durable replacement makes, with `refused` calls answered by the fallback.
private func durable(_ name: String, fallingBack: Bool = false) -> [Recorder.Call] {
    func flush(_ what: String) -> [Recorder.Call] { fallingBack ? [.fullSync(what), .sync(what)] : [.fullSync(what)] }
    return flush("temporary") + [.rename("temporary", name)] + flush("folder")
}
private let refusingFullSync: Set<Recorder.Call> = [.fullSync("temporary"), .fullSync("folder")]

@Suite struct DurableFileTests {
    private let scratch: Scratch
    init() throws { scratch = try Scratch() }

    @Test func theJournalIsFlushedThroughTheDriveBeforeItsRenameAndItsFolderAfter() throws {
        let recorder = Recorder()
        let journal = try RecoveryJournal(directory: try scratch.folder(), durable: recorder.durable)
        try journal.store(first)
        #expect(recorder.calls == durable(RecoveryJournal.fileName), "\(recorder.calls)")
        #expect(try journal.load() == first)
    }

    @Test func aKeptReceiptIsFlushedTheSameWay() throws {
        let recorder = Recorder()
        let journal = try RecoveryJournal(directory: try scratch.folder(), durable: recorder.durable)
        try journal.keep(reference: EvidenceReceipt.reference(header), header: header)
        #expect(recorder.calls == durable(receiptName), "\(recorder.calls)")
        #expect(journal.header(EvidenceReceipt.reference(header)) == header)
    }

    @Test func anOwnerRecordIsFlushedTheSameWay() throws {
        let recorder = Recorder()
        let fd = try #require(try OwnerEnrolment.openDirectory(try scratch.folder(), create: false))
        defer { close(fd) }
        try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("owner\n".utf8), durable: recorder.durable)
        #expect(recorder.calls == durable(OwnerEnrolment.enrollmentName), "\(recorder.calls)")
        #expect(try OwnerEnrolment.read(fd, OwnerEnrolment.enrollmentName) == Data("owner\n".utf8))
    }

    @Test func aFileSystemThatRefusesAFullSyncFallsBackToFsync() throws {
        let journaling = Recorder(refusing: refusingFullSync)
        let journal = try RecoveryJournal(directory: try scratch.folder(), durable: journaling.durable)
        try journal.store(first)
        #expect(journaling.calls == durable(RecoveryJournal.fileName, fallingBack: true), "\(journaling.calls)")
        #expect(try journal.load() == first)

        let keeping = Recorder(refusing: refusingFullSync)
        let keeper = try RecoveryJournal(directory: try scratch.folder(), durable: keeping.durable)
        try keeper.keep(reference: EvidenceReceipt.reference(header), header: header)
        #expect(keeping.calls == durable(receiptName, fallingBack: true), "\(keeping.calls)")

        let owning = Recorder(refusing: refusingFullSync)
        let fd = try #require(try OwnerEnrolment.openDirectory(try scratch.folder(), create: false))
        defer { close(fd) }
        try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("owner\n".utf8), durable: owning.durable)
        #expect(owning.calls == durable(OwnerEnrolment.enrollmentName, fallingBack: true), "\(owning.calls)")
    }

    @Test func aFileThatCannotBeFlushedIsReportedAndLeavesThePreviousRecordReadable() throws {
        let failing: Set<Recorder.Call> = [.fullSync("temporary"), .sync("temporary")]
        let folder = try scratch.folder()
        do {
            let journal = try RecoveryJournal(directory: folder)
            try journal.store(first)
        }
        let recorder = Recorder(refusing: failing)
        let journal = try RecoveryJournal(directory: folder, durable: recorder.durable)
        #expect(throws: JournalFailure.storage) { try journal.store(second) }
        #expect(!recorder.calls.contains(.rename("temporary", RecoveryJournal.fileName)), "\(recorder.calls)")
        #expect(try journal.load() == first)
        #expect(throws: JournalFailure.storage) { try journal.keep(reference: EvidenceReceipt.reference(header), header: header) }
        #expect(journal.header(EvidenceReceipt.reference(header)) == nil)
        #expect(names(folder) == [RecoveryJournal.fileName, RecoveryJournal.lockName].sorted())

        let owner = try scratch.folder()
        let fd = try #require(try OwnerEnrolment.openDirectory(owner, create: false))
        defer { close(fd) }
        try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("old\n".utf8))
        #expect(throws: OwnerEnrolment.Refusal.storage) {
            try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("new\n".utf8), durable: Recorder(refusing: failing).durable)
        }
        #expect(try OwnerEnrolment.read(fd, OwnerEnrolment.enrollmentName) == Data("old\n".utf8))
        #expect(names(owner) == [OwnerEnrolment.enrollmentName])
    }

    @Test func aFolderThatCannotBeFlushedIsReported() throws {
        let failing: Set<Recorder.Call> = [.fullSync("folder"), .sync("folder")]
        let journal = try RecoveryJournal(directory: try scratch.folder(), durable: Recorder(refusing: failing).durable)
        #expect(throws: JournalFailure.storage) { try journal.store(first) }
        #expect(throws: JournalFailure.storage) { try journal.keep(reference: EvidenceReceipt.reference(header), header: header) }

        let fd = try #require(try OwnerEnrolment.openDirectory(try scratch.folder(), create: false))
        defer { close(fd) }
        #expect(throws: OwnerEnrolment.Refusal.storage) {
            try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("owner\n".utf8), durable: Recorder(refusing: failing).durable)
        }
    }

    @Test func recordsWrittenWithTheSystemCallsArePrivateAndLeaveNothingBehind() throws {
        let folder = try scratch.folder()
        let journal = try RecoveryJournal(directory: folder)
        try journal.store(first)
        try journal.store(second)
        try journal.keep(reference: EvidenceReceipt.reference(header), header: header)
        #expect(try journal.load() == second)
        #expect(names(folder) == [RecoveryJournal.fileName, RecoveryJournal.lockName, receiptName].sorted())
        #expect(mode(folder.path + "/" + RecoveryJournal.fileName) == 0o600)
        #expect(mode(folder.path + "/" + receiptName) == 0o600)
        #expect(mode(folder.path) == 0o700)

        let owner = try scratch.folder()
        let fd = try #require(try OwnerEnrolment.openDirectory(owner, create: false))
        defer { close(fd) }
        try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("old\n".utf8))
        try OwnerEnrolment.put(fd, OwnerEnrolment.enrollmentName, Data("new\n".utf8))
        #expect(try OwnerEnrolment.read(fd, OwnerEnrolment.enrollmentName) == Data("new\n".utf8))
        #expect(names(owner) == [OwnerEnrolment.enrollmentName])
        #expect(mode(owner.path + "/" + OwnerEnrolment.enrollmentName) == 0o600)
        #expect(mode(owner.path) == 0o700)
    }
}
