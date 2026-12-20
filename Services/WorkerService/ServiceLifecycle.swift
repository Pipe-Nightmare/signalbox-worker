import Foundation
import SignalboxCore

/// Local IPC only; these records convey no controller or execution authority.
enum WorkerServiceIdentity {
    static let team = "9372WR2F3F"
    static let client = "com.signalbox.worker"
    static let helper = "com.signalbox.worker.service"
    static let plist = helper + ".plist"
    /// The peer check both ends of the local route apply: Apple-issued, this identifier, this team.
    static func requirement(_ identifier: String, team: String = team) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}
/// Local display only. Even a passing result belongs to one partition.
struct ServiceWork: Codable, Equatable, Sendable {
    enum Stage: String, Codable, Sendable { case transfer, testing, result }
    let partition: String
    let title: String?
    let stage: Stage
    var verdict: ExecutionVerdict? = nil
    /// Why an attempt ended without a result: the executor's refusal code and, for an adapter refusal, the
    /// check the adapter named and its path-free reason text (B-20). Nil while work runs or after a result.
    var refusal: String? = nil
    var adapterRefusal: String? = nil
    var adapterDetail: String? = nil
}

/// Why this service has no recovery at all (B-37): it never got a journal it could use, so it admits no attempt and
/// fences or reconciles nothing. Said to the menu only; the Studio is told "Worker recovery unavailable", as before.
enum RecoveryProblem: String, Codable, CaseIterable, Sendable {
    /// No journal folder could be used: the build storage, or the service's folder in it, is missing, linked, or not
    /// this user's private folder.
    case folder
    /// Another lifetime of this service holds the journal.
    case locked
    /// Something is there in the journal's place and it is not a journal this version wrote.
    case unreadable
    /// Anything else, and any reason a newer service gives that this menu does not know.
    case unknown
    /// The menu and the running service can be different builds: an update replaces the app while the old service
    /// keeps running until it restarts. A reason added later decodes as `unknown`, so the snapshot still decodes and the
    /// menu still says recovery did not start, rather than losing the whole snapshot to one value.
    init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
    static func of(_ error: any Error) -> Self {
        switch error as? JournalFailure {
        case .storage: .folder
        case .locked: .locked
        case .unreadable: .unreadable
        case .full, nil: .unknown
        }
    }
}
struct ServiceSessionSnapshot: Codable, Equatable, Sendable {
    let sessionID: UUID
    let processID: Int32
    let activeWorkID: String?
    let stopping: Bool
    var storage: WorkerStorageLocations? = nil
    var work: ServiceWork?
    var mode: DrainPhase?
    var recorded: Bool?
    var activeAttempt: AttemptIdentity?
    var holds: [DrainHold]?
    /// Set only when recovery could not start (B-37). Absent from an older service's snapshot, which reads as nil, and
    /// ignored by an older menu, which decodes the rest as it did.
    var recoveryProblem: RecoveryProblem?
}
@objc protocol WorkerServiceRPC {
    func localControl(action: String, session: String, reply: @escaping (Data) -> Void)
    func snapshot(reply: @escaping (Data) -> Void)
    func readiness(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func pairing(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func stopIfIdle(reply: @escaping (Bool) -> Void)
    /// The owner's local enrolment (S-44): `status`, `enrol` or `renew`, answered with an `EnrolmentReport`.
    func enrolment(action: String, reply: @escaping (Data) -> Void)
    /// The owner's one unit permission (S-45): `status`, `permit` with the request's bytes, or `revoke`, answered
    /// with a `PermissionReport`.
    func permission(action: String, payload: Data, reply: @escaping (Data) -> Void)
}

/// One instance in the helper, independent of every UI connection.
final class ServiceSupervisor: NSObject, WorkerServiceRPC, @unchecked Sendable {
    private let lock = NSLock()
    private let storage: WorkerStorage?
    private let sessionID = UUID()
    private let processID: Int32
    private var activeWorkID: String?
    private var stopping = false
    private weak var drain: DrainController?

    func observe(_ drain: DrainController?) {
        lock.lock(); defer { lock.unlock() }
        self.drain = drain
    }
    private let pairingAction: @MainActor @Sendable (String, Data) async -> Data
    private let readinessAction: @MainActor @Sendable (String, Data) async -> Data
    private let terminateSelf: @Sendable () -> Void
    private let enrolmentAction: @Sendable (String, Bool) -> EnrolmentReport
    init(processID: Int32 = getpid(), storage: WorkerStorage? = nil,
         enrolmentAction: @escaping @Sendable (String, Bool) -> EnrolmentReport = { OwnerEnrolment.perform($0, busy: $1) },
         pairingAction: @escaping @MainActor @Sendable (String, Data) async -> Data = { action, payload in
             await PairingService.shared.perform(action, payload: payload)
         }, readinessAction: @escaping @MainActor @Sendable (String, Data) async -> Data = { action, payload in
             await ReadinessService.shared.perform(action, payload: payload)
         }, terminateSelf: @escaping @Sendable () -> Void) {
        self.storage = storage
        self.processID = processID; self.terminateSelf = terminateSelf; self.pairingAction = pairingAction; self.readinessAction = readinessAction
        self.enrolmentAction = enrolmentAction
    }
    // Installed only by the helper. The listener checks both uid and code identity
    // before exporting this object. No paired frame is forwarded to this entry.
    @MainActor weak var authority: ServiceAuthority?
    /// Why there is no authority, when there is none: kept from the one start, never retried here.
    @MainActor var recoveryProblem: RecoveryProblem?
    func localControl(action: String, session: String, reply: @escaping (Data) -> Void) {
        Task { @MainActor in
            guard session == sessionID.uuidString, let status = authority?.localControl(action) else { reply(Data()); return }
            reply((try? JSONEncoder().encode(status)) ?? Data())
        }
    }

    func state() -> ServiceSessionSnapshot {
        lock.lock(); defer { lock.unlock() }
        return .init(sessionID: sessionID, processID: processID, activeWorkID: activeWorkID, stopping: stopping, storage: storage?.locations)
    }
    /// Future admission must use this atomic seam; a stopping service refuses work.
    func setActiveWork(_ identity: String?) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !stopping else { return false }
        activeWorkID = identity; return true
    }
    func readiness(action: String, payload: Data, reply: @escaping (Data) -> Void) {
        Task { @MainActor in reply(await readinessAction(action, payload)) }
    }
    func pairing(action: String, payload: Data, reply: @escaping (Data) -> Void) {
        Task { @MainActor in reply(await pairingAction(action, payload)) }
    }
    func snapshot(reply: @escaping (Data) -> Void) {
        Task { @MainActor in
            var value = state()
            let status = authority?.localControl("status")
            value.work = authority?.work
            value.mode = status?.phase
            value.recorded = status?.recorded
            value.activeAttempt = status?.activeAttempt
            value.holds = status?.holds
            value.recoveryProblem = recoveryProblem
            reply((try? JSONEncoder().encode(value)) ?? Data())
        }
    }
    /// The one moment this service decides to stop: atomically, only with no work held, and only once.
    private func claimStop() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard activeWorkID == nil, !stopping, drain?.idle != false else { return false }
        stopping = true
        return true
    }
    /// Never while work is held or the service is stopping, so no attempt runs across a change of owner records.
    /// The files are read and written off the XPC queue.
    func enrolment(action: String, reply: @escaping (Data) -> Void) {
        let busy: Bool = {
            lock.lock(); defer { lock.unlock() }
            return activeWorkID != nil || stopping || drain?.idle == false
        }()
        let perform = enrolmentAction
        DispatchQueue.global().async { reply((try? JSONEncoder().encode(perform(action, busy))) ?? Data()) }
    }
    func permission(action: String, payload: Data, reply: @escaping (Data) -> Void) {
        Task { @MainActor in
            let report = authority?.permission(action, payload: payload) ?? PermissionReport(state: .none, refusal: .storage)
            reply((try? JSONEncoder().encode(report)) ?? Data())
        }
    }
    func stopIfIdle(reply: @escaping (Bool) -> Void) {
        guard claimStop() else { reply(false); return }
        reply(true)
        terminateSelf()
    }
    /// The same stop for the owner of pause and drain, which asks once nothing of this service's is left
    /// running, reserved or waiting. It is refused exactly when the menu's own stop would be.
    @discardableResult func stopDrained() -> Bool {
        guard claimStop() else { return false }
        terminateSelf()
        return true
    }
}

