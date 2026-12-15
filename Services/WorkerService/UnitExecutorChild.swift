import Foundation
import CryptoKit
import Darwin
import SignalboxCore

// The verifier's execution adapter as this service's own child process, pinned by exact digest (DECISIONS.md D-05).
//
// The adapter is private Swift in claude-config, so this public project does not link it. It starts the
// adapter's one pinned script instead, exactly as it starts the lease script (D-04), and carries the seam of
// PartitionExecutor.swift over the child's standard input and output: `UnitRunning.run` is one `execute` line,
// each of the four `UnitRunOwner` methods is one question line answered by one line, and `UnitRunRecord` is
// the line that ends the run. Contract `verifier-unit-executor-v3`, in claude-config
// `scripts/PreparedArtifacts/README.md`, "Command-line front for a pinned child process".
//
// Nothing here holds a command, an argument list, a test filter or a build step, and no line can carry one.
// It starts only while this service is the owner its local enrolment names (S-44). See docs/EXECUTION.md.

/// What this product is pinned to. A change to that script, or to any file its own table names, is a new
/// digest: it needs a reviewed re-pin here, as the lease script does (D-04).
enum UnitExecutorPin {
    static let script = "scripts/worker-unit-executor.py"
    static let sourceHash = "9013b620feab32dd6b5a88f38a8d3d34368644c456816588d4a3a8f749405986"
    static let revision = "9975a357cbc1db0c9be42d2d1e289b3c70087142"
    static let contract = "verifier-unit-executor-v3"
}

/// Why there is no adapter to ask. Nothing was started and none of the owner's questions was asked, so this
/// is a state of the host and never the failure of a run.
enum UnitAdapterUnavailability: Equatable, Sendable {
    /// No bounded regular file at the pinned place.
    case scriptAbsent
    /// A file is there and its bytes are not the pinned ones. `found` is its SHA-256.
    case scriptNotPinned(found: String)
    /// The pinned script could not be started as a process.
    case notStarted
    /// The adapter's own exit 3 before it wrote anything: no engine was prepared on this host from the
    /// pinned files, or a file the pinned script names differs from its table.
    case notPrepared
    /// This service has no complete owner enrolment on this Mac, or its records name someone else (S-44).
    case ownerNotEnrolled
    /// The records name another service binary or other places: the service was replaced since its owner
    /// enrolled it. Only the owner's explicit renewal trusts it again.
    case ownerChanged

    /// Inert text for a diagnostic. It names digests and never a path.
    var diagnostic: String {
        switch self {
        case .scriptAbsent: "pinned adapter script absent; expected sha256 " + UnitExecutorPin.sourceHash
        case .scriptNotPinned(let found): "adapter script is not the pinned one; expected sha256 " + UnitExecutorPin.sourceHash + ", found sha256 " + found
        case .notStarted: "pinned adapter script could not be started"
        case .notPrepared: "adapter unavailable on this host: no engine prepared from the pinned files, or a pinned file differs"
        case .ownerNotEnrolled: "this service is not enrolled as the execution owner on this Mac"
        case .ownerChanged: "this service changed since its owner enrolled it; the owner must renew the enrolment"
        }
    }
}

/// How a dialogue stopped being one. After any of these the child is never asked again.
enum UnitDialogueBreak: Error, Equatable, Sendable {
    /// Something was waiting before this side spoke, or followed a line's newline.
    case stray
    /// A line that is not exactly one of the contract's messages.
    case malformed
    /// A line over its bound.
    case limit
    /// No line, or no room to write one, inside the owner's own wait.
    case timeout
    /// A run that could not be put into one bounded `execute` line. Nothing was sent.
    case unsendable
    /// The child closed its end. The value is its exit code, nil while unknown or when a signal ended it.
    case left(Int32?)
}

/// The adapter's own `refused` line: the seam's thrown error. The dialogue is intact.
struct UnitAdapterRefusal: Equatable, Sendable {
    enum Reason: String, Sendable, CaseIterable { case owner, roots, configuration, adapter, oversized }
    let reason: Reason
    /// The adapter's fixed reason text, kept only when it is short and names no path.
    let detail: String?
}

