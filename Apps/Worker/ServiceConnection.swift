import Foundation
import SignalboxCore
import ServiceManagement
import SwiftUI

enum ServiceRegistration: String, Codable, CaseIterable {
    case missing, approvalRequired, enabled, unavailable
    var label: String {
        switch self {
        case .missing: "Service not installed"
        case .approvalRequired: "Service approval required"
        case .enabled: "Connecting to service"
        case .unavailable: "Service configuration unavailable"
        }
    }
}
@MainActor protocol ServiceRegistering {
    var status: ServiceRegistration { get }
    func register() throws
    func unregister() async throws
}
@MainActor struct SystemServiceRegistration: ServiceRegistering {
    private var service: SMAppService { .agent(plistName: WorkerServiceIdentity.plist) }
    var status: ServiceRegistration {
        switch service.status {
        case .notRegistered: .missing
        case .requiresApproval: .approvalRequired
        case .enabled: .enabled
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }
    func register() throws { try service.register() }
    func unregister() async throws { try await service.unregister() }
}
protocol ServiceTransport: AnyObject {
    @MainActor func localControl(_ action: String, expected: UUID?) async throws -> DrainStatus
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot
    func snapshot() async throws -> ServiceSessionSnapshot
    func stopIfIdle() async throws -> Bool
    func enrolment(action: String) async throws -> EnrolmentReport
    func permission(action: String, payload: Data) async throws -> PermissionReport
    func close()
}

extension ServiceTransport {
    func localControl(_ action: String, expected: UUID?) async throws -> DrainStatus { throw XPCServiceTransport.Failure.unavailable }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication { throw XPCServiceTransport.Failure.unavailable }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot { throw XPCServiceTransport.Failure.unavailable }
    func enrolment(action: String) async throws -> EnrolmentReport { throw XPCServiceTransport.Failure.unavailable }
    func permission(action: String, payload: Data) async throws -> PermissionReport { throw XPCServiceTransport.Failure.unavailable }
}

/// Completes once across a reply, invalidation, error and timeout; never blocks a cooperative thread.
private final class ServiceReply<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Value, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
        pending?.resume(with: result)
    }
}
final class XPCServiceTransport: ServiceTransport {
    enum Failure: Error { case unavailable, invalidReply }
    private var connection: NSXPCConnection?
    private let makeConnection: () -> NSXPCConnection
    private let serverRequirement: String
    private let timeout: TimeInterval
    /// The requirement is injectable only so an ad-hoc test build can drive the real route (H-02);
    /// the menu always uses the default.
    init(serverRequirement: String = WorkerServiceIdentity.requirement(WorkerServiceIdentity.helper), timeout: TimeInterval = 5,
         makeConnection: @escaping () -> NSXPCConnection = { NSXPCConnection(machServiceName: WorkerServiceIdentity.helper) }) {
        self.makeConnection = makeConnection; self.serverRequirement = serverRequirement; self.timeout = timeout
    }
    private func connect() -> NSXPCConnection {
        if let connection { return connection }
        let value = makeConnection()
        value.remoteObjectInterface = NSXPCInterface(with: WorkerServiceRPC.self)
        value.setCodeSigningRequirement(serverRequirement)
        value.resume(); connection = value
        return value
    }
    private func request<Value>(_ operation: @escaping (any WorkerServiceRPC, ServiceReply<Value>) -> Void) async throws -> Value {
        let connection = connect()
        return try await withCheckedThrowingContinuation { continuation in
            let reply = ServiceReply(continuation)
            let timeoutWork = DispatchWorkItem { reply.finish(.failure(Failure.unavailable)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
            connection.invalidationHandler = { reply.finish(.failure(Failure.unavailable)); timeoutWork.cancel() }
            connection.interruptionHandler = { reply.finish(.failure(Failure.unavailable)); timeoutWork.cancel() }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                reply.finish(.failure(error)); timeoutWork.cancel()
            }) as? any WorkerServiceRPC else { reply.finish(.failure(Failure.unavailable)); return }
            operation(proxy, reply)
        }
    }
    func snapshot() async throws -> ServiceSessionSnapshot {
        try await request { proxy, reply in
            proxy.snapshot { data in reply.finish(Result { try JSONDecoder().decode(ServiceSessionSnapshot.self, from: data) }) }
        }
    }
    func stopIfIdle() async throws -> Bool {
        try await request { proxy, reply in proxy.stopIfIdle { reply.finish(.success($0)) } }
    }
    func enrolment(action: String) async throws -> EnrolmentReport {
        try await request { proxy, reply in
            proxy.enrolment(action: action) { data in reply.finish(Result { try JSONDecoder().decode(EnrolmentReport.self, from: data) }) }
        }
    }
    func permission(action: String, payload: Data) async throws -> PermissionReport {
        try await request { proxy, reply in
            proxy.permission(action: action, payload: payload) { data in
                reply.finish(Result { try JSONDecoder().decode(PermissionReport.self, from: data) })
            }
        }
    }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot {
        try await request { proxy, reply in
            proxy.pairing(action: action, payload: payload) { data in
                reply.finish(Result { try JSONDecoder().decode(PairingSnapshot.self, from: data) })
            }
        }
    }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication {
        try await request { proxy, reply in
            proxy.readiness(action: action, payload: payload) { data in
                reply.finish(Result { try JSONDecoder().decode(ReadinessPublication.self, from: data) })
            }
        }
    }
    func localControl(_ action: String, expected: UUID? = nil) async throws -> DrainStatus {
        // The signing check can reject the reply after a request has reached
        // the peer. Authenticate a read first, then address only that lifetime.
        let session = try await snapshot().sessionID
        guard expected == nil || expected == session else { throw Failure.invalidReply }
        return try await request { proxy, reply in
            proxy.localControl(action: action, session: session.uuidString) { data in
                reply.finish(Result { try JSONDecoder().decode(DrainStatus.self, from: data) })
            }
        }
    }
    func close() { connection?.invalidate(); connection = nil }
    deinit { connection?.invalidate() }
}