final class WorkerServiceListener: NSObject, NSXPCListenerDelegate {
    let supervisor: ServiceSupervisor
    let clientRequirement: String
    /// The requirement is injectable only so an ad-hoc test build can drive the real route (H-02);
    /// the service itself always uses the default.
    init(supervisor: ServiceSupervisor, clientRequirement: String = WorkerServiceIdentity.requirement(WorkerServiceIdentity.client)) {
        self.supervisor = supervisor; self.clientRequirement = clientRequirement
    }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid() else { return false }
        connection.setCodeSigningRequirement(clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: WorkerServiceRPC.self)
        connection.exportedObject = supervisor
        connection.resume()
        return true
    }
}

// MARK: Unit permission (S-45)

/// The owner's one local permission for one unit attempt. Core orders name no repository, and a grant from the
/// Studio is never trusted (Control S-109), so this record is the only thing that binds the repository, the whole-run
/// envelope, the product and this installation to one attempt. The service writes it itself, beside its owner
/// enrolment, only when its owner asks through the signed local client; a received order or a viewer cannot.
///
/// The owner's request is this record without `consumedBy`: the private provisioning contract Control S-109
/// prepares for the operator to install on the Worker (docs/EXECUTION.md, "Unit permission").
struct UnitPermission: Codable, Equatable, Sendable {
    static let api = "signalbox-worker-unit-permission-v1"
    static let fileName = "worker-unit-permission.json"
    /// The furthest ahead an owner may let one permission stand.
    static let longest: TimeInterval = 24 * 60 * 60
    static let byteLimit = 64 * 1024
    static let requestKeys: Set<String> = ["api", "grant", "installation", "kind", "manifestDigest", "envelope", "notAfter"]