enum UnitAdapterFailure: Error, Equatable, Sendable {
    case unavailable(UnitAdapterUnavailability)
    case refused(UnitAdapterRefusal)
    case broken(UnitDialogueBreak)
    /// An earlier dialogue with this adapter broke, or it was closed. It is never started again.
    case ended
}

/// The production `UnitRunning`: one owned child on owned pipes, serving one run at a time.
///
/// The child is started on first use and kept between runs. A dialogue that breaks ends it for the life of
/// this object: no second child is started, so two adapters never answer to one owner. An adapter that was
/// not there at all (not pinned, absent, not prepared) left nothing behind, so the next run looks again.
///
/// A broken dialogue is ended by closing both pipes and never by a signal. The adapter stops its own test
/// process group when its owner leaves, and a signal would take that chance away.
final class UnitExecutorChild: UnitRunning, @unchecked Sendable {
    /// Bytes, newline included: the owner's `execute`, the owner's answer, any line from the adapter.
    static let executeLimit = 65_536
    static let answerLimit = 1_048_576
    static let replyLimit = 16_777_216
    /// The lease backend's reply line as text.
    static let claimLimit = 4096

    struct Launch: Equatable, Sendable {
        let executable: URL
        let arguments: [String]
        let environment: [String: String]
    }

    /// The bytes of a bounded regular file as lowercase SHA-256. The pinned script is a few kilobytes.
    static func sha256(_ url: URL) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)
        guard attributes[.type] as? FileAttributeType == .typeRegular, let size = attributes[.size] as? NSNumber, size.intValue <= 1_048_576
        else { throw CocoaError(.fileReadUnknown) }
        return SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    /// Fixed executable, fixed operation, allowlisted environment, and only for the pinned bytes. The child
    /// is started by this process directly, never through a shell or a second helper: the adapter takes its
    /// parent to be the owner. It is started only while this service is the owner its enrolment names, so a
    /// replaced service binary is refused here, before any question, rather than by the adapter mid-run.
    static func launch(toolRoot: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
                       digest: (URL) throws -> String = UnitExecutorChild.sha256,
                       owner: () -> OwnerEnrolment.Standing = { (try? OwnerEnrolment.current())?.standing() ?? .refused }) throws -> Launch {
        let script = toolRoot.appendingPathComponent(UnitExecutorPin.script)
        guard let found = try? digest(script) else { throw UnitAdapterFailure.unavailable(.scriptAbsent) }
        guard found == UnitExecutorPin.sourceHash else { throw UnitAdapterFailure.unavailable(.scriptNotPinned(found: found)) }
        switch owner() {
        case .enrolled: break
        case .renewalRequired: throw UnitAdapterFailure.unavailable(.ownerChanged)
        case .notEnrolled, .refused: throw UnitAdapterFailure.unavailable(.ownerNotEnrolled)
        }
        return .init(executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: ["-B", script.path, "worker-service"],
                     environment: ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C",
                                   "HOME": FileManager.default.homeDirectoryForCurrentUser.path])
    }

    typealias LeaderCheck = @Sendable (OwnedProcessRecord, Int32, QualifiedProcessIdentity) -> Bool
    private let checkLeader: LeaderCheck

    /// The waiting group must be a direct child of this adapter on this boot.
    static func liveLeader(_ leader: OwnedProcessRecord, adapter: Int32, owner: QualifiedProcessIdentity) -> Bool {
        var boot = [CChar](repeating: 0, count: 64), length = boot.count
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let pid = leader.processID
        return owner.processID == getpid() && owner.startNanoseconds.isMultiple(of: 1000)
            && OwnedProcessInspector.record(of: getpid())?.startMicroseconds == owner.startNanoseconds / 1000
            && sysctlbyname("kern.bootsessionuuid", &boot, &length, nil, 0) == 0
            && UUID(uuidString: String(cString: boot)) == owner.bootGeneration
            && getpgid(pid) == pid && pid != getpgrp()
            && proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size
            && info.pbi_ppid == adapter && info.pbi_uid == getuid() && info.pbi_status != 5
            && info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec == leader.startMicroseconds
    }

    private let open: @Sendable () throws -> Launch
    private let timeout: TimeInterval
    private let exitGrace: TimeInterval
    private let lock = NSLock()
    private var child: Child?
    private var ended = false

    /// `timeout` is this owner's own bound on one wait for a line, so a silent adapter cannot hold the
    /// execution owner for ever. The contract names none; the adapter asks about four times a second while
    /// tests run, and is quiet only while it extracts the result. `exitGrace` is how long a child that
    /// closed its end is given to report its exit code.
    init(open: @escaping @Sendable () throws -> Launch = { try UnitExecutorChild.launch() }, timeout: TimeInterval = 600,
         exitGrace: TimeInterval = 5, checkLeader: @escaping LeaderCheck = { liveLeader($0, adapter: $1, owner: $2) }) {
        self.checkLeader = checkLeader
        self.open = open; self.timeout = timeout; self.exitGrace = exitGrace
    }

    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity,
             roots: ExecutionRoots) throws -> UnitRunRecord {
        lock.lock(); defer { lock.unlock() }
        guard !ended else { throw UnitAdapterFailure.ended }
        let serving = try child ?? start()
        do {
            guard let execute = UnitWire.execute(binding, localOwner, roots) else { throw UnitDialogueBreak.unsendable }
            try serving.send(execute)
            var recorded: Bool?
            var finishing = false
            while true {
                switch try UnitWire.read(try serving.line()) {
                case .record(let offered, let leader):
                    guard recorded == nil, !finishing else { throw UnitDialogueBreak.malformed }
                    let accepted = offered == binding && leader.processID != localOwner.processID
                        && leader.processID != serving.pid && checkLeader(leader, serving.pid, localOwner)
                        && owner.recordProcess(leader, for: binding)
                    recorded = accepted
                    try serving.send(UnitWire.acknowledge(offered, leader, accepted))
                case .ask(let question):
                    guard recorded != false || (question.question == .finishExecution && !question.processExited)
                    else { throw UnitDialogueBreak.malformed }
                    if question.question == .finishExecution {
                        guard !finishing, !question.processExited || recorded == true else { throw UnitDialogueBreak.malformed }
                        finishing = true
                    }
                    try serving.send(UnitWire.answer(question, binding, owner))
                case .result(let record):
                    guard recorded == true, finishing else { throw UnitDialogueBreak.malformed }
                    return record
                case .refused(let refusal): throw UnitAdapterFailure.refused(refusal)
                }
            }
        } catch let broke as UnitDialogueBreak {
            serving.close()
            child = nil
            // Exit 3 before a single byte is the adapter saying it is not there. Nothing ran.
            if broke == .left(3), !serving.heard { throw UnitAdapterFailure.unavailable(.notPrepared) }
            ended = true
            throw UnitAdapterFailure.broken(broke)
        }
    }

    /// Ends the adapter between runs by closing its input, which it answers by leaving. Never restarted.
    /// It waits for a run that is under way: a run ends when its owner stops answering as current.
    func close() {
        lock.lock(); defer { lock.unlock() }
        ended = true
        child?.close(); child = nil
    }
    deinit { child?.close() }

    private func start() throws -> Child {
        let launch: Launch
        do { launch = try open() } catch { throw error as? UnitAdapterFailure ?? UnitAdapterFailure.unavailable(.notStarted) }
        guard let started = Child(launch, timeout: timeout, exitGrace: exitGrace) else { throw UnitAdapterFailure.unavailable(.notStarted) }
        child = started
        return started
    }
}

