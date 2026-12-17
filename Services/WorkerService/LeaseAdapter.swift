import Foundation
import CryptoKit
import SignalboxCore
import Darwin

/// The lease backend's own process identity, exactly as it reports it. It is never a
/// caller, menu, frontend or Studio process, and it never travels beyond this service.
struct LeaseOwner: Codable, Equatable, Sendable {
    let machine_id: String
    let execution_uid: UInt32
    let boot_session_id: String
    let pid: Int32
    let process_start: String
}
/// What the service knows about its backend before any reply arrives.
struct LeaseBackendIdentity: Codable, Equatable, Sendable {
    let machine_id: String
    let execution_uid: UInt32
    let process_id: Int32
}
enum AdmissionFailure: Error, Equatable { case unavailable, invalid, ownership, limit, timeout }

/// One long-lived authoritative backend. Calls block; the coordinator owns the serial order.
protocol LeaseBackend: AnyObject, Sendable {
    var identity: LeaseBackendIdentity { get }
    /// One request line without its newline, answered by one reply line without its newline.
    func exchange(_ line: Data) throws -> Data
    func close()
    /// Closes it and returns once its process is gone, so a new backend can prove it gone (B-28).
    func closeAndWait()
}
extension LeaseBackend {
    func closeAndWait() { close() }
}

enum LeaseClient: String, Codable, Sendable { case local, controller }

/// Service-private evidence of an exact grant. A fingerprint cannot be used as a release token.
struct PriorGrant: Codable, Equatable, Sendable {
    let binding: AdmissionBinding
    let owner: LeaseOwner
    let fingerprint: String

    init(binding: AdmissionBinding, owner: LeaseOwner, token: String) {
        self.binding = binding
        self.owner = owner
        fingerprint = SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// API v1. Only the local recovery path may attest cleanup of an earlier grant.
enum LeaseRequest: Equatable, Sendable {
    case acquire(attempt: UUID, udid: UUID, client: LeaseClient, label: String)
    case poll(attempt: UUID)
    case cancel(attempt: UUID, token: String)
    case release(attempt: UUID, token: String)
    case reconcile(PriorGrant)

    func line() throws -> Data {
        let object: [String: Any]
        switch self {
        case .acquire(let attempt, let udid, let client, let label):
            object = ["operation": "acquire", "attempt_id": attempt.uuidString.lowercased(),
                      "udid": udid.uuidString, "client": client.rawValue, "label": label]
        case .reconcile(let grant):
            object = ["operation": "reconcile", "attempt_id": grant.binding.backendAttemptID.uuidString.lowercased(),
                      "udid": grant.binding.resource.localResourceID, "cleanup_confirmed": true,
                      "prior_owner": try JSONSerialization.jsonObject(with: JSONEncoder().encode(grant.owner)),
                      "token_sha256": grant.fingerprint]
        case .poll(let attempt):
            object = ["operation": "poll", "attempt_id": attempt.uuidString.lowercased()]
        case .cancel(let attempt, let token):
            object = ["operation": "cancel", "attempt_id": attempt.uuidString.lowercased(), "token": token]
        case .release(let attempt, let token):
            object = ["operation": "release", "attempt_id": attempt.uuidString.lowercased(), "token": token]
        }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        // The backend reads at most 4096 bytes including the newline.
        guard data.count < LeaseChild.requestLimit, !data.contains(10) else { throw AdmissionFailure.limit }
        return data
    }
}

/// A strictly validated backend reply. Anything unexpected is a failure, never a grant.
struct LeaseReply: Equatable, Sendable {
    enum State: String, Sendable { case queued, granted, blocked, rejected, cancelled, released, quarantined, reconciled }
    let state: State
    let owner: LeaseOwner?
    let token: String?
    let udid: String?
    let order: UInt64?
    let position: UInt64?
    let blockers: [String]
    let reason: String?
    private struct Wire: Decodable {
        let schema_version: Int; let kind: String; let api_version: Int; let state: String
        let owner: LeaseOwner?; let token: String?; let udid: String?
        let order: UInt64?; let position: UInt64?; let blockers: [String]?; let reason: String?
    }
    private static let keys: Set<String> = ["schema_version", "kind", "api_version", "state", "owner", "token",
                                            "udid", "order", "position", "blockers", "reason"]
    static func decode(_ bytes: Data) throws -> LeaseReply {
        guard bytes.count <= LeaseChild.replyLimit else { throw AdmissionFailure.limit }
        guard let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              Set(object.keys).isSubset(of: keys), let wire = try? JSONDecoder().decode(Wire.self, from: bytes),
              wire.schema_version == 1, wire.kind == "worker_admission", wire.api_version == 1,
              let state = State(rawValue: wire.state) else { throw AdmissionFailure.invalid }
        let token = wire.token.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() == $0 ? $0 : nil }
        let udid = wire.udid.flatMap { UUID(uuidString: $0)?.uuidString == $0 ? $0 : nil }
        guard token != nil || wire.token == nil, udid != nil || wire.udid == nil else { throw AdmissionFailure.invalid }
        let owned = wire.owner != nil
        let complete: Bool
        switch state {
        case .queued: complete = owned && token != nil && udid != nil && (wire.order ?? 0) > 0 && (wire.position ?? 0) > 0
        case .granted, .cancelled, .released, .quarantined: complete = owned && token != nil && udid != nil && wire.position == nil
        case .reconciled:
            complete = owned && udid != nil && Set(object.keys) == ["schema_version", "kind", "api_version", "state", "owner", "udid"]
        case .blocked: complete = owned && token == nil
        case .rejected: complete = !owned && token == nil && wire.reason != nil
        }
        guard complete else { throw AdmissionFailure.invalid }
        return .init(state: state, owner: wire.owner, token: token, udid: udid, order: wire.order,
                     position: wire.position, blockers: wire.blockers ?? [], reason: wire.reason)
    }
}

/// Trusted service configuration for the backend's enrollment check. Never a request
/// field, an XPC or network argument, or something this product creates.
struct WorkerEnrollment: Codable, Equatable, Sendable {
    static let context = "worker-one-simulator-v1"
    let machine_id: String
    let execution_uid: UInt32
    let context: String