    let api: String
    /// This permission's own identity, so a revocation names what it ends.
    let grant: UUID
    /// Core's installation, as the execution owner record names it. Never the hardware UUID.
    let installation: UUID
    let kind: WorkKind
    /// The admitted product's manifest digest, lowercase hexadecimal SHA-256.
    let manifestDigest: String
    /// The whole-run envelope the executor and adapter treat as trusted: repository, run, candidate and attempt.
    let envelope: RunEnvelope
    let notAfter: Date
    /// The order key it was spent on. Written once by this service, never present in an owner's request.
    var consumedBy: UUID? = nil

    enum Refusal: String, Error, Codable, Sendable, CaseIterable {
        /// No permission is installed.
        case missing
        /// Its time has passed.
        case expired
        /// It was already spent on an order: one permission, one launch.
        case consumed
        /// It names another installation.
        case wrongWorker
        /// It is not for simulator unit work, or the order is not.
        case wrongKind
        /// It names no repository.
        case wrongRepository
        /// It names another run, partition or attempt generation.
        case wrongAttempt
        /// It names another candidate tree, plan or configuration.
        case wrongTree
        /// It names another product.
        case wrongProduct
        /// The request is not exactly this contract, or asks for longer than a day.
        case malformed
        /// This service is not enrolled as this Mac's execution owner (S-44).
        case notEnrolled
        /// An attempt is running. Revoke, or wait for it to end.
        case busy
        /// A link, another user's file or something that is not this record in its place. Left as it is.
        case unsafe
        /// The record could not be written or removed.
        case storage
    }

    /// Nil when this permission lets exactly this order run on this installation at `now`; otherwise why not.
    func refusal(for order: UnitOrder, on machine: MachineIdentity, at now: Date) -> Refusal? {
        let attempt = order.binding.attempt
        if consumedBy != nil { return .consumed }
        if installation != machine.installationID { return .wrongWorker }
        if kind != .simulatorUnit || order.partition.kind != .simulatorUnit { return .wrongKind }
        if envelope.repository.key.isEmpty { return .wrongRepository }
        if now >= notAfter { return .expired }
        if envelope.version != 1 || envelope.identity != attempt.run || envelope.partitionID != attempt.partitionID ||
            order.partition.identifier != attempt.partitionID || envelope.attemptGeneration != attempt.generation { return .wrongAttempt }
        if envelope.candidateTree != order.candidateTree || envelope.plan != order.plan ||
            envelope.configuration != order.configuration { return .wrongTree }
        if manifestDigest != order.acknowledgement.manifestDigest.sha256 { return .wrongProduct }
        return nil
    }

    static func decode(_ data: Data, record: Bool) throws -> Self {
        let keys = record ? requestKeys.union(["consumedBy"]) : requestKeys
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard data.count <= byteLimit, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).isSubset(of: keys), requestKeys.isSubset(of: Set(object.keys)),
              let value = try? decoder.decode(Self.self, from: data), value.api == api else { throw Refusal.malformed }
        return value
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self), data.count < Self.byteLimit else { throw Refusal.storage }
        return data + Data([10])
    }
}

/// The one permission record, beside the owner's enrolment records and as private as they are.
struct UnitPermissionStore: Sendable {
    let directory: URL
    /// This service's own Core installation.
    let installation: UUID
    let now: @Sendable () -> Date
    /// Whether this service is enrolled as this Mac's execution owner now.
    let enrolled: @Sendable () -> Bool

    static func production(installation: UUID) -> Self {
        .init(directory: OwnerEnrolment.Places.production.directory, installation: installation, now: { Date() },
              enrolled: { (try? OwnerEnrolment.current())?.standing() == .enrolled })
    }

    private func open(create: Bool) throws -> Int32? {
        do { return try OwnerEnrolment.openDirectory(directory, create: create) }
        catch OwnerEnrolment.Refusal.storage { throw UnitPermission.Refusal.storage }
        catch { throw UnitPermission.Refusal.unsafe }
    }

    /// The installed permission, nil when there is none. Read again for every order: nothing is cached.
    func current() throws -> UnitPermission? {
        guard let fd = try open(create: false) else { return nil }
        defer { close(fd) }
        let data: Data?
        do { data = try OwnerEnrolment.read(fd, UnitPermission.fileName, limit: UnitPermission.byteLimit) }
        catch { throw UnitPermission.Refusal.unsafe }
        guard let data else { return nil }
        do { return try UnitPermission.decode(data, record: true) } catch { throw UnitPermission.Refusal.unsafe }
    }