@MainActor final class ServiceConnection: ObservableObject {
    @Published private(set) var registration: ServiceRegistration = .missing
    @Published private(set) var session: ServiceSessionSnapshot?
    @Published private(set) var pairing = PairingSnapshot(status: "Unpaired")
    @Published private(set) var issue: String?
    @Published private(set) var readiness: NativeReadinessContact?
    private var readinessReceiver: NativeReadinessReceiver?
    private var readinessSource: SourceIdentity?
    private let registrar: any ServiceRegistering
    private let transport: any ServiceTransport
    var preview: PreviewServiceTransport? { transport as? PreviewServiceTransport }
    convenience init() { self.init(registrar: SystemServiceRegistration(), transport: XPCServiceTransport()) }
    init(registrar: any ServiceRegistering, transport: any ServiceTransport) {
        self.registrar = registrar; self.transport = transport
    }
    @Published private(set) var changingMode = false
    @Published private(set) var lastWork: ServiceWork?
    private var revision = 0

    var admissionAction: WorkerControl? {
        guard session?.stopping == false, registration == .enabled else { return nil }
        switch session?.mode {
        case .accepting: return .pause
        case .paused, .draining: return .resume
        default: return nil
        }
    }

    var controls: [WorkerControl] {
        guard admissionAction != nil, let phase = session?.mode else { return [] }
        return WorkerControlsView.offered(.init(phase: phase, activeAttempt: session?.activeAttempt))
    }