    /// Check and read the same open file, refusing links anywhere along the path.
    static func read(_ url: URL) throws -> Self {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw AdmissionFailure.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
              info.st_size > 0, info.st_size <= 4096,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: 4097),
              data.count == info.st_size,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys) == ["machine_id", "execution_uid", "context"],
              let enrolled = try? JSONDecoder().decode(Self.self, from: data),
              enrolled.execution_uid == getuid(), enrolled.context == Self.context,
              !enrolled.machine_id.isEmpty else { throw AdmissionFailure.unavailable }
        return enrolled
    }
}

/// The pinned backend as one owned child on owned pipes. A failed exchange closes this
/// child for good: it is not restarted and nothing it may still hold is treated as free.
final class LeaseChild: LeaseBackend, @unchecked Sendable {
    static let requestLimit = 4096
    static let replyLimit = 65_536
    static var enrollmentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Signalbox/worker-enrollment.json")
    }
    struct Launch: Equatable, Sendable {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
        let machineID: String
        /// Where the child's own error output goes, or nowhere. A backend that dies mid-attempt says why
        /// only here: its replies carry no traceback (B-28).
        var log: URL? = nil
    }
    /// The production log: the service's own, under the user's Logs folder, never in the lease root.
    static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SignalboxWorker/lease-backend.log")
    }
    /// Fixed executable, fixed operation, allowlisted environment. Nothing inherited can
    /// name a frontend PID, a capacity override, a simulator command or another lease.
    static func launch(toolRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
                       enrollment: URL = LeaseChild.enrollmentURL, log: URL? = nil,
                       digest: (URL) throws -> String = { SHA256.hash(data: try Data(contentsOf: $0)).map { String(format: "%02x", $0) }.joined() }) throws -> Launch {
        let script = toolRoot.appendingPathComponent("scripts/simulator-lease.py")
        guard (try? digest(script)) == AuthoritativeLeaseObserver.sourceHash else { throw AdmissionFailure.unavailable }
        let enrolled = try WorkerEnrollment.read(enrollment)
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                     arguments: ["-B", script.path, "worker-service", "--enrollment", enrollment.path],
                     environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "PYTHONDONTWRITEBYTECODE": "1",
                                   "HOME": FileManager.default.homeDirectoryForCurrentUser.path],
                     machineID: enrolled.machine_id, log: log)
    }
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var closed = false
    let identity: LeaseBackendIdentity
    /// The longest one lease answer may take. Kept at 30 s by ruling (2026-12-17, B-29): a backend that
    /// stalls this long is a fault to fix at its cause, and the exchange failing ends the attempt.
    static let exchangeLimit: TimeInterval = 30
    init(_ launch: Launch, timeout: TimeInterval = exchangeLimit) throws {
        let incoming = Pipe(), outgoing = Pipe()
        process.executableURL = launch.executable; process.arguments = launch.arguments
        process.environment = launch.environment
        process.standardInput = incoming; process.standardOutput = outgoing
        process.standardError = launch.log.flatMap(Self.errorLog) ?? FileHandle.nullDevice
        input = incoming.fileHandleForWriting; output = outgoing.fileHandleForReading; self.timeout = timeout
        // A vanished child must surface as a refused write, never as a signal to this service.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        do { try process.run() } catch { throw AdmissionFailure.unavailable }
        identity = .init(machine_id: launch.machineID, execution_uid: getuid(), process_id: process.processIdentifier)
    }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed, process.isRunning, line.count < Self.requestLimit, !line.contains(10) else {
            shut(); throw AdmissionFailure.unavailable
        }
        do {
            // Nothing may be waiting before a request is written. A line the backend wrote after
            // its last reply was read would otherwise be taken as the answer to this request.
            var waiting = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
            var ready = poll(&waiting, 1, 0)
            while ready < 0, errno == EINTR { ready = poll(&waiting, 1, 0) }
            if ready != 0 {
                // Unread bytes are refused, not interpreted; a pipe that only hung up is a lost child.
                var byte: UInt8 = 0
                let unread = ready > 0 && waiting.revents & Int16(POLLIN) != 0 && Darwin.read(output.fileDescriptor, &byte, 1) > 0
                throw unread ? AdmissionFailure.invalid : AdmissionFailure.unavailable
            }
            do { try input.write(contentsOf: line + Data([10])) } catch { throw AdmissionFailure.unavailable }
            var bytes = Data(); let deadline = DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000)
            while true {
                let now = DispatchTime.now().uptimeNanoseconds
                guard now < deadline else { throw AdmissionFailure.timeout }
                var descriptor = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&descriptor, 1, Int32(max(1, (deadline - now) / 1_000_000))) > 0 else { throw AdmissionFailure.timeout }
                // read(2) returns what is ready; FileHandle's bounded read waits for the full count
                // or end of file, which a child that keeps its pipe open never supplies.
                var chunk = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(output.fileDescriptor, &chunk, chunk.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw AdmissionFailure.unavailable }
                bytes.append(contentsOf: chunk[..<count])
                if let end = bytes.firstIndex(of: 10) {
                    // Exactly one reply per request; anything after it is not ours to interpret.
                    guard end == bytes.index(before: bytes.endIndex) else { throw AdmissionFailure.invalid }
                    return Data(bytes.dropLast())
                }
                guard bytes.count <= Self.replyLimit else { throw AdmissionFailure.limit }
            }
        } catch { shut(); throw error }
    }
    func close() { lock.lock(); shut(); lock.unlock() }
    /// Appends, after a line naming when the child started; kept under a megabyte by starting it again.
    private static func errorLog(_ url: URL) -> FileHandle? {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        if size > 1_048_576 { try? FileManager.default.removeItem(at: url) }
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return nil }
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return nil }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data("--- lease backend started \(ISO8601DateFormatter().string(from: Date()))\n".utf8))
        return handle
    }
    /// Only this exact child: asked to stop, then, if it is still there after five seconds, killed.
    func closeAndWait() {
        lock.lock(); shut(); lock.unlock()
        for _ in 0..<100 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        for _ in 0..<40 where process.isRunning { Thread.sleep(forTimeInterval: 0.05) }
    }
    private func shut() {
        guard !closed else { return }; closed = true
        try? input.close(); try? output.close()
        // Only this exact child. No search, no resource cleanup, no other process signalled.
        if process.isRunning { process.terminate() }
    }
    deinit { shut() }
}

