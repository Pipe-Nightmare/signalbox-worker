import Foundation
import Darwin
import SignalboxCore

// What this service must still know after it has been stopped and started again.
//
// Core's attempt authority is a value in memory, and so were the reservation an attempt held, the processes
// it started and the receipts waiting for the Studio. A restart forgot all of it, which is the one moment it
// matters most: something may still be running, a simulator place may still be taken, and a result may be
// about to arrive from an attempt nobody authorises any more. This file is the record that outlives the
// process. One private file in one private directory, replaced whole and atomically on every change, with an
// exclusive lock held for the service lifetime so two lifetimes can never share it.
//
// It records facts, never permissions. The lease backend's private token is not in it, and no path on this
// Mac is in it. Anything it cannot read back exactly is "unreadable", and unreadable refuses new work. See
// docs/RECOVERY.md.

/// A process an attempt's runner said it started: its leader, and when that leader began.
struct OwnedProcessRecord: Codable, Equatable, Hashable, Sendable {
    let processID: Int32
    /// From the kernel's own record of the process. A different process with the same number has a different one.
    let startMicroseconds: UInt64
}

/// Why an attempt lost its authority. Each is something that happened, never a reading of its tests.
enum FenceReason: String, Codable, Sendable, CaseIterable {
    /// Ninety seconds passed without the controller renewing it.
    case authorizationExpired
    /// The controller cancelled it or gave its partition to another attempt.
    case superseded
    /// The controller came back as a newer instance of itself.
    case controllerChanged
    /// This service stopped while the attempt was running.
    case serviceRestarted
    /// The clock that measures the authorization went backwards.
    case clockUnreliable
    /// Someone at this Mac stopped the attempt. Never the Studio's decision, and never a reading of its tests.
    case operatorStopped
    var label: String {
        switch self {
        case .authorizationExpired: "Authorization expired"
        case .superseded: "Attempt replaced by the Studio"
        case .controllerChanged: "Studio restarted"
        case .serviceRestarted: "Worker service restarted"
        case .clockUnreliable: "Clock went backwards"
        case .operatorStopped: "Stopped on this Mac"
        }
    }
}

/// What became of the simulator place an attempt reserved.
enum ClaimStanding: String, Codable, Sendable, CaseIterable {
    /// Reserved, and nothing has confirmed it was given back.
    case held
    /// The lease backend confirmed it was given back.
    case released
    /// Still held when an earlier run of this service stopped. This run holds no token for it and the
    /// backend must independently reconcile it.
    case stranded
    var label: String {
        switch self {
        case .held: "Simulator place still held"
        case .released: "Simulator place released"
        case .stranded: "Simulator place held by an earlier service run"
        }
    }
}

/// One attempt as it must be remembered: who it was, what it held, how it ended and whether that was cleaned up.
struct JournaledAttempt: Codable, Equatable, Sendable {
    let identity: AttemptIdentity
    /// The service process Core assigned it to. Cleanup can only be confirmed in this exact owner's name.
    let owner: QualifiedProcessIdentity
    /// The reservation and its simulator. The backend's token is deliberately absent.
    let binding: AdmissionBinding
    let manifestDigest: String
    var started: Bool
    /// The authenticated order key. Legacy local records have none.
    var orderID: UUID?
    /// Missing on legacy records. Such a claim stays stranded.
    var grant: PriorGrant?
    /// Audit only. No deadline or permission survives a service restart.
    var renewalSequence: UInt64?
    var finished = false
    var outcome: AttemptOutcome?
    /// Nil when the attempt ended by reporting its own result while Core still held it as current.
    var fence: FenceReason?
    var cleanup = AttemptCleanup.unconfirmed
    var claim = ClaimStanding.held
    var processes: [OwnedProcessRecord] = []
}

struct RecoveryRecord: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version = RecoveryRecord.currentVersion
    /// The paired controller as last presented, epoch included.
    var controller: ControllerIdentity
    /// In the order Core took them.
    var attempts: [JournaledAttempt] = []
    /// What became of every receipt this service took for the Studio, oldest first.
    var receipts: [UploadReport] = []
    /// What someone at this Mac asked of new work: paused, or stopping after current work. Absent means
    /// taking work, which is also how a journal written before there was a pause reads.
    var admission: AttemptAdmission?
}

enum JournalFailure: Error, Equatable {
    /// The directory or the file cannot be used: not private, not this user's, linked, or held by another lifetime.
    case storage
    /// Something is there and it is not a journal this version wrote.
    case unreadable
    /// It holds as many attempts as it may.
    case full
}

