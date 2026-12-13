import Foundation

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

#if SERVICE_HELPER
@main enum WorkerServiceMain {
    static func main() {
        let storage = WorkerStorage()
        let supervisor = ServiceSupervisor(storage: storage) {
            // Exit this process only, after the reply has been sent. No other process is searched or signalled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { exit(0) }
        }
        Task { @MainActor in
            PairingService.shared.artifactCache = storage.cache.flatMap { try? ArtifactCache(root: $0) }
            ReadinessService.shared.controllerContactAge = { PairingService.shared.contactAge() }
            ReadinessService.shared.activeWork = { supervisor.state().activeWorkID }
            ReadinessService.shared.onPublication = { value in try await PairingService.shared.publish(value) }
            ReadinessService.shared.onSnapshotResponse = { value in try await PairingService.shared.publishSnapshot(value) }
            // One admission owner for the service lifetime; any ticket or reservation keeps the service alive.
            let admission = AdmissionService.production(machine: ReadinessService.installationSource().machine, holdService: { supervisor.setActiveWork($0) })
            admission.blockers = { ReadinessService.shared.admissionBlockers() }
            admission.send = { response in try await PairingService.shared.publishAdmission(response) }
            PairingService.shared.onControl = { frame in
                try await admission.route(frame) { try await ReadinessService.shared.handleControl($0) }
            }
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