// MARK: Owner enrolment (S-44)

/// This Mac's local owner setup: the three private records the pinned scripts read before they admit or
/// execute anything. The service writes them for itself, from facts it reads on this Mac, when its owner asks
/// through the signed local client. No value comes from a request, a fixture, the Studio or another Mac, and
/// the host's capacity policy is only read: choosing `simulator_slots=1` stays the owner's own edit.
///
/// The record shapes are claude-config's, at the pins this product holds: `worker-enrollment.json` is what
/// `simulator-lease.py worker-service --enrollment` reads; `worker-admission.json` and
/// `worker-unit-execution.json` are what `worker-unit-process.py` reads before it starts a test
/// (`scripts/PreparedArtifacts/UNIT-EXECUTION.md`, "Authority").
struct OwnerEnrolment: Sendable {
    static let enrollmentName = "worker-enrollment.json"
    static let admissionName = "worker-admission.json"
    static let executionName = "worker-unit-execution.json"
    static let executionAPI = "verifier-unit-owner-v1"
    static let ownerKind = "native-worker"
    static let recordLimit = 4096
    static let executableLimit = 64 * 1024 * 1024

    /// Facts of this Mac and of the running service, read locally.
    struct Host: Equatable, Sendable {
        /// The hardware platform UUID the lease backend checks (F-03). Never Core's installation.
        let hardware: String
        let user: UInt32
        /// Core's installation identity, which the Studio knows this Worker by. Never the hardware.
        let installation: UUID
        /// The running service's own executable: canonical, as `ps` reports the owner.
        let executable: URL
    }