    /// Checks the owner's request against this installation and enrolment, then installs it in place of any other.
    func permit(_ request: Data) throws -> UnitPermission {
        let permission = try UnitPermission.decode(request, record: false)
        let envelope = permission.envelope, now = now()
        guard permission.installation == installation else { throw UnitPermission.Refusal.wrongWorker }
        guard permission.kind == .simulatorUnit else { throw UnitPermission.Refusal.wrongKind }
        guard !envelope.repository.key.isEmpty else { throw UnitPermission.Refusal.wrongRepository }
        guard permission.notAfter > now else { throw UnitPermission.Refusal.expired }
        guard permission.notAfter <= now.addingTimeInterval(UnitPermission.longest), envelope.version == 1,
              (try? ArtifactDigest(sha256: permission.manifestDigest)) != nil,
              [envelope.candidateTree, envelope.partitionID, envelope.plan, envelope.configuration].allSatisfy({ $0?.isEmpty == false }),
              envelope.attemptGeneration != nil else { throw UnitPermission.Refusal.malformed }
        guard enrolled() else { throw UnitPermission.Refusal.notEnrolled }
        _ = try current()
        try write(permission)
        return permission
    }

    /// Spends the permission on one order before it launches. Refused unless it is still the one installed.
    func consume(_ permission: UnitPermission, by order: UUID) throws {
        guard try current() == permission else { throw UnitPermission.Refusal.consumed }
        var spent = permission
        spent.consumedBy = order
        try write(spent)
    }

    /// Gives an unspent permission back when nothing started under it. Fails closed: if this cannot be written,
    /// the permission stays spent.
    func restore(_ permission: UnitPermission, from order: UUID) {
        var spent = permission
        spent.consumedBy = order
        guard (try? current()) == spent else { return }
        try? write(permission)
    }

    /// Removes the installed permission and returns it. Nil when there was none.
    func revoke() throws -> UnitPermission? {
        guard let removed = try current(), let fd = try open(create: false) else { return nil }
        defer { close(fd) }
        guard unlinkat(fd, UnitPermission.fileName, 0) == 0 else { throw UnitPermission.Refusal.storage }
        _ = fsync(fd)
        return removed
    }

    private func write(_ permission: UnitPermission) throws {
        let data = try permission.encoded()
        guard let fd = try open(create: true) else { throw UnitPermission.Refusal.storage }
        defer { close(fd) }
        do { try OwnerEnrolment.put(fd, UnitPermission.fileName, data) } catch { throw UnitPermission.Refusal.storage }
    }
}

/// The reply to the owner's permission request. It names no path, digest, repository or run.
struct PermissionReport: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable { case none, ready, consumed, expired }
    enum Outcome: String, Codable, Sendable { case permitted, revoked }
    let state: State
    var grant: UUID? = nil
    var outcome: Outcome? = nil
    var refusal: UnitPermission.Refusal? = nil
    /// True when a revocation fenced the attempt running under the permission it removed.
    var stopped: Bool? = nil
}

/// Open the owned journal before taking work. On a new installation only an
/// authenticated presentation can supply the initial controller identity.
@MainActor final class ServiceAuthority {
    /// Refusal code for an ordered attempt that ended after its test process was launched and sends no evidence:
    /// the adapter's run came back inconclusive, or a result this Worker cannot vouch for (B-28). The controller
    /// ends the attempt on it instead of renewing it; it is never read as a pass or a failure.
    nonisolated static let endedInconclusive = "inconclusive"
    nonisolated static func endedAfterLaunch(_ orderID: UUID, _ attempt: AttemptIdentity, _ report: ExecutionReport) -> AttemptRefusalReport {
        var parts: [String] = []
        if let detail = report.adapterDetail { parts.append(detail) }
        if let code = report.exitCode { parts.append("exit \(code)") }
        if let verdict = report.verdict { parts.append("verdict \(verdict.rawValue)") }
        if !report.doubts.isEmpty { parts.append("doubts " + report.doubts.map(\.rawValue).joined(separator: ",")) }
        parts.append(report.cleanupConfirmed == true ? "cleanup confirmed" : "cleanup unconfirmed")
        // Core carries printable ASCII without a path; anything else is left out rather than sent.
        let text = String(parts.joined(separator: "; ").unicodeScalars.filter { $0.isASCII && $0.value >= 0x20 && $0.value < 0x7F && $0 != "/" }.prefix(512))
        return .init(orderID: orderID, attempt: attempt, refusal: endedInconclusive, adapterRefusal: report.adapterRefusal,
                     detail: text.isEmpty ? nil : text, cleanupConfirmed: report.cleanupConfirmed == true)
    }
    private let journal: RecoveryJournal
    private let owner: QualifiedProcessIdentity
    private let clock: any MonotonicClock
    private(set) var supervisor: AuthoritySupervisor?
    private let processes: any OwnedProcessInspecting
    private let storage: WorkerStorage
    /// The owner's local unit permission, read again for every order. Nil grants nothing, ever.
    private let permissions: UnitPermissionStore?
    /// The permission the running attempt was launched under, so revoking it fences that attempt.
    private var running: (grant: UUID, attempt: AttemptIdentity)?
    private let runner: any UnitRunning
    private let simulator: any OwnedSimulatorStopping
    private var admission: AdmissionCoordinator?
    private(set) var drain: DrainController?
    private weak var local: ServiceSupervisor?

