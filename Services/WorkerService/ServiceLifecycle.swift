import Foundation
import SignalboxCore

/// Local IPC only; these records convey no controller or execution authority.
enum WorkerServiceIdentity {
    static let team = "9372WR2F3F"
    static let client = "com.signalbox.worker"
    static let helper = "com.signalbox.worker.service"
    static let plist = helper + ".plist"
    static func requirement(_ identifier: String) -> String {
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
}
@objc protocol WorkerServiceRPC {
    func localControl(action: String, session: String, reply: @escaping (Data) -> Void)
    func snapshot(reply: @escaping (Data) -> Void)
    func readiness(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func pairing(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func stopIfIdle(reply: @escaping (Bool) -> Void)
    /// The owner's local enrolment (S-44): `status`, `enrol` or `renew`, answered with an `EnrolmentReport`.
    func enrolment(action: String, reply: @escaping (Data) -> Void)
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
    init(supervisor: ServiceSupervisor) { self.supervisor = supervisor }
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == getuid() else { return false }
        connection.setCodeSigningRequirement(WorkerServiceIdentity.requirement(WorkerServiceIdentity.client))
        connection.exportedInterface = NSXPCInterface(with: WorkerServiceRPC.self)
        connection.exportedObject = supervisor
        connection.resume()
        return true
    }
}

/// Core orders name no repository. Only a trusted local whole-run record
/// can bind the repository policy to this exact attempt and artifact.
struct UnitPermission: Sendable {
    let worker: MachineIdentity
    let repository: RepositoryIdentity
    let kind: WorkKind
    let envelope: RunEnvelope
    let digest: ArtifactDigest

    func allows(_ order: UnitOrder, on machine: MachineIdentity) -> Bool {
        worker == machine && kind == .simulatorUnit && order.partition.kind == kind &&
        !repository.key.isEmpty && envelope.repository == repository &&
        envelope.identity == order.binding.attempt.run && digest == order.acknowledgement.manifestDigest
    }
}

/// Open the owned journal before taking work. On a new installation only an
/// authenticated presentation can supply the initial controller identity.
@MainActor final class ServiceAuthority {
    private let journal: RecoveryJournal
    private let owner: QualifiedProcessIdentity
    private let clock: any MonotonicClock
    private(set) var supervisor: AuthoritySupervisor?
    private let processes: any OwnedProcessInspecting
    private let storage: WorkerStorage
    private let permission: UnitPermission?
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

    init(storage: WorkerStorage, owner: QualifiedProcessIdentity,
         clock: any MonotonicClock = SleepCountingClock(),
         processes: any OwnedProcessInspecting = OwnedProcessInspector(),
         permission: UnitPermission? = nil, runner: any UnitRunning = UnitExecutorChild(),
         simulator: any OwnedSimulatorStopping = SimulatorShutdown()) throws {
        self.storage = storage
        self.permission = permission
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
        guard case .unitOrder(let order) = frame.operation, let permission, let transport,
              worker == owner.machine, permission.allows(order, on: worker),
              let supervisor, let drain, supervisor.snapshot.controller == paired.controller, canAdmit,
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
        let started = try executor.submit(partition, selection: selection)
        let context = PairedReceiptContext(order: order, orderID: frame.requestID, pin: peer.fingerprint)
        let name = reservation.label
        latest = ServiceWork(partition: attempt.partitionID, title: name, stage: .testing)
        execution = Task {
            let result: PartitionResult
            do { result = try await started.value }
            catch {
                latest = ServiceWork(partition: attempt.partitionID, title: name, stage: .result, verdict: .unableToVerify)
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
                    drain.uploadSettled(uploader.upload(receipt))
                } catch {
                    // Foreign results cannot be attributed to this order. Preserve them locally.
                    drain.collectionSettled(for: attempt, uploading: false)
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
            let authority = try? ServiceAuthority(storage: storage, owner: ServiceAuthority.localOwner(machine))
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