    /// Where the records live and the places they name.
    struct Places: Equatable, Sendable {
        let directory: URL
        let toolRoot: URL
        let leaseRoot: URL
        let policy: URL
        var enrollment: URL { directory.appendingPathComponent(OwnerEnrolment.enrollmentName) }
        /// What the backend this service starts reads: its fixed environment names no other root or policy.
        static var production: Places {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let tools = home.appendingPathComponent(".claude")
            return .init(directory: home.appendingPathComponent("Library/Application Support/Signalbox"), toolRoot: tools,
                         leaseRoot: URL(fileURLWithPath: "/private/tmp/claude-simulator-lease"),
                         policy: tools.appendingPathComponent("build-lease.conf"))
        }
    }

    enum Refusal: String, Error, Codable, Sendable, CaseIterable {
        /// A link where a record, its directory or the policy should be.
        case linked
        /// A record or directory of another user, or a record naming another execution user.
        case foreignUser
        /// A record naming another Mac or another Core installation. It is never adopted or replaced.
        case foreignHost
        /// A file in a record's place that is not one of these records. It is left exactly as it is.
        case unrecognized
        /// No private policy file whose only simulator capacity line is `simulator_slots=1`.
        case policy
        /// The selected claude-config scripts are not the pinned ones.
        case tooling
        /// The running service is not a canonical Mach-O executable of this user.
        case owner
        /// The service binary or a named place changed since enrolment; only an explicit renewal trusts it.
        case renewalRequired
        /// Work is held, or the service is stopping. Drain first.
        case busy
        /// A record could not be written.
        case storage
    }
    enum Standing: String, Codable, Sendable { case enrolled, notEnrolled, renewalRequired, refused }
    enum Outcome: String, Codable, Sendable { case enrolled, unchanged, renewed }