/// One started adapter and the two pipe ends this service holds. Every failure is a `UnitDialogueBreak`.
private final class Child {
    private let process = Process()
    var pid: Int32 { process.processIdentifier }
    private let input: FileHandle
    private let output: FileHandle
    private let timeout: TimeInterval
    private let exitGrace: TimeInterval
    private var closed = false
    /// True once the child has written anything at all.
    private(set) var heard = false

    init?(_ launch: UnitExecutorChild.Launch, timeout: TimeInterval, exitGrace: TimeInterval) {
        let incoming = Pipe(), outgoing = Pipe()
        process.executableURL = launch.executable; process.arguments = launch.arguments
        process.environment = launch.environment
        process.standardInput = incoming; process.standardOutput = outgoing; process.standardError = FileHandle.nullDevice
        input = incoming.fileHandleForWriting; output = outgoing.fileHandleForReading
        self.timeout = timeout; self.exitGrace = exitGrace
        // A vanished child must surface as a refused write, never as a signal to this service; and a child
        // that stops reading must surface as a timeout, never as a write that waits for ever.
        _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
        _ = fcntl(input.fileDescriptor, F_SETFL, fcntl(input.fileDescriptor, F_GETFL) | O_NONBLOCK)
        do { try process.run() } catch { return nil }
    }

