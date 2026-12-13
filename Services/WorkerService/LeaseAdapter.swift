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
    }
    /// Fixed executable, fixed operation, allowlisted environment. Nothing inherited can
    /// name a frontend PID, a capacity override, a simulator command or another lease.
    static func launch(toolRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
                       enrollment: URL = LeaseChild.enrollmentURL,
                       digest: (URL) throws -> String = { SHA256.hash(data: try Data(contentsOf: $0)).map { String(format: "%02x", $0) }.joined() }) throws -> Launch {
        let script = toolRoot.appendingPathComponent("scripts/simulator-lease.py")
        guard (try? digest(script)) == AuthoritativeLeaseObserver.sourceHash else { throw AdmissionFailure.unavailable }
        let enrolled = try WorkerEnrollment.read(enrollment)
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"),
                     arguments: ["-B", script.path, "worker-service", "--enrollment", enrollment.path],
                     environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "PYTHONDONTWRITEBYTECODE": "1",
                                   "HOME": FileManager.default.homeDirectoryForCurrentUser.path],
                     machineID: enrolled.machine_id)
    }
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var closed = false
    let identity: LeaseBackendIdentity
    init(_ launch: Launch, timeout: TimeInterval = 30) throws {
        let incoming = Pipe(), outgoing = Pipe()
        process.executableURL = launch.executable; process.arguments = launch.arguments
        process.environment = launch.environment
        process.standardInput = incoming; process.standardOutput = outgoing; process.standardError = FileHandle.nullDevice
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
    private func shut() {
        guard !closed else { return }; closed = true
        try? input.close(); try? output.close()
        // Only this exact child. No search, no resource cleanup, no other process signalled.
        if process.isRunning { process.terminate() }
    }
    deinit { shut() }
}