    struct Enrollment: Codable, Equatable { let machine_id: String; let execution_uid: UInt32; let context: String }
    struct Admission: Codable, Equatable { let toolRoot: String; let leaseRoot: String; let policy: String; let enrollment: String }
    struct Execution: Codable, Equatable {
        let api: String; let machine_id: String; let backend_machine_id: String
        let owner_executable: String; let owner_sha256: String; let owner_kind: String
    }

    let places: Places
    let host: Host
    /// Lowercase SHA-256 of a file's bytes. Tests stand in for the pinned scripts; never for a record.
    let digest: @Sendable (URL) throws -> String

    init(places: Places, host: Host, digest: @escaping @Sendable (URL) throws -> String = OwnerEnrolment.sha256) {
        self.places = places; self.host = host; self.digest = digest
    }

    static func sha256(_ url: URL) throws -> String {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Refusal.owner }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= executableLimit,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() else { throw Refusal.owner }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// The records this setup would write, from this Mac's facts alone.
    var wanted: (Enrollment, Admission, Execution) {
        get throws {
            (Enrollment(machine_id: host.hardware, execution_uid: host.user, context: WorkerEnrollment.context),
             Admission(toolRoot: places.toolRoot.path, leaseRoot: places.leaseRoot.path, policy: places.policy.path,
                       enrollment: places.enrollment.path),
             Execution(api: Self.executionAPI, machine_id: host.installation.uuidString, backend_machine_id: host.hardware,
                       owner_executable: host.executable.path, owner_sha256: try ownerDigest(), owner_kind: Self.ownerKind))
        }
    }

    // MARK: Reading

    /// Whether this service may be started as the execution owner now. Read-only: nothing is written or moved.
    func standing() -> Standing {
        do {
            guard let directory = try Self.openDirectory(places.directory, create: false) else { return .notEnrolled }
            defer { close(directory) }
            let found = try existing(directory)
            guard let enrolled = found.enrollment, let admission = found.admission, let execution = found.execution else { return .notEnrolled }
            try checkIdentity(enrolled, execution)
            let (_, admitted, executing) = try wanted
            return admission == admitted && execution == executing ? .enrolled : .renewalRequired
        } catch Refusal.owner {
            // The running service cannot be hashed, so it cannot be the owner the record names.
            return .renewalRequired
        } catch { return .refused }
    }

    private struct Found { var enrollment: Enrollment?; var admission: Admission?; var execution: Execution? }