    private func deadline() -> UInt64 { DispatchTime.now().uptimeNanoseconds + UInt64(timeout * 1_000_000_000) }

    /// Waits until the descriptor is ready for `events`, or throws when the deadline passes first.
    private func wait(_ descriptor: Int32, _ events: Int32, until deadline: UInt64) throws {
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { throw UnitDialogueBreak.timeout }
            var item = pollfd(fd: descriptor, events: Int16(events), revents: 0)
            let ready = poll(&item, 1, Int32(min(60_000, max(1, (deadline - now) / 1_000_000))))
            if ready > 0 { return }
            if ready < 0, errno != EINTR { throw left() }
        }
    }

    /// The child closed its end: its exit code, once it has one.
    private func left() -> UnitDialogueBreak {
        let until = DispatchTime.now().uptimeNanoseconds + UInt64(exitGrace * 1_000_000_000)
        while process.isRunning, DispatchTime.now().uptimeNanoseconds < until { usleep(5_000) }
        guard !process.isRunning, process.terminationReason == .exit else { return .left(nil) }
        return .left(process.terminationStatus)
    }

    /// Writes one line. Nothing may be waiting first: a line the adapter wrote after its last line was read
    /// would otherwise be taken as its answer to this one.
    func send(_ line: Data) throws {
        guard !closed else { throw UnitDialogueBreak.left(nil) }
        var waiting = pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var ready = poll(&waiting, 1, 0)
        while ready < 0, errno == EINTR { ready = poll(&waiting, 1, 0) }
        if ready != 0 {
            // Unread bytes are refused, not interpreted; a pipe that only hung up is a child that left.
            var byte: UInt8 = 0
            if ready > 0, waiting.revents & Int16(POLLIN) != 0, Darwin.read(output.fileDescriptor, &byte, 1) > 0 {
                heard = true
                throw UnitDialogueBreak.stray
            }
            throw left()
        }
        let bytes = line + Data([10]), until = deadline(), descriptor = input.fileDescriptor
        var sent = 0
        while sent < bytes.count {
            let put = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + sent, bytes.count - sent) }
            if put > 0 { sent += put; continue }
            if put < 0, errno == EINTR { continue }
            guard put < 0, errno == EAGAIN else { throw left() }
            try wait(descriptor, POLLOUT, until: until)
        }
    }

    /// Reads exactly one line, without its newline. Anything after the newline is not this side's to read.
    func line() throws -> Data {
        guard !closed else { throw UnitDialogueBreak.left(nil) }
        var bytes = Data()
        let until = deadline(), descriptor = output.fileDescriptor
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            try wait(descriptor, POLLIN, until: until)
            // read(2) returns what is ready; a bounded FileHandle read would wait for the full count.
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count > 0 else { throw left() }
            heard = true
            bytes.append(contentsOf: chunk[..<count])
            if let end = chunk[..<count].firstIndex(of: 10) {
                guard end == count - 1 else { throw UnitDialogueBreak.stray }
                guard bytes.count <= UnitExecutorChild.replyLimit else { throw UnitDialogueBreak.limit }
                return Data(bytes.dropLast())
            }
            guard bytes.count < UnitExecutorChild.replyLimit else { throw UnitDialogueBreak.limit }
        }
    }

    /// Both pipe ends, and nothing else: no signal, no search, no other process.
    func close() {
        guard !closed else { return }
        closed = true
        try? input.close(); try? output.close()
    }
    deinit { close() }
}

/// The contract's messages, written and read strictly. A message is one JSON object with exactly the members
/// its kind has, and a member that is one of Core's models is nothing more than that model.
private enum UnitWire {
    enum Question: String { case currentExecution, currentAdmission, finishExecution }
    enum Incoming {
        case ask(Asked)
        case record(AdmissionBinding, OwnedProcessRecord)
        case result(UnitRunRecord)
        case refused(UnitAdapterRefusal)
    }
    struct Asked { let question: Question; let processExited: Bool }