    /// An immediate stop someone at this Mac asked for and has not confirmed (S-49): the service lifetime and the
    /// exact attempt shown when it was asked, and the job the confirmation names.
    struct StopConfirmation: Equatable {
        let session: UUID
        let attempt: AttemptIdentity
        let work: ServiceWork
    }
    @Published private(set) var stopConfirmation: StopConfirmation?
    /// A confirmation that no longer matched what is running, so nothing was sent. Cleared by the next ask.
    @Published private(set) var stopRefused = false
    /// The confirmation an immediate stop of the shown job would need, or nil when the menu cannot name that job
    /// for certain: no current reading, another lifetime or attempt, or work without its attempt.
    func stopTarget(shown: ServiceSessionSnapshot?) -> StopConfirmation? {
        guard !changingMode, controls.contains(.stopCurrentWork), let live = session, let shown,
              shown.sessionID == live.sessionID, let attempt = shown.activeAttempt, attempt == live.activeAttempt,
              ActiveJobView.current(self), let work = lastWork, work.stage != .result, work.partition == attempt.partitionID
        else { return nil }
        return .init(session: live.sessionID, attempt: attempt, work: work)
    }
    /// Asks to stop the shown job now. Nothing is sent until it is confirmed.
    @discardableResult func askToStopNow(shown: ServiceSessionSnapshot?) -> Bool {
        stopRefused = false
        stopConfirmation = stopTarget(shown: shown)
        return stopConfirmation != nil
    }
    /// Sends nothing.
    func cancelStopNow() { stopConfirmation = nil }
    /// Sends one immediate stop for the attempt shown when it was asked, only while that is still the attempt in
    /// hand. A second confirmation, or one for a successor, sends nothing.
    func confirmStopNow() async {
        guard !changingMode, let pending = stopConfirmation else { return }
        stopConfirmation = nil
        guard let live = session, live.sessionID == pending.session, live.activeAttempt == pending.attempt,
              stopTarget(shown: live) == pending else { stopRefused = true; return }
        await request(.stopCurrentWork, shown: live)
    }
    /// A pending confirmation that the latest snapshot no longer matches is withdrawn and said to be.
    private func withdrawStaleConfirmation() {
        guard let pending = stopConfirmation, stopTarget(shown: session) != pending else { return }
        stopConfirmation = nil
        stopRefused = true
    }
    func request(_ control: WorkerControl, shown: ServiceSessionSnapshot? = nil) async {
        guard !changingMode, controls.contains(control), let live = session,
              shown == nil || shown?.sessionID == live.sessionID,
              control != .stopCurrentWork || shown == nil || shown?.activeAttempt == live.activeAttempt,
              let action = control.request(for: shown?.activeAttempt ?? live.activeAttempt) else { return }
        let id = live.sessionID
        guard registrar.status == .enabled else { await refresh(); return }
        revision += 1
        let sent = revision
        changingMode = true
        defer { changingMode = false }
        do {
            let reply = try await transport.localControl(action, expected: id)
            guard sent == revision else { return }
            guard registrar.status == .enabled else { disconnect(); registration = registrar.status; return }
            session?.mode = reply.phase
            session?.recorded = reply.recorded
            session?.activeAttempt = reply.activeAttempt
            session?.holds = reply.holds
            stopRefused = false
            if reply.phase == .stopped { lastWork = nil }
        } catch {
            guard sent == revision else { return }
            disconnect()
            issue = "Service connection unavailable"
        }
    }