    /// There is no controller identity to journal on a new installation until
    /// the first authenticated presentation. Reconnecting never replaces this owner.
    private func bindDrain() {
        guard drain == nil, let supervisor, let admission else { return }
        drain = DrainController(supervisor: supervisor, admission: admission, stopService: { [weak local] in
            local?.stopDrained() ?? false
        })
        local?.observe(drain)
    }

    /// The owner's unit permission through the signed local client: `status`, `permit` with the request's bytes,
    /// or `revoke`. A new permission waits for the running attempt to end; a revocation never waits, and fences
    /// the attempt running under the permission it removes, through the journal like any operator stop.
    func permission(_ action: String, payload: Data = Data()) -> PermissionReport {
        guard let permissions else { return .init(state: .none, refusal: .storage) }
        func report(outcome: PermissionReport.Outcome? = nil, refusal: UnitPermission.Refusal? = nil, stopped: Bool? = nil) -> PermissionReport {
            let found: UnitPermission?
            do { found = try permissions.current() } catch {
                return .init(state: .none, outcome: outcome, refusal: refusal ?? error as? UnitPermission.Refusal ?? .unsafe, stopped: stopped)
            }
            let state: PermissionReport.State
            switch found {
            case nil: state = .none
            case let found? where found.consumedBy != nil: state = .consumed
            case let found? where permissions.now() >= found.notAfter: state = .expired
            default: state = .ready
            }
            return .init(state: state, grant: found?.grant, outcome: outcome, refusal: refusal, stopped: stopped)
        }
        do {
            switch action {
            case "status": return report()
            case "permit":
                guard running == nil, supervisor?.snapshot.attempts.contains(where: \.isActive) != true else { return report(refusal: .busy) }
                _ = try permissions.permit(payload)
                return report(outcome: .permitted)
            case "revoke":
                let removed = try permissions.revoke()
                guard let removed, let running, running.grant == removed.grant else { return report(outcome: .revoked) }
                return report(outcome: .revoked, stopped: drain?.stopCurrentWork(expected: running.attempt) != nil)
            default: return report(refusal: .malformed)
            }
        } catch {
            return report(refusal: error as? UnitPermission.Refusal ?? .storage)
        }
    }

    func localControl(_ action: String) -> DrainStatus? {
        guard let drain else { return nil }
        switch action {
        case "status": break
        case "pause": guard drain.status.phase != .draining, drain.pause() else { return nil }
        case "resume": guard drain.resume() else { return nil }
        case "stopAfterCurrentWork": guard drain.stopAfterCurrentWork() else { return nil }
        default:
            guard let target = WorkerControl.stopTarget(action),
                  drain.stopCurrentWork(expected: target) != nil else { return nil }
        }
        return drain.status
    }

    // A product can arrive before admission supplies a label. Never borrow
    // another reservation's name, or treat the partition ID as a work title.
    private var transfer: (UUID, ServiceWork)?
    private var latest: ServiceWork?
    var work: ServiceWork? {
        if latest?.stage == .testing { return latest }
        return transfer?.1 ?? latest
    }

    func receiving(_ partition: String, request: UUID) {
        let title = admission?.snapshot().records.first {
            $0.origin == .controller && $0.state == .admitted && $0.binding.attempt.partitionID == partition
        }?.label
        transfer = (request, ServiceWork(partition: partition, title: title, stage: .transfer))
    }

    func received(_ request: UUID) {
        if transfer?.0 == request { transfer = nil }
    }

    private var receiver = UnitOrderReceiver()
    private(set) var execution: Task<PartitionResult, Error>?

    // One serial, blocking file/transport owner. Neither the control reader nor
    // Swift's cooperative pool waits for disk, a write completion or a checkpoint.
    private let outbox = DispatchQueue(label: "SignalboxWorker.receipts")
    private var transport: PairedReceiptTransport?

    func attach(_ channel: PairedReceiptTransport) {
        transport?.cancel()
        transport = channel
        guard let supervisor, let drain, let evidence = storage.evidence,
              drain.beginReplay() else { return }
        outbox.async {
            defer { drain.endReplay() }
            ReceiptUploader(transport: channel, evidenceRoot: evidence, ledger: supervisor).resume(afterEach: drain.uploadSettled)
        }
    }