    private struct Execute: Encodable {
        struct Roots: Encodable { let arena: String; let evidence: String }
        let api = UnitExecutorPin.contract, op = "execute"
        let binding: AdmissionBinding
        let localOwner: QualifiedProcessIdentity
        let roots: Roots
    }
    private struct Authorized: Encodable {
        struct Authority: Encodable { let policy: AttemptPolicy; let snapshot: AttemptSnapshot }
        struct Body: Encodable {
            let authority: Authority
            let envelope: RunEnvelope
            let manifestDigest: ArtifactDigest
            let provenanceDigest: ArtifactDigest
            let manifest: ArtifactManifest
            let package: String
            let location: ArtifactExecutionLocation
            let remoteEvidence: ArtifactRemoteEvidence?
            let capabilities: WorkerCapabilities
        }
        let api = UnitExecutorPin.contract, op = "answer", question = Question.currentExecution.rawValue
        let authorization: Body
    }

    private static func encoded<T: Encodable>(_ value: T, limit: Int) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), data.count < limit, !data.contains(10) else { return nil }
        return data
    }
    private static func object(_ members: [String: Any]) -> Data {
        var object = members
        object["api"] = UnitExecutorPin.contract
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    // MARK: What the owner says

    /// `UnitRunning.run`: the binding, the owner's own process identity and its two roots. Nil when it does
    /// not fit one bounded line.
    static func execute(_ binding: AdmissionBinding, _ localOwner: QualifiedProcessIdentity, _ roots: ExecutionRoots) -> Data? {
        encoded(Execute(binding: binding, localOwner: localOwner, roots: .init(arena: roots.arena.path, evidence: roots.evidence.path)),
                limit: UnitExecutorChild.executeLimit)
    }

    static func acknowledge(_ binding: AdmissionBinding, _ process: OwnedProcessRecord, _ recorded: Bool) throws -> Data {
        struct Answer: Encodable {
            let api = UnitExecutorPin.contract, op = "answer", question = "recordProcess"
            let binding: AdmissionBinding
            let process: OwnedProcessRecord
            let recorded: Bool
        }
        guard let line = encoded(Answer(binding: binding, process: process, recorded: recorded), limit: UnitExecutorChild.answerLimit)
        else { throw UnitDialogueBreak.unsendable }
        return line
    }

    /// One owner method, called once, as one line. A method that throws is a refusal, and so is an answer
    /// that cannot be carried: the adapter then treats it as it would the thrown error.
    static func answer(_ asked: Asked, _ binding: AdmissionBinding, _ owner: any UnitRunOwner) -> Data {
        let question = asked.question.rawValue
        let refusal = object(["op": "refuse", "question": question])
        switch asked.question {
        case .currentExecution:
            guard let given = try? owner.currentExecution(for: binding) else { return refusal }
            // Core's reducer has no serialized form. What crosses is what it publishes, as the owner left it.
            let body = Authorized.Body(authority: .init(policy: given.authority.policy, snapshot: given.authority.snapshot),
                                       envelope: given.envelope, manifestDigest: given.manifestDigest, provenanceDigest: given.provenanceDigest,
                                       manifest: given.manifest, package: given.package.path, location: given.location,
                                       remoteEvidence: given.remoteEvidence, capabilities: given.capabilities)
            return encoded(Authorized(authorization: body), limit: UnitExecutorChild.answerLimit) ?? refusal
        case .currentAdmission:
            // The lease backend's own reply line, private token included. It goes on this pipe and nowhere else.
            guard let claim = try? owner.currentAdmission(for: binding), !claim.isEmpty, claim.count <= UnitExecutorChild.claimLimit,
                  let text = String(data: claim, encoding: .utf8) else { return refusal }
            return object(["op": "answer", "question": question, "claim": text])
        case .finishExecution:
            guard let confirmed = try? owner.finishExecution(for: binding, processExited: asked.processExited) else { return refusal }
            return object(["op": "answer", "question": question, "cleanupConfirmed": confirmed])
        }
    }

    // MARK: What the adapter says

    static func read(_ line: Data) throws -> Incoming {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["api"] as? String == UnitExecutorPin.contract, let kind = object["kind"] as? String else { throw UnitDialogueBreak.malformed }
        let members = Set(object.keys)
        switch kind {
        case "ask":
            if object["question"] as? String == "recordProcess" {
                guard members == ["api", "kind", "question", "binding", "process"],
                      let binding = model(AdmissionBinding.self, object["binding"]),
                      let fields = object["process"] as? [String: Any], Set(fields.keys) == ["processID", "startMicroseconds"],
                      let process = model(OwnedProcessRecord.self, fields), process.processID > 1, process.startMicroseconds > 0
                else { throw UnitDialogueBreak.malformed }
                return .record(binding, process)
            }
            guard let question = (object["question"] as? String).flatMap(Question.init(rawValue:)) else { throw UnitDialogueBreak.malformed }
            if question == .finishExecution {
                guard members == ["api", "kind", "question", "processExited"], let exited = flag(object["processExited"]) else { throw UnitDialogueBreak.malformed }
                return .ask(.init(question: question, processExited: exited))
            }
            guard members == ["api", "kind", "question"] else { throw UnitDialogueBreak.malformed }
            return .ask(.init(question: question, processExited: false))
        case "result":
            guard members == ["api", "kind", "record"], let record = object["record"] as? [String: Any],
                  Set(record.keys) == ["resultDirectory", "receipt", "exitCode", "cleanupConfirmed", "manifestDigest", "provenanceDigest", "isolation"],
                  let directory = path(record["resultDirectory"]), let receipt = model(ResultReceipt.self, record["receipt"]),
                  let code = record["exitCode"] as? NSNumber, flag(code) == nil, let exitCode = Int(exactly: code.doubleValue),
                  let cleanup = flag(record["cleanupConfirmed"]), let manifest = model(ArtifactDigest.self, record["manifestDigest"]),
                  let provenance = model(ArtifactDigest.self, record["provenanceDigest"]), let isolation = record["isolation"] as? [String]
            else { throw UnitDialogueBreak.malformed }
            return .result(UnitRunRecord(resultDirectory: directory, receipt: receipt, exitCode: exitCode, cleanupConfirmed: cleanup,
                                         manifestDigest: manifest, provenanceDigest: provenance, isolation: isolation))
        case "refused":
            guard members.isSubset(of: ["api", "kind", "reason", "detail"]), members.count == (object["detail"] == nil ? 3 : 4),
                  let reason = (object["reason"] as? String).flatMap(UnitAdapterRefusal.Reason.init(rawValue:)) else { throw UnitDialogueBreak.malformed }
            var detail: String?
            if let given = object["detail"] {
                guard let text = given as? String else { throw UnitDialogueBreak.malformed }
                if text.utf8.count <= 200, !text.contains("/"), !text.contains("\n") { detail = text }
            }
            return .refused(.init(reason: reason, detail: detail))
        default: throw UnitDialogueBreak.malformed
        }
    }

    /// True or false, and nothing that merely counts as one.
    private static func flag(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
    /// An absolute path with no empty, `.` or `..` step.
    private static func path(_ value: Any?) -> URL? {
        guard let name = value as? String, name.hasPrefix("/"), name.count > 1, name.utf8.count <= 1024, !name.utf8.contains(0),
              !name.split(separator: "/", omittingEmptySubsequences: false).dropFirst().contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { return nil }
        return URL(fileURLWithPath: name)
    }
    /// One of Core's models and nothing more: a member the pinned Core does not carry is refused, not ignored.
    private static func model<T: Codable>(_ type: T.Type, _ value: Any?) -> T? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
              let decoded = try? JSONDecoder().decode(T.self, from: data), let encoded = try? JSONEncoder().encode(decoded),
              let again = try? JSONSerialization.jsonObject(with: encoded, options: [.fragmentsAllowed]), carried(value, by: again) else { return nil }
        return decoded
    }
    private static func carried(_ sent: Any, by model: Any) -> Bool {
        if let sent = sent as? [String: Any] {
            guard let model = model as? [String: Any] else { return false }
            return sent.allSatisfy { key, value in
                if value is NSNull { return true }
                guard let other = model[key] else { return false }
                return carried(value, by: other)
            }
        }
        if let sent = sent as? [Any] {
            guard let model = model as? [Any], model.count == sent.count else { return false }
            return zip(sent, model).allSatisfy { carried($0, by: $1) }
        }
        return !(model is [String: Any]) && !(model is [Any])
    }
}
