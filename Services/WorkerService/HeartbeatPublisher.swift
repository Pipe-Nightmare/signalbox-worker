import Foundation
import AppKit
import SignalboxCore

/// The two preference calls this Mac's identity needs. Tests and fixtures pass memory.
protocol IdentityDefaults: AnyObject {
    func string(forKey defaultName: String) -> String?
    func set(_ value: Any?, forKey defaultName: String)
}
extension UserDefaults: IdentityDefaults {}
enum IdentityKey {
    static let installation = "com.signalbox.worker.installation-id"
    static let instance = "com.signalbox.worker.instance-id"
}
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
    /// What the observers last saw. Admission is judged from it against this owner's state now.
    private var observed: ReadinessObservation?
    var artifactCapabilities: WorkerCapabilities? { observed?.host.capabilities }
    /// The observation that is out, if one is. There is never more than one.
    private var observing: Task<ReadinessObservation, Never>?
    private let probes = DispatchQueue(label: "com.signalbox.worker.readiness")
    private var loop: Task<Void, Never>?
    /// Publishes from the last observation while the next one is out (B-15). See `start`.
    private var beat: Task<Void, Never>?
    /// The wait between the readiness clock's looks: a second, so a report that is due leaves within
    /// one. Tests replace it.
    var publicationWait: () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }
    private var batteryAllowed: Bool
    private let saveBattery: (Bool) -> Void
    private var presence = (awake: true, loggedIn: true)
    private var notifications: [NSObjectProtocol] = []
    var policy: ReadinessRequirements?
    var values = SnapshotValues()
    var activeWork: (() -> String?)?
    var controllerContactAge: () -> UInt64? = { nil }
    /// Read the journal owner at publication time, including after a disconnect.
    var admission: () -> AttemptAdmission = { .accepting }
    var onPublication: (ReadinessPublication) async throws -> Void = { _ in }
    init(collector: ReadinessCollector = .init(host: NativeHostReadinessObserver(), leases: AuthoritativeLeaseObserver(enrollment: LeaseChild.enrollmentURL)),
         clock: any MonotonicClock = WorkerMonotonicClock(), source: SourceIdentity? = nil, defaults: any IdentityDefaults = UserDefaults.standard,
         generation: UUID = UUID(), batteryAllowed: Bool = UserDefaults.standard.bool(forKey: "com.signalbox.worker.allow-battery"),
         saveBattery: @escaping (Bool) -> Void = { UserDefaults.standard.set($0, forKey: "com.signalbox.worker.allow-battery") }) {
        self.collector = collector; self.clock = clock; self.batteryAllowed = batteryAllowed; self.saveBattery = saveBattery
        publisher = .init(source: source ?? Self.installationSource(defaults: defaults), generation: generation, clock: clock)
    }
    nonisolated static func installationSource(defaults: any IdentityDefaults = UserDefaults.standard) -> SourceIdentity {
        .init(machine: .init(installationID: storedIdentifier(IdentityKey.installation, defaults)), localSourceID: "worker-readiness")
    }
    /// Who this Mac says it is when it dials. The machine is read through `installationSource`
    /// and nowhere else, so a hello and a readiness report can never name different machines.
    nonisolated static func workerIdentity(defaults: any IdentityDefaults = UserDefaults.standard) -> WorkerIdentity {
        .init(machine: installationSource(defaults: defaults).machine, instanceID: storedIdentifier(IdentityKey.instance, defaults))
    }
    /// Created once and kept. An unreadable stored value is replaced, once.
    private nonisolated static func storedIdentifier(_ key: String, _ defaults: any IdentityDefaults) -> UUID {
        if let stored = defaults.string(forKey: key).flatMap(UUID.init(uuidString:)) { return stored }
        let created = UUID(); defaults.set(created.uuidString, forKey: key); return created
    }
    func setPresence(awake: Bool? = nil, loggedIn: Bool? = nil) async {
        presence = (awake ?? presence.awake, loggedIn ?? presence.loggedIn); await sample(significant: true)
    }
    /// The real observers start child processes: about a second on a quiet Mac, twenty on a busy
    /// one. They run on this owner's serial queue, never on the main actor, which every reply to
    /// the menu needs, and never on a cooperative thread. One observation is out at a time: a
    /// caller that arrives while it runs waits for that one, which finishes after the caller asked.
    private func observe() async -> ReadinessObservation {
        if let observing { return await observing.value }
        let collector = collector, probes = probes
        let task = Task { @MainActor [weak self] in
            let value = await withCheckedContinuation { continuation in
                probes.async { continuation.resume(returning: collector.observe()) }
            }
            self?.observing = nil; self?.observed = value
            return value
        }
        observing = task
        return await task.value
    }
    private func report(_ observation: ReadinessObservation) -> ReadinessReport {
        collector.report(observation, policy: policy, batteryAllowed: batteryAllowed, awake: presence.awake, loggedIn: presence.loggedIn, admission: admission())
    }
    func sample(significant: Bool = false, publish: Bool = true) async {
        let observation = await observe()
        // Everything below is read after the wait, so a preference, policy or presence set while
        // the observation was out is in this report.
        await emit(observation, significant: significant, publish: publish)
    }
    /// A report on `observation`, judged against this owner's state now. It never waits for one.
    private func emit(_ observation: ReadinessObservation, significant: Bool, publish: Bool) async {
        if let activeWork {
            if let identity = activeWork() {
                values = .init(resources: ["active": .init(identity: .init(machine: publisher.source.machine, poolKind: "worker-observation", localResourceID: "active-work"), jobKey: identity)])
            } else { values = .init() }
        }
        if let publication = publisher.publication(report: report(observation), values: values, significant: significant, controllerContactAgeNanoseconds: controllerContactAge(), leaseObservation: observation.lease) {
            latest = publication
            // Sending failure cannot erase local state or turn another observation into idle.
            if publish { try? await onPublication(publication) }
        }
    }
    /// What the Studio asks for is answered from the last observation, at once, while the next one
    /// is still out (B-14): an observation can take a minute, and the frame handlers run one at a
    /// time. Only a service that has never observed waits for its first.
    private func answer(publish: Bool) async {
        if let observed { await emit(observed, significant: true, publish: publish) }
        else { await sample(significant: true, publish: publish) }
    }
    func perform(_ action: String, payload: Data) async -> Data {
        if action == "battery", payload.count <= 8, let value = try? JSONDecoder().decode(Bool.self, from: payload) {
            batteryAllowed = value; saveBattery(value); await sample(significant: true)
        } else if action == "snapshot" {
            // The menu asks every five seconds and is answered with what was last published, which
            // the loop keeps current. Only the first answer has to wait for an observation.
            if latest == nil { await sample() }
        }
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
            await answer(publish: true)
        case .requestSnapshot(let source):
            guard source == publisher.source else { throw PairingFailure.invalidCandidate }
            await answer(publish: false)
            guard let latest else { throw ReadinessFailure.unavailable }
            try await onSnapshotResponse(.init(event: latest.event, report: latest.report, inReplyTo: frame.requestID))
        // The Studio's contact. This Worker's own heartbeat leaves from the link (`ControllerConnection.heartbeat`).
        case .heartbeat: break
        default: throw PairingFailure.wrongOperation
        }
    }
    var onSnapshotResponse: (ReadinessSnapshot) async throws -> Void = { _ in }
    /// The readiness clock's look (B-15). The Studio judges a report's age from when it arrived and
    /// calls it stale at 30 seconds, but `sample` publishes only when an observation comes back, and
    /// one observation can take far longer: on the enrolled MacBook on 2026-12-15 `simctl list
    /// runtimes` alone took 18 seconds. So while an observation is out, the last one is judged
    /// against this owner's state now and published whenever the publisher's ten-second heartbeat is
    /// due, as a context or snapshot request already is (B-14). Its lease observation keeps its own
    /// age, and a new observation replaces it as soon as it lands.
    func publishWhileObserving() async {
        guard observing != nil, let observed else { return }
        await emit(observed, significant: false, publish: true)
    }
    /// Why new simulator work may not be admitted now. Occupancy is left out: a busy
    /// simulator is for the lease backend to queue behind, never a reason to refuse a ticket.
    /// Judged now from the last observation, so a context, preference or presence that has just
    /// changed counts at once and does not wait for the next observation to come back.
    func admissionBlockers() -> [String] {
        guard let observed else { return ["Observation unknown"] }
        return report(observed).blockers.filter { $0 != .capacityOccupied }.map(\.label)
    }
    /// The context is gone when this returns. Pairing calls it while it is answering the menu, so
    /// it does not wait for an observation: the report that follows is published by the returned
    /// task (B-04).
    @discardableResult func clearControllerContext() -> Task<Void, Never> {
        policy = nil
        return Task { [weak self] in await self?.sample(significant: true) }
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
        // A clock of its own, so no observation, probe or lease exchange holds a report up (B-15).
        beat = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.publicationWait else { return }
                do { try await wait() } catch { return }
                await self?.publishWhileObserving()
            }
        }
    }
    func shutdown() {
        loop?.cancel(); loop = nil
        beat?.cancel(); beat = nil
        for notification in notifications { NSWorkspace.shared.notificationCenter.removeObserver(notification) }
        notifications.removeAll()
    }
}