    static func localOwner(_ machine: MachineIdentity) throws -> QualifiedProcessIdentity {
        var boot = [CChar](repeating: 0, count: 64), length = boot.count
        guard sysctlbyname("kern.bootsessionuuid", &boot, &length, nil, 0) == 0,
              let generation = UUID(uuidString: String(cString: boot)),
              let process = OwnedProcessInspector.record(of: getpid()) else { throw JournalFailure.storage }
        return .init(machine: machine, bootGeneration: generation, processID: process.processID,
                     startNanoseconds: process.startMicroseconds * 1000)
    }

    /// The service's one start of recovery: the authority, or why there is none (B-37). The reason is kept rather than
    /// thrown away; what is refused and why is unchanged. An owner identity this process cannot read is not a journal
    /// problem, so it is `unknown`, never `folder`.
    static func start(storage: WorkerStorage, owner: () throws -> QualifiedProcessIdentity,
                      permissions: UnitPermissionStore? = nil) -> (authority: ServiceAuthority?, problem: RecoveryProblem?) {
        guard let owner = try? owner() else { return (nil, .unknown) }
        do { return (try ServiceAuthority(storage: storage, owner: owner, permissions: permissions), nil) }
        catch { return (nil, RecoveryProblem.of(error)) }
    }
    init(storage: WorkerStorage, owner: QualifiedProcessIdentity,
         clock: any MonotonicClock = SleepCountingClock(),
         processes: any OwnedProcessInspecting = OwnedProcessInspector(),
         permissions: UnitPermissionStore? = nil, runner: any UnitRunning = UnitExecutorChild(),
         simulator: any OwnedSimulatorStopping = SimulatorShutdown()) throws {
        self.storage = storage
        self.permissions = permissions
        self.runner = runner
        self.simulator = simulator
        guard let directory = storage.journal else { throw JournalFailure.storage }
        journal = try RecoveryJournal(directory: directory)
        self.owner = owner
        self.clock = clock
        self.processes = processes
        if let prior = try journal.load() {
            supervisor = try AuthoritySupervisor(controller: prior.controller, clock: clock, localOwner: owner,
                                                 journal: journal, processes: processes)
            if let last = supervisor?.journaled.last, last.fence == .operatorStopped {
                latest = ServiceWork(partition: last.identity.partitionID, title: nil, stage: .result, verdict: .unableToVerify)
            }
        }
    }