    private func existing(_ directory: Int32) throws -> Found {
        func decode<T: Decodable>(_ type: T.Type, _ name: String, keys: Set<String>) throws -> T? {
            guard let data = try Self.read(directory, name) else { return nil }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], Set(object.keys) == keys,
                  let value = try? JSONDecoder().decode(T.self, from: data) else { throw Refusal.unrecognized }
            return value
        }
        let found = Found(
            enrollment: try decode(Enrollment.self, Self.enrollmentName, keys: ["machine_id", "execution_uid", "context"]),
            admission: try decode(Admission.self, Self.admissionName, keys: ["toolRoot", "leaseRoot", "policy", "enrollment"]),
            execution: try decode(Execution.self, Self.executionName,
                                  keys: ["api", "machine_id", "backend_machine_id", "owner_executable", "owner_sha256", "owner_kind"]))
        if let enrolled = found.enrollment, enrolled.context != WorkerEnrollment.context { throw Refusal.unrecognized }
        if let execution = found.execution, execution.api != Self.executionAPI || execution.owner_kind != Self.ownerKind { throw Refusal.unrecognized }
        return found
    }

    /// The identity a record names is this Mac's, this user's and this installation's, or it is someone else's.
    private func checkIdentity(_ enrolled: Enrollment?, _ execution: Execution?) throws {
        if let enrolled {
            guard enrolled.machine_id == host.hardware else { throw Refusal.foreignHost }
            guard enrolled.execution_uid == host.user else { throw Refusal.foreignUser }
        }
        if let execution {
            guard execution.backend_machine_id == host.hardware,
                  UUID(uuidString: execution.machine_id) == host.installation else { throw Refusal.foreignHost }
        }
    }

    private func ownerDigest() throws -> String {
        let path = host.executable.path
        guard host.executable.isFileURL, path.hasPrefix("/"), host.executable.resolvingSymlinksInPath().path == path else { throw Refusal.owner }
        let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Refusal.owner }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o022 == 0, info.st_size <= Self.executableLimit,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd(), data.count >= 4,
              [[0xcf, 0xfa, 0xed, 0xfe], [0xca, 0xfe, 0xba, 0xbe], [0xbe, 0xba, 0xfe, 0xca], [0xca, 0xfe, 0xba, 0xbf]]
                .contains(Array(data.prefix(4))) else { throw Refusal.owner }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Setup

    /// Writes whatever of the three records is missing, and with `renew` re-trusts a changed service binary.
    /// The execution record is removed before anything else changes and written last, so an update stopped at
    /// any point leaves a service that may not execute, never one trusted under a mix of old and new records.
    /// `interrupt` runs before each write and lets a test stop the update there.
    func setup(renew: Bool, interrupt: (String) throws -> Void = { _ in }) throws -> Outcome {
        guard host.user == getuid() else { throw Refusal.foreignUser }
        let (enrolment, admission, execution) = try wanted
        try checkTooling()
        try checkPolicy()
        guard let directory = try Self.openDirectory(places.directory, create: true) else { throw Refusal.storage }
        defer { close(directory) }
        let found = try existing(directory)
        try checkIdentity(found.enrollment, found.execution)
        let changed = (found.admission.map { $0 != admission } ?? false) || (found.execution.map { $0 != execution } ?? false)
        if changed, !renew { throw Refusal.renewalRequired }
        let writes: [(String, Data?)] = [(Self.enrollmentName, found.enrollment == nil ? try Self.encode(enrolment) : nil),
                      (Self.admissionName, found.admission != admission ? try Self.encode(admission) : nil)]
        guard writes.contains(where: { $0.1 != nil }) || found.execution != execution else { return .unchanged }
        // Revoke first: until the last write lands this service is not an execution owner at all.
        if found.execution != nil, unlinkat(directory, Self.executionName, 0) != 0 { throw Refusal.storage }
        let last: (String, Data?) = (Self.executionName, try Self.encode(execution))
        for case let (name, data?) in writes + [last] {
            try interrupt(name)
            try Self.put(directory, name, data)
        }
        return changed ? .renewed : .enrolled
    }

    private func checkTooling() throws {
        let lease = places.toolRoot.appendingPathComponent("scripts/simulator-lease.py")
        let executor = places.toolRoot.appendingPathComponent(UnitExecutorPin.script)
        guard places.toolRoot.resolvingSymlinksInPath().path == places.toolRoot.path,
              (try? digest(lease)) == AuthoritativeLeaseObserver.sourceHash,
              (try? digest(executor)) == UnitExecutorPin.sourceHash else { throw Refusal.tooling }
    }

    /// The policy both readers check: private, this user's, and exactly one `simulator_slots=1` line.
    private func checkPolicy() throws {
        let fd = open(places.policy.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw errno == ELOOP ? Refusal.linked : Refusal.policy }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(), info.st_mode & 0o077 == 0,
              info.st_size <= Self.recordLimit, let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd(),
              let text = String(data: data, encoding: .utf8) else { throw Refusal.policy }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map {
            String($0.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first ?? "").trimmingCharacters(in: .whitespaces)
        }
        // The lease script takes any spelling of the key; the unit process only this one. Both must agree.
        let capacity = lines.filter { $0.split(separator: "=", maxSplits: 1).first?.trimmingCharacters(in: .whitespaces) == "simulator_slots" }
        guard capacity == ["simulator_slots=1"] else { throw Refusal.policy }
    }

    // MARK: Files

    /// The records' directory, refusing a link anywhere on its path or a directory others can write.
    /// Nil when it does not exist and `create` is false.
    static func openDirectory(_ url: URL, create: Bool) throws -> Int32? {
        if create, mkdir(url.path, 0o700) != 0, errno != EEXIST { throw errno == ELOOP ? Refusal.linked : Refusal.storage }
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT, !create { return nil }
            throw errno == ELOOP || errno == ENOTDIR ? Refusal.linked : Refusal.storage
        }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid() else { close(fd); throw Refusal.foreignUser }
        guard info.st_mode & 0o022 == 0 else { close(fd); throw Refusal.unrecognized }
        return fd
    }

    /// A record's bytes, nil when there is none. Only a private regular file of this user is a record.
    static func read(_ directory: Int32, _ name: String, limit: Int = recordLimit) throws -> Data? {
        let fd = openat(directory, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw errno == ELOOP ? Refusal.linked : Refusal.unrecognized
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw Refusal.unrecognized }
        guard info.st_uid == getuid() else { throw Refusal.foreignUser }
        guard info.st_nlink == 1 else { throw Refusal.linked }
        guard info.st_mode & 0o077 == 0, info.st_size <= limit,
              let data = try? FileHandle(fileDescriptor: fd, closeOnDealloc: false).readToEnd() else { throw Refusal.unrecognized }
        return data
    }

    private static func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), data.count < recordLimit else { throw Refusal.storage }
        return data + Data([10])
    }

    /// Whole or not at all: a private temporary file beside the record, synced, then renamed over it.
    /// A stopped write leaves only its own uniquely named temporary file.
    static func put(_ directory: Int32, _ name: String, _ data: Data) throws {
        let temporary = "." + name + "." + UUID().uuidString + ".new"
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Refusal.storage }
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, data.count) }
        let synced = fchmod(fd, 0o600) == 0 && fsync(fd) == 0
        close(fd)
        guard written == data.count, synced, renameat(directory, temporary, directory, name) == 0 else {
            unlinkat(directory, temporary, 0)
            throw Refusal.storage
        }
        _ = fsync(directory)
    }
}

