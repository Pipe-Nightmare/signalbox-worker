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
struct ServiceSessionSnapshot: Codable, Equatable, Sendable {
    let sessionID: UUID
    let processID: Int32
    let activeWorkID: String?
    let stopping: Bool
    var storage: WorkerStorageLocations? = nil
}
@objc protocol WorkerServiceRPC {
    func snapshot(reply: @escaping (Data) -> Void)
    func readiness(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func pairing(action: String, payload: Data, reply: @escaping (Data) -> Void)
    func stopIfIdle(reply: @escaping (Bool) -> Void)
}

/// One instance in the helper, independent of every UI connection.
final class ServiceSupervisor: NSObject, WorkerServiceRPC, @unchecked Sendable {
    private let lock = NSLock()
    private let storage: WorkerStorage?
    private let sessionID = UUID()
    private let processID: Int32
    private var activeWorkID: String?
    private var stopping = false
    private let pairingAction: @MainActor @Sendable (String, Data) async -> Data
    private let readinessAction: @MainActor @Sendable (String, Data) async -> Data
    private let terminateSelf: @Sendable () -> Void
    init(processID: Int32 = getpid(), storage: WorkerStorage? = nil,
         pairingAction: @escaping @MainActor @Sendable (String, Data) async -> Data = { action, payload in
             await PairingService.shared.perform(action, payload: payload)
         }, readinessAction: @escaping @MainActor @Sendable (String, Data) async -> Data = { action, payload in
             await ReadinessService.shared.perform(action, payload: payload)
         }, terminateSelf: @escaping @Sendable () -> Void) {
        self.storage = storage
        self.processID = processID; self.terminateSelf = terminateSelf; self.pairingAction = pairingAction; self.readinessAction = readinessAction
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
        // This fixed, bounded record has no user-provided encoding types.
        reply((try? JSONEncoder().encode(state())) ?? Data())
    }
    /// The one moment this service decides to stop: atomically, only with no work held, and only once.
    private func claimStop() -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard activeWorkID == nil, !stopping else { return false }
        stopping = true
        return true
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

/// Open the owned journal before taking work. On a new installation only an
/// authenticated presentation can supply the initial controller identity.
@MainActor final class ServiceAuthority {
    private let journal: RecoveryJournal
    private let owner: QualifiedProcessIdentity
    private let clock: any MonotonicClock
    private(set) var supervisor: AuthoritySupervisor?
    private let processes: any OwnedProcessInspecting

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
         processes: any OwnedProcessInspecting = OwnedProcessInspector()) throws {
        guard let directory = storage.journal else { throw JournalFailure.storage }
        journal = try RecoveryJournal(directory: directory)
        self.owner = owner
        self.clock = clock
        self.processes = processes
        if let prior = try journal.load() {
            supervisor = try AuthoritySupervisor(controller: prior.controller, clock: clock, localOwner: owner,
                                                 journal: journal, processes: processes)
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
        try supervisor?.receive(frame, presentation: presentation, peer: peer, approval: approval)
    }

    static func connect(_ pairing: PairingService, authority: ServiceAuthority?, admission: AdmissionService) {
        admission.blockers = {
            guard authority?.canAdmit == true else { return ["Worker recovery unavailable"] }
            return ReadinessService.shared.admissionBlockers()
        }
        admission.send = { [weak pairing] response in
            guard let pairing else { throw PairingFailure.closed }
            try await pairing.publishAdmission(response)
        }
        pairing.onControl = { frame, lane in
            if try lane.route(frame, capabilities: ReadinessService.shared.artifactCapabilities, service: authority) { return }
            try await admission.route(frame) { try await ReadinessService.shared.handleControl($0) }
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
            ServiceAuthority.connect(.shared, authority: authority, admission: admission)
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