    /// No active runner exists at startup. Only a prior grant can be recovered.
    func recover(cache: ArtifactCache?, admission: AdmissionCoordinator) async {
        guard let supervisor, supervisor.journalState == .current, supervisor.report.quarantined else { return }
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                supervisor.reconcile(.init(reference: { attempt in
                    if let digest = try? ArtifactDigest(sha256: attempt.manifestDigest) {
                        _ = cache?.pin(digest, owner: attempt.binding.backendAttemptID.uuidString)
                    }
                }, recover: { admission.reconcile($0) }, confirmed: { attempt in
                    if let digest = try? ArtifactDigest(sha256: attempt.manifestDigest) {
                        cache?.unpin(digest, owner: attempt.binding.backendAttemptID.uuidString)
                    }
                }))
                continuation.resume()
            }
        }
    }

    var canAdmit: Bool {
        // A new, empty journal has nothing to recover. Admission alone cannot start an attempt.
        guard let supervisor else { return true }
        return supervisor.current().snapshot.admission == .accepting && !supervisor.report.quarantined
    }

    func receive(_ frame: ControlFrame, presentation: PairedAuthority,
                 peer: PresentedController, approval: ControllerApproval) throws {
        if supervisor == nil {
            guard case .presentController = frame.operation else { throw PairingFailure.wrongOperation }
            supervisor = try AuthoritySupervisor(controller: presentation.controller, clock: clock,
                                                 localOwner: owner, journal: journal, processes: processes)
        }
        // Control beats while it polls a ticket. No execution clock exists
        // until the order arrives, so a waiting beat grants no authority.
        if case .renewAttempt(let id, _) = frame.operation, id.run.controller == presentation.controller,
           supervisor?.snapshot.controller == presentation.controller,
           admission?.snapshot().records.contains(where: {
               $0.origin == .controller && $0.binding.attempt == id && [.waiting, .admitted].contains($0.state)
           }) == true, supervisor?.journaled.contains(where: { $0.identity == id }) == false {
            _ = try ControlFrameCodec.authorize(ControlFrameCodec.encode(frame), approval: approval, peer: peer)
            return
        }
        let previous = supervisor?.snapshot.controller
        do {
            try supervisor?.receive(frame, presentation: presentation, peer: peer, approval: approval)
        } catch AuthorityRefusal.core(.notActive) {
            // Control beats until the final checkpoint. A completed order has no
            // execution clock to extend. Leave Core and the journal unchanged.
            guard case .renewAttempt(let id, _) = frame.operation,
                  id.run.controller == presentation.controller, supervisor?.standing(of: id) == .completed,
                  supervisor?.journaled.contains(where: { $0.identity == id && $0.orderID != nil }) == true
            else { throw AuthorityRefusal.core(.notActive) }
            return
        }
        bindDrain()
        if previous != supervisor?.snapshot.controller { receiver = UnitOrderReceiver() }
    }

    func submit(_ frame: ControlFrame, paired: PairedAuthority, worker: MachineIdentity,
                approval: ControllerApproval, peer: PresentedController, cache: ArtifactCache,
                product: ProductOffer, acknowledgement: ProductAcknowledgement,
                record: ArtifactCacheRecord, observed: WorkerCapabilities) throws {
        guard case .unitOrder(let order) = frame.operation else { throw PairingFailure.wrongOperation }
        // The owner's permission comes first and from this Mac alone: nothing in the order can supply it.
        guard let permissions, let permission = try permissions.current() else { throw UnitPermission.Refusal.missing }
        if let refusal = permission.refusal(for: order, on: worker, at: permissions.now()) { throw refusal }
        guard let transport, worker == owner.machine, let supervisor, let drain, supervisor.snapshot.controller == paired.controller, canAdmit,
              let admission, let reservation = admission.snapshot().records.first(where: {
                  $0.origin == .controller && $0.state == .admitted && $0.binding.attempt == order.binding.attempt
              }), let arena = storage.arena, let evidence = storage.evidence,
              cache.lookup(record.manifestDigest)?.record == record else { throw PairingFailure.wrongOperation }

        let manifest = product.manifest
        var trial = receiver
        let selection = try trial.receive(ControlFrameCodec.encode(frame), paired: paired, worker: worker,
            approval: approval, peer: peer, admitted: reservation.binding, acknowledged: acknowledgement,
            manifest: manifest, inventory: manifest.entries, environment: manifest.environment,
            evidence: product.evidence, capabilities: observed)
        guard !selection.isReplay else { throw PairingFailure.wrongOperation }
        let attempt = reservation.binding.attempt
        let command = PartitionCommand(attempt: .init(run: attempt.run, partitionID: attempt.partitionID,
            generation: attempt.generation), artifactID: record.manifestDigest.sha256)
        let offer = ArtifactOffer(manifestDigest: record.manifestDigest, provenanceDigest: record.provenanceDigest,
            candidateTree: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
            partition: manifest.partition, environment: manifest.environment, remoteEvidence: product.evidence)
        let executor = try PartitionExecutor(cache: cache, admission: admission, runner: runner, simulator: simulator,
            capabilities: { observed }, clock: clock, controller: paired.controller, localOwner: owner,
            roots: .init(arena: arena, evidence: evidence), supervisor: supervisor)
        let partition = PartitionOrder(command: command, envelope: permission.envelope, offer: offer)
        // Spent before the launch and given back only if nothing started, so it can never launch twice.
        try permissions.consume(permission, by: frame.requestID)
        let started: Task<PartitionResult, Error>
        do { started = try executor.submit(partition, selection: selection) }
        catch { permissions.restore(permission, from: frame.requestID); throw error }
        running = (permission.grant, attempt)
        let context = PairedReceiptContext(order: order, orderID: frame.requestID, pin: peer.fingerprint)
        let name = reservation.label
        latest = ServiceWork(partition: attempt.partitionID, title: name, stage: .testing)
        execution = Task {
            let result: PartitionResult
            defer { if running?.attempt == attempt { running = nil } }
            do { result = try await started.value }
            catch {
                let report = executor.status
                latest = ServiceWork(partition: attempt.partitionID, title: name, stage: .result, verdict: .unableToVerify,
                                     refusal: report.refusal, adapterRefusal: report.adapterRefusal, adapterDetail: report.adapterDetail)
                // No evidence will follow, so the controller is told why instead of renewing the attempt until its
                // deadline: before any test, with the refusal (B-24); after the test process was launched, as an
                // inconclusive end with the owner's word on cleanup, which it has now settled where it could (B-28).
                if report.beforeAnyTest == true {
                    try? (self.transport ?? transport).refuse(.init(orderID: context.orderID, attempt: attempt,
                        refusal: report.refusal ?? ExecutionRefusal.adapter.code, adapterRefusal: report.adapterRefusal,
                        detail: report.adapterDetail, cleanupConfirmed: report.cleanupConfirmed == true))
                } else {
                    try? (self.transport ?? transport).refuse(Self.endedAfterLaunch(context.orderID, attempt, report))
                }
                // An adapter refusal may leave a reservation but no result.
                outbox.async { drain.collectionSettled(for: attempt, uploading: false) }
                throw error
            }
            latest = ServiceWork(partition: attempt.partitionID, title: name, stage: .result,
                                 verdict: result.report.verdict ?? .unableToVerify)
            let channel = self.transport ?? transport
            outbox.async {
                do {
                    var receipt = try ResultCollector(evidenceRoot: evidence).collect(result, order: partition)
                    receipt.paired = context
                    drain.collectionSettled(for: attempt, uploading: true)
                    let uploader = ReceiptUploader(transport: channel, evidenceRoot: evidence, ledger: supervisor)
                    let upload = uploader.upload(receipt)
                    drain.uploadSettled(upload)
                    // This Worker's own transport would not offer it: a result it cannot vouch for never reaches the
                    // controller as evidence. It is told the attempt ended, so it stops renewing it (B-28).
                    if upload.stage == .refused, upload.refusal == PairedReceiptTransport.unverified {
                        try? channel.refuse(Self.endedAfterLaunch(context.orderID, attempt, result.report))
                    }
                } catch {
                    // Foreign results cannot be attributed to this order. Preserve them locally.
                    drain.collectionSettled(for: attempt, uploading: false)
                    try? channel.refuse(Self.endedAfterLaunch(context.orderID, attempt, result.report))
                }
            }
            return result
        }
        receiver = trial
    }

    static func connect(_ pairing: PairingService, authority: ServiceAuthority?, admission: AdmissionService,
                        local: ServiceSupervisor? = nil, readiness: ReadinessService? = nil,
                        capabilities: (@MainActor () -> WorkerCapabilities?)? = nil) {
        let readiness = readiness ?? ReadinessService()
        let capabilities = capabilities ?? { readiness.artifactCapabilities }
        authority?.local = local
        authority?.admission = admission.coordinator
        authority?.bindDrain()
        local?.authority = authority
        readiness.admission = { [weak authority] in authority?.supervisor?.snapshot.admission ?? .accepting }
        admission.blockers = {
            if let reasons = authority?.drain?.blockers(), !reasons.isEmpty { return reasons }
            guard authority?.canAdmit == true else { return ["Worker recovery unavailable"] }
            return readiness.admissionBlockers()
        }
        admission.send = { [weak pairing] response in
            guard let pairing else { throw PairingFailure.closed }
            try await pairing.publishAdmission(response)
        }
        pairing.onControl = { frame, lane in
            if try lane.route(frame, capabilities: capabilities(), service: authority) { return }
            // An acquisition can already be on the admission queue when
            // the menu requests a drain. Recheck after its reply or failure.
            defer {
                if frame.operation.kind == .admissionRequest, let drain = authority?.drain,
                   drain.status.phase == .draining {
                    DispatchQueue.global().async { _ = drain.settle() }
                }
            }
            try await admission.route(frame) { try await readiness.handleControl($0) }
        }
    }
}