extension OwnerEnrolment {
    /// This service, on this Mac, as it is running now.
    static func current() throws -> OwnerEnrolment {
        guard let platform = try? PropertyListSerialization.propertyList(from: ReadOnlyProbe.run(.platformIdentity), format: nil) as? [[String: Any]],
              let hardware = platform.first?["IOPlatformUUID"] as? String, !hardware.isEmpty else { throw Refusal.owner }
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(getpid(), &path, UInt32(path.count)) > 0 else { throw Refusal.owner }
        return .init(places: .production, host: .init(hardware: hardware, user: getuid(),
                                                      installation: ReadinessService.installationSource().machine.installationID,
                                                      executable: URL(fileURLWithPath: String(cString: path))))
    }

    /// What the owner asked through the signed local client: `status`, `enrol` or `renew`.
    static func perform(_ action: String, busy: Bool, enrolment: () throws -> OwnerEnrolment = { try current() }) -> EnrolmentReport {
        guard let owner = try? enrolment() else { return .init(standing: .refused, refusal: .owner) }
        guard action != "status" else { return .init(standing: owner.standing()) }
        guard ["enrol", "renew"].contains(action) else { return .init(standing: owner.standing(), refusal: .unrecognized) }
        guard !busy else { return .init(standing: owner.standing(), refusal: .busy) }
        do {
            let outcome = try owner.setup(renew: action == "renew")
            return .init(standing: owner.standing(), outcome: outcome)
        } catch {
            return .init(standing: owner.standing(), refusal: error as? Refusal ?? .storage)
        }
    }
}

/// The reply to the owner's enrolment request. It names no path, digest or identity.
struct EnrolmentReport: Codable, Equatable, Sendable {
    let standing: OwnerEnrolment.Standing
    var outcome: OwnerEnrolment.Outcome? = nil
    var refusal: OwnerEnrolment.Refusal? = nil
}
