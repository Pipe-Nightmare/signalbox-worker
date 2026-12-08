import Foundation
import AppKit
import SignalboxCore

struct WorkerMonotonicClock: MonotonicClock {
    func nowNanoseconds() -> UInt64 { DispatchTime.now().uptimeNanoseconds }
}
struct ReadinessPublication: Codable, Equatable, Sendable {
    let report: ReadinessReport
    let event: SnapshotEvent
    var controllerContactAgeNanoseconds: UInt64? = nil
    var leaseObservation: LeaseReadiness? = nil
    var snapshot: ReadinessSnapshot { .init(event: event, report: report) }
}
/// Producer sequence belongs to the service lifetime; transport failure never rolls it back.
struct HeartbeatPublisher: Sendable {
    let source: SourceIdentity
    let generation: UUID
    let clock: any MonotonicClock
    private(set) var sequence: UInt64 = 0
    private var lastEmission: UInt64?
    private var previousReport: ReadinessReport?
    private var previousValues: SnapshotValues?
    mutating func publication(report: ReadinessReport, values: SnapshotValues, significant: Bool = false, controllerContactAgeNanoseconds: UInt64? = nil, leaseObservation: LeaseReadiness? = nil) -> ReadinessPublication? {
        let now = clock.nowNanoseconds()
        guard sequence < UInt64.max else { return nil }
        let due = lastEmission.map { now < $0 || now - $0 >= 10_000_000_000 } ?? true
        guard due || significant || report != previousReport || values != previousValues else { return nil }
        sequence += 1; lastEmission = now; previousReport = report; previousValues = values
        return .init(report: report, event: .init(source: source, generation: generation, sequence: sequence,
            observedAtNanoseconds: now, receivedAtNanoseconds: now, kind: .full, values: values), controllerContactAgeNanoseconds: controllerContactAgeNanoseconds, leaseObservation: leaseObservation)
    }
}
struct NativeReadinessContact: Codable, Sendable {
    let report: ReadinessReport?
    let source: SourceSnapshot
    var controllerAgeNanoseconds: UInt64? = nil
    var executionEnabled = false
    var leaseObservation: LeaseReadiness? = nil
}
/// Receipt time is set locally. Remote observation clocks are never used for freshness.
struct NativeReadinessReceiver: Sendable {
    private var receiver: SignalboxCore.ReadinessReceiver
    private var leaseObservation: LeaseReadiness?
    private var controllerContactAge: UInt64?
    init(source: SourceIdentity) { receiver = .init(source: source) }
    mutating func receive(_ publication: ReadinessPublication, at receipt: UInt64) {
        if receiver.receive(publication.snapshot, receivedAtNanoseconds: receipt) {
            controllerContactAge = publication.controllerContactAgeNanoseconds
            leaseObservation = publication.leaseObservation
        }
    }
    func contact(clock: any MonotonicClock) -> NativeReadinessContact {
        let contact = receiver.contact(clock: clock)
        let age = controllerContactAge.flatMap { base in contact.source.ageNanoseconds.flatMap { elapsed in
            let (sum, overflow) = base.addingReportingOverflow(elapsed); return overflow ? nil : sum
        } }
        return .init(report: contact.report, source: contact.source, controllerAgeNanoseconds: age, leaseObservation: leaseObservation)
    }
}