#if SERVICE_HELPER
@main enum WorkerServiceMain {
    static func main() {
        let storage = WorkerStorage()
        let supervisor = ServiceSupervisor(storage: storage) {
            // Exit this process only, after the reply has been sent. No other process is searched or signalled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { exit(0) }
        }
        Task { @MainActor in
            let machine = ReadinessService.installationSource().machine
            let admission = AdmissionService.production(machine: machine, holdService: { supervisor.setActiveWork($0) })
            let cache = storage.cache.flatMap { try? ArtifactCache(root: $0) }
            let (authority, problem) = ServiceAuthority.start(storage: storage, owner: { try ServiceAuthority.localOwner(machine) },
                                                              permissions: .production(installation: machine.installationID))
            supervisor.recoveryProblem = problem
            await authority?.recover(cache: cache, admission: admission.coordinator)
            PairingService.shared.artifactCache = cache
            ServiceAuthority.connect(.shared, authority: authority, admission: admission, local: supervisor, readiness: .shared)
            ReadinessService.shared.controllerContactAge = { PairingService.shared.contactAge() }
            ReadinessService.shared.activeWork = { supervisor.state().activeWorkID }
            ReadinessService.shared.onPublication = { value in try await PairingService.shared.publish(value) }
            ReadinessService.shared.onSnapshotResponse = { value in try await PairingService.shared.publishSnapshot(value) }
            // Clears the context at once and does not wait for the observation that follows: this runs
            // in the middle of the reply to "Request pairing".
            PairingService.shared.onDisconnect = { _ = ReadinessService.shared.clearControllerContext() }
            ReadinessService.shared.start()
        }
        let delegate = WorkerServiceListener(supervisor: supervisor)
        let listener = NSXPCListener(machServiceName: WorkerServiceIdentity.helper)
        listener.setConnectionCodeSigningRequirement(WorkerServiceIdentity.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate
        listener.resume()
        withExtendedLifetime((delegate, listener)) { dispatchMain() }
    }
}
#endif