final class RecoveryJournal: @unchecked Sendable {
    static let fileName = "recovery.json"
    static let lockName = "recovery.lock"
    static let maximumBytes = 16 << 20
    /// The execution adapter consumes at most this many attempts in one lifetime too.
    static let attemptLimit = 4096
    let directory: String
    let attemptLimit: Int
    private let receiptBytes: Int
    private let lock = NSLock()
    /// Held on the lock file for this instance's lifetime, and let go with it.
    private let ownership: LifetimeLock

    /// `directory` must already be a canonical, private directory of this user. Throws `storage` when it is
    /// not, or when another lifetime of this service still holds it.
    init(directory: URL, attemptLimit: Int = RecoveryJournal.attemptLimit, receiptBytes: Int = EvidenceLimits().headerBytes) throws {
        let path = directory.path
        var info = stat()
        guard ArtifactTree.canonical(path) == path, ArtifactTree.isOwnedDirectory(path), lstat(path, &info) == 0, info.st_mode & 0o077 == 0
        else { throw JournalFailure.storage }
        self.directory = path; self.attemptLimit = attemptLimit; self.receiptBytes = receiptBytes
        guard let held = try? LifetimeLock(path + "/" + Self.lockName, O_RDWR | O_CREAT) else { throw JournalFailure.storage }
        ownership = held
    }

    private func isPrivateFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG && info.st_uid == getuid() && info.st_mode & 0o077 == 0 && info.st_nlink == 1
    }

    /// Nil when nothing has ever been journaled here. Anything present that is not exactly a journal throws.
    func load() throws -> RecoveryRecord? {
        lock.lock(); defer { lock.unlock() }
        let path = directory + "/" + Self.fileName
        var info = stat()
        if lstat(path, &info) != 0 {
            guard errno == ENOENT else { throw JournalFailure.unreadable }
            return nil
        }
        guard isPrivateFile(path), let bytes = try? ArtifactTree.bytes(path, limit: Self.maximumBytes),
              let record = try? JSONDecoder().decode(RecoveryRecord.self, from: bytes), record.version == RecoveryRecord.currentVersion,
              record.attempts.count <= attemptLimit else { throw JournalFailure.unreadable }
        return record
    }

    /// Replaces the journal whole. The old one stays until the new one is complete and on disk.
    func store(_ record: RecoveryRecord) throws {
        guard record.attempts.count <= attemptLimit else { throw JournalFailure.full }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(record) else { throw JournalFailure.storage }
        guard bytes.count <= Self.maximumBytes else { throw JournalFailure.full }
        lock.lock(); defer { lock.unlock() }
        let temporary = directory + "/." + Self.fileName + "." + UUID().uuidString
        guard Self.create(temporary, bytes) else { unlink(temporary); throw JournalFailure.storage }
        guard rename(temporary, directory + "/" + Self.fileName) == 0 else { unlink(temporary); throw JournalFailure.storage }
    }

    private static func create(_ path: String, _ bytes: Data) -> Bool {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { write(descriptor, $0.baseAddress! + offset, bytes.count - offset) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return fsync(descriptor) == 0
    }

    private func receiptPath(_ reference: String) -> String? {
        guard reference.utf8.count == 64, reference.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return directory + "/receipt-" + reference + ".json"
    }

    /// Keeps one receipt's own bytes under the hash of those bytes. Keeping the same one again changes nothing.
    func keep(reference: String, header: Data) throws {
        guard let path = receiptPath(reference), header.count <= receiptBytes, EvidenceReceipt.reference(header) == reference else { throw JournalFailure.storage }
        lock.lock(); defer { lock.unlock() }
        var info = stat()
        if lstat(path, &info) == 0 {
            guard isPrivateFile(path), (try? ArtifactTree.bytes(path, limit: receiptBytes)) == header else { throw JournalFailure.storage }
            return
        }
        let temporary = directory + "/.receipt." + UUID().uuidString
        guard Self.create(temporary, header), rename(temporary, path) == 0 else { unlink(temporary); throw JournalFailure.storage }
    }

    /// A kept receipt's bytes, only when they still hash to the name they were kept under.
    func header(_ reference: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        guard let path = receiptPath(reference), isPrivateFile(path), let bytes = try? ArtifactTree.bytes(path, limit: receiptBytes),
              EvidenceReceipt.reference(bytes) == reference else { return nil }
        return bytes
    }
}