@MainActor final class ReadinessService {
    static let shared = ReadinessService()
    private let collector: ReadinessCollector
    private let clock: any MonotonicClock
    private var publisher: HeartbeatPublisher
    private var latest: ReadinessPublication?
    private var loop: Task<Void, Never>?
    private var batteryAllowed: Bool
    private let saveBattery: (Bool) -> Void
    private var presence = (awake: true, loggedIn: true)
    private var notifications: [NSObjectProtocol] = []
    var policy: ReadinessRequirements?
    var values = SnapshotValues()
    var activeWork: (() -> String?)?
    var controllerContactAge: () -> UInt64? = { nil }
    var onPublication: (ReadinessPublication) async throws -> Void = { _ in }
    init(collector: ReadinessCollector = .init(host: NativeHostReadinessObserver(), leases: AuthoritativeLeaseObserver()),
         clock: any MonotonicClock = WorkerMonotonicClock(), source: SourceIdentity? = nil,
         generation: UUID = UUID(), batteryAllowed: Bool = UserDefaults.standard.bool(forKey: "com.signalbox.worker.allow-battery"),
         saveBattery: @escaping (Bool) -> Void = { UserDefaults.standard.set($0, forKey: "com.signalbox.worker.allow-battery") }) {
        self.collector = collector; self.clock = clock; self.batteryAllowed = batteryAllowed; self.saveBattery = saveBattery
        publisher = .init(source: source ?? Self.installationSource(), generation: generation, clock: clock)
    }
    static func installationSource() -> SourceIdentity {
        let key = "com.signalbox.worker.installation-id"
        let identity = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(identity.uuidString, forKey: key)
        return .init(machine: .init(installationID: identity), localSourceID: "worker-readiness")
    }
    func setPresence(awake: Bool? = nil, loggedIn: Bool? = nil) async {
        presence = (awake ?? presence.awake, loggedIn ?? presence.loggedIn); await sample(significant: true)
    }
    func sample(significant: Bool = false, publish: Bool = true) async {
        if let activeWork {
            if let identity = activeWork() {
                values = .init(resources: ["active": .init(identity: .init(machine: publisher.source.machine, poolKind: "worker-observation", localResourceID: "active-work"), jobKey: identity)])
            } else { values = .init() }
        }
        var lease: LeaseReadiness?
        let report = collector.collect(policy: policy, batteryAllowed: batteryAllowed, awake: presence.awake, loggedIn: presence.loggedIn, leaseObserved: { lease = $0 })
        if let publication = publisher.publication(report: report, values: values, significant: significant, controllerContactAgeNanoseconds: controllerContactAge(), leaseObservation: lease) {
            latest = publication
            // Sending failure cannot erase local state or turn another observation into idle.
            if publish { try? await onPublication(publication) }
        }
    }
    func perform(_ action: String, payload: Data) async -> Data {
        if action == "battery", payload.count <= 8, let value = try? JSONDecoder().decode(Bool.self, from: payload) {
            batteryAllowed = value; saveBattery(value); await sample(significant: true)
        } else if action == "snapshot" { await sample() }
        else if action == "reconcile" { await sample(significant: true) }
        else { return Data() }
        return (try? JSONEncoder().encode(latest)) ?? Data()
    }
    /// Called only after the existing paired transport authenticates and authorizes its controller.
    func handleControl(_ frame: ControlFrame) async throws {
        switch frame.operation {
        case .readinessContext(let context):
            guard context.source == publisher.source else { throw PairingFailure.invalidCandidate }
            policy = context.requirements
            await sample(significant: true)
        case .requestSnapshot(let source):
            guard source == publisher.source else { throw PairingFailure.invalidCandidate }
            await sample(significant: true, publish: false)
            guard let latest else { throw ReadinessFailure.unavailable }
            try await onSnapshotResponse(.init(event: latest.event, report: latest.report, inReplyTo: frame.requestID))
        case .heartbeat: break
        default: throw PairingFailure.wrongOperation
        }
    }
    var onSnapshotResponse: (ReadinessSnapshot) async throws -> Void = { _ in }
    /// Why new simulator work may not be admitted now. Occupancy is left out: a busy
    /// simulator is for the lease backend to queue behind, never a reason to refuse a ticket.
    func admissionBlockers() -> [String] {
        guard let report = latest?.report else { return ["Observation unknown"] }
        return report.blockers.filter { $0 != .capacityOccupied }.map(\.label)
    }
    func clearControllerContext() async { policy = nil; await sample(significant: true) }
    func start() {
        guard loop == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        let events: [(Notification.Name, Bool?, Bool?)] = [(NSWorkspace.willSleepNotification, false, nil), (NSWorkspace.didWakeNotification, true, nil), (NSWorkspace.sessionDidResignActiveNotification, nil, false), (NSWorkspace.sessionDidBecomeActiveNotification, nil, true)]
        for (name, awake, loggedIn) in events {
            notifications.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.setPresence(awake: awake, loggedIn: loggedIn) }
            })
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
    func shutdown() {
        loop?.cancel(); loop = nil
        for notification in notifications { NSWorkspace.shared.notificationCenter.removeObserver(notification) }
        notifications.removeAll()
    }
}