    var storage: WorkerStorageLocations? { session?.storage }
    var label: String { issue ?? (session == nil ? registration.label : "Service connected") }
    func refresh() async {
        registration = registrar.status
        guard !changingMode || registration != .enabled else { return }
        revision += 1
        let poll = revision
        issue = nil
        guard registration == .enabled else { disconnect(); return }
        do {
            let value = try await transport.snapshot()
            guard revision == poll else { return }
            // Consent may have been revoked during an in-flight reply.
            registration = registrar.status
            guard registration == .enabled else { disconnect(); return }
            session = value
            lastWork = value.work
            await refreshReadiness()
            withdrawStaleConfirmation()
            if value.activeAttempt == nil { stopRefused = false }
            if let snapshot = try? await transport.pairing(action: "snapshot", payload: Data()), revision == poll { pairing = snapshot }
        } catch {
            guard revision == poll else { return }
            disconnect(); registration = registrar.status
            if registration == .enabled { issue = "Service connection unavailable" }
        }
    }
    func refreshReadiness(action: String = "snapshot", payload: Data = Data()) async {
        if let publication = try? await transport.readiness(action: action, payload: payload) {
            if readinessSource != publication.event.source {
                readinessSource = publication.event.source; readinessReceiver = .init(source: publication.event.source)
            }
            // A repeated poll is not a fresh heartbeat and must not reset receipt age.
            if readiness?.source.generation != publication.event.generation || readiness?.source.sequence != publication.event.sequence {
                readinessReceiver?.receive(publication, at: WorkerMonotonicClock().nowNanoseconds())
                if readinessReceiver?.contact(clock: WorkerMonotonicClock()).source.snapshotRequired == true,
                   let full = try? await transport.readiness(action: "reconcile", payload: Data()), full.event.source == readinessSource, full.event.kind == .full {
                    readinessReceiver?.receive(full, at: WorkerMonotonicClock().nowNanoseconds())
                }
            }
        }
        readiness = readinessReceiver?.contact(clock: WorkerMonotonicClock())
    }
    func install() async {
        do {
            try registrar.register()
            await refresh()
            if session?.mode == .draining { await request(.resume) }
        }
        catch { registration = registrar.status; issue = "Service registration failed"; disconnect() }
    }
    func stop() async {
        guard registrar.status == .enabled else { await refresh(); return }
        do {
            guard try await transport.stopIfIdle() else { issue = "Active work prevents stopping"; return }
            try await registrar.unregister(); disconnect(); registration = registrar.status; issue = nil
        } catch { disconnect(); registration = registrar.status; issue = "Service stop failed" }
    }
    /// The owner's local enrolment through the signed service, which writes its own records (S-44). Nil when
    /// the service could not be asked.
    func enrol(_ action: String) async -> EnrolmentReport? {
        guard registrar.status == .enabled else { await refresh(); return nil }
        do { return try await transport.enrolment(action: action) }
        catch { disconnect(); registration = registrar.status; issue = "Service connection unavailable"; return nil }
    }
    /// The owner's unit permission through the signed service, which writes and removes its own record (S-45).
    /// Nil when the service could not be asked.
    func permit(_ action: String, payload: Data = Data()) async -> PermissionReport? {
        guard registrar.status == .enabled else { await refresh(); return nil }
        do { return try await transport.permission(action: action, payload: payload) }
        catch { disconnect(); registration = registrar.status; issue = "Service connection unavailable"; return nil }
    }
    func pair(_ action: String, payload: Data = Data()) async {
        do { pairing = try await transport.pairing(action: action, payload: payload) }
        catch { pairing = .init(status: "Pairing failed") }
    }
    func disconnect() {
        revision += 1; transport.close(); session = nil; pairing = .init(status: "Unpaired")
        if stopConfirmation != nil { stopConfirmation = nil; stopRefused = true }
    }
}

