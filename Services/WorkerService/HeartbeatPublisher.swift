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
    mutating func publication(report: ReadinessReport, values: SnapshotValues, significant: Bool = false, controllerContactAgeNanoseconds: UInt64? = nil) -> ReadinessPublication? {
        let now = clock.nowNanoseconds()
        guard sequence < UInt64.max else { return nil }
        let due = lastEmission.map { now < $0 || now - $0 >= 10_000_000_000 } ?? true
        guard due || significant || report != previousReport || values != previousValues else { return nil }
        sequence += 1; lastEmission = now; previousReport = report; previousValues = values
        return .init(report: report, event: .init(source: source, generation: generation, sequence: sequence,
            observedAtNanoseconds: now, receivedAtNanoseconds: now, kind: .full, values: values), controllerContactAgeNanoseconds: controllerContactAgeNanoseconds)
    }
}
struct ReadinessContact: Codable, Sendable {
    let report: ReadinessReport?
    let source: SourceSnapshot
    var controllerAgeNanoseconds: UInt64? = nil
    var executionEnabled = false
}
/// Receipt time is set locally. Remote observation clocks are never used for freshness.
struct ReadinessReceiver: Sendable {
    private var reducer: SourceSnapshotReducer
    private var report: ReadinessReport?
    private var controllerContactAge: UInt64?
    init(source: SourceIdentity) { reducer = .init(source: source) }
    mutating func receive(_ publication: ReadinessPublication, at receipt: UInt64) {
        let input = publication.event
        guard input.source == reducer.source else { return }
        reducer.apply(.init(source: input.source, generation: input.generation, sequence: input.sequence,
            observedAtNanoseconds: input.observedAtNanoseconds, receivedAtNanoseconds: receipt,
            kind: input.kind, values: input.values, removedJobs: input.removedJobs, removedResources: input.removedResources))
        let snapshot = reducer.snapshot(clock: FixedMonotonicClock(nanoseconds: receipt))
        if !snapshot.snapshotRequired, snapshot.sequence == input.sequence, snapshot.generation == input.generation { report = publication.report; controllerContactAge = publication.controllerContactAgeNanoseconds }
    }
    func contact(clock: any MonotonicClock) -> ReadinessContact {
        let source = reducer.snapshot(clock: clock)
        let age = controllerContactAge.flatMap { base in source.ageNanoseconds.flatMap { elapsed in
            let (sum, overflow) = base.addingReportingOverflow(elapsed); return overflow ? nil : sum
        } }
        return .init(report: report, source: source, controllerAgeNanoseconds: age)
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
    var policy: ReadinessPolicy?
    var values = SnapshotValues()
    var activeWork: (() -> String?)?
    var controllerContactAge: () -> UInt64? = { nil }
    var onPublication: (ReadinessPublication) async throws -> Void = { _ in }
    init(collector: ReadinessCollector = .init(host: NativeHostReadinessObserver(), leases: UnavailableLeaseObserver()),
         clock: any MonotonicClock = WorkerMonotonicClock(), source: SourceIdentity? = nil,
         generation: UUID = UUID(), batteryAllowed: Bool = UserDefaults.standard.bool(forKey: "com.signalbox.worker.allow-battery"),
         saveBattery: @escaping (Bool) -> Void = { UserDefaults.standard.set($0, forKey: "com.signalbox.worker.allow-battery") }) {
        self.collector = collector; self.clock = clock; self.batteryAllowed = batteryAllowed; self.saveBattery = saveBattery
        publisher = .init(source: source ?? Self.installationSource(), generation: generation, clock: clock)
    }
    private static func installationSource() -> SourceIdentity {
        let key = "com.signalbox.worker.installation-id"
        let identity = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)) ?? UUID()
        UserDefaults.standard.set(identity.uuidString, forKey: key)
        return .init(machine: .init(installationID: identity), localSourceID: "worker-readiness")
    }
    func setPresence(awake: Bool? = nil, loggedIn: Bool? = nil) async {
        presence = (awake ?? presence.awake, loggedIn ?? presence.loggedIn); await sample(significant: true)
    }
    func sample(significant: Bool = false) async {
        if let activeWork {
            if let identity = activeWork() {
                values = .init(resources: ["active": .init(identity: .init(machine: publisher.source.machine, poolKind: "worker-observation", localResourceID: "active-work"), jobKey: identity)])
            } else { values = .init() }
        }
        let report = collector.collect(policy: policy, batteryAllowed: batteryAllowed, awake: presence.awake, loggedIn: presence.loggedIn)
        if let publication = publisher.publication(report: report, values: values, significant: significant, controllerContactAgeNanoseconds: controllerContactAge()) {
            latest = publication
            // Sending failure cannot erase local state or turn another observation into idle.
            try? await onPublication(publication)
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