struct WorkerServiceMenu: View {
    @ObservedObject var connection: ServiceConnection
    var language: String
    /// Whether the blocker list starts open: closed in the menu a person opens, open in a capture that shows it (S-21).
    var blockersExpanded = false
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The menu's own pairing panel, with the actions it always had.
    private func pairingView(inSetupStep: Bool) -> PairingView {
        PairingView(snapshot: connection.pairing, language: language,
            begin: { address in Task { await connection.pair("begin", payload: (try? JSONEncoder().encode(address)) ?? Data()) } },
            approve: { token in Task { await connection.pair("approve", payload: (try? JSONEncoder().encode(token)) ?? Data()) } },
            revoke: { Task { await connection.pair("revoke") } },
            createIdentity: { Task { await connection.pair("createIdentity") } }, inSetupStep: inSetupStep, showsDetails: false)
    }
    /// What a setup step's button does: an action the menu already had, or the system's own Login Items, which asks
    /// the service for nothing. Pairing is requested from the address form, so its button is the form's.
    private func perform(_ action: SetupSteps.Action) {
        switch action {
        case .install: Task { await connection.install() }
        case .openLoginItems: SMAppService.openSystemSettingsLoginItems()
        case .createIdentity: Task { await connection.pair("createIdentity") }
        case .pair, .approve: break
        }
    }
    var body: some View {
        // On a short display everything above the footer scrolls and the footer stays (S-53).
        ShortDisplayColumn {
            menuBody.padding([.horizontal, .top], 20).padding(.bottom, 12)
        } footer: {
            // No Refresh service: the menu bar asks every five seconds. The footer names the paired Studio, then
            // Settings… and Quit menu, which says the service keeps running (S-24, S-51).
            MenuFooter(studio: MenuFooter.studio(connection.pairing, language: language), language: language)
                .padding([.horizontal, .bottom], 20)
        }.frame(width: MenuFooter.width, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
    private var menuBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            // This Mac's name and its one status lead (S-18), then the job in hand, the one simulator place and
            // whether new work may start, each said once (S-47).
            let status = MenuStatus.of(connection)
            MenuStatusHeader(status: status, pairing: connection.pairing, language: language,
                             heard: ReadinessView.currentHeard(connection.readiness, language))
            // Why the service's recovery could not start, and what would let it, under the status that says so (B-37).
            if let problem = connection.session?.recoveryProblem {
                RecoveryProblemView(problem: problem, language: language)
            }
            let steps = SetupSteps.of(connection)
            let active = connection.lastWork.map { $0.stage != .result } == true
            if let work = connection.lastWork {
                ActiveJobView(work: work, current: ActiveJobView.current(connection), language: language)
            }
            // A paired Mac's one simulator place, the largest thing in its menu (S-20).
            let place = SimulatorPlace.of(connection.readiness)
            let placeShown = steps == nil && connection.session != nil
            if placeShown {
                SimulatorPlaceView(place: active ? place.withoutWork() : place, language: language)
            }
            // The place carries the age of old capacity itself (S-48); readiness then does not say it again.
            let ageInPlace = placeShown && place.ageLine(language) != nil && place.age != nil
            // Beside Connected — awaiting work the line says only that new work waits for the Studio's requirements (S-54).
            if steps == nil, let reading = AdmissionReading.of(session: connection.session, contact: connection.readiness, status: status) {
                AdmissionLine(reading: reading, recorded: connection.session?.recorded == true, holds: connection.session?.holds ?? [],
                              language: language, blockersExpanded: blockersExpanded,
                              allowBattery: { Task { await connection.refreshReadiness(action: "battery", payload: (try? JSONEncoder().encode(true)) ?? Data()) } })
            }
            LiveWorkerControls(connection: connection, language: language)
            // What is wrong with the service, when something is; a connected service is the status's to say, and a
            // service still to install or allow is step 1's (S-19).
            if connection.issue != nil || (connection.session == nil && steps == nil) {
                Text(text(connection.label)).accessibilityLabel(text(connection.label))
            }
            if let steps {
                // An unpaired Mac's setup as three steps (S-19); only the current one offers its button.
                SetupStepsView(steps: steps, language: language, perform: { perform(steps.action) }) {
                    switch steps.action {
                    case .openLoginItems:
                        Button(text(steps.action.key)) { perform(.openLoginItems) }.setupAction(true)
                    case .createIdentity:
                        // A failure the service reports is still said; the status the title already says is not.
                        if !SetupSteps.titleSays(connection.pairing.status) {
                            Label(text(connection.pairing.status), systemImage: "link.badge.plus")
                        }
                    case .pair, .approve:
                        pairingView(inSetupStep: true)
                    case .install:
                        EmptyView()
                    }
                }
            } else if connection.session != nil, PairingView.comparable(connection.pairing) != nil {
                // A code to compare is still shown; a paired Mac's controller, and Not paired, are the footer's (S-24).
                pairingView(inSetupStep: false)
            }
            // The place carries occupancy and the last-known work, so readiness no longer repeats them as lines. This
            // Mac's facts, its session and key, the battery switch and Stop idle service are in Settings (S-22).
            // Readiness keeps only what the lines above do not say: contact that is late, lost or unknown.
            // Before the service is installed or allowed nothing has been observed, so setup shows its progress with
            // no readiness to say is unknown (S-50).
            if steps == nil || connection.session != nil, ReadinessView.hasMenuLines(connection.readiness, showsAge: !ageInPlace) {
                ReadinessView(contact: connection.readiness, language: language, showsPlace: false, blockersExpanded: blockersExpanded,
                    showsDetails: false, showsAge: !ageInPlace, showsAdmission: false,
                    setBattery: { value in Task { await connection.refreshReadiness(action: "battery", payload: (try? JSONEncoder().encode(value)) ?? Data()) } })
            }
            // A missing service is installed from step 1; a configuration the app cannot find has no step.
            if connection.registration == .unavailable {
                Button(text("Install service")) { Task { await connection.install() } }
            }
        }
    }
}
