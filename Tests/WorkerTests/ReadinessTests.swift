import Foundation
import AppKit
import CryptoKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

private final class ReadinessClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var time: UInt64 = 0
    func set(_ time: UInt64) { lock.lock(); self.time = time; lock.unlock() }
    func nowNanoseconds() -> UInt64 { lock.lock(); defer { lock.unlock() }; return time }
}
private final class ReadinessTransport: ServiceTransport {
    var publication: ReadinessPublication
    var fails = false
    var actions: [String] = []
    var reconciled: ReadinessPublication?
    init(_ publication: ReadinessPublication) { self.publication = publication }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication {
        actions.append(action)
        if fails { throw ReadinessFailure.unavailable }; return action == "reconcile" ? reconciled ?? publication : publication
    }
    func snapshot() async throws -> ServiceSessionSnapshot { .init(sessionID: UUID(), processID: 42, activeWorkID: nil, stopping: false) }
    func stopIfIdle() async throws -> Bool { false }
    func close() {}
}
/// Counts how many real probes ran, and how many of them ran on the main thread.
private final class ProbeThreads: @unchecked Sendable {
    private let lock = NSLock()
    private var values = (total: 0, onMain: 0)
    func note() { lock.lock(); values.total += 1; if Thread.isMainThread { values.onMain += 1 }; lock.unlock() }
    var total: Int { lock.lock(); defer { lock.unlock() }; return values.total }
    var onMain: Int { lock.lock(); defer { lock.unlock() }; return values.onMain }
}
/// Runs blocking work on a plain dispatch thread: off the main actor, which the timed XPC check
/// in PairingTests needs inside two seconds, and off the cooperative pool every other test shares.
private func offMainActor<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async throws -> Value {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(with: Result { try work() }) }
    }
}
/// A host observer that stays inside its probe until the test lets it go, as a slow child process
/// does. It gives up by itself after `limit`, so a build that runs it on the main thread fails
/// the test instead of hanging the run.
private final class HeldProbe: HostReadinessObserving, @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private let limit: TimeInterval
    private var holding: Bool
    private var waitingInside = false
    private var counts = (entered: 0, onMain: 0)
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    init(holding: Bool = true, limit: TimeInterval = 10) { self.holding = holding; self.limit = limit }
    func observe() -> HostReadiness {
        lock.lock()
        counts.entered += 1; if Thread.isMainThread { counts.onMain += 1 }
        let entered = counts.entered, wait = holding
        waitingInside = wait
        let ready = waiters.filter { $0.count <= entered }; waiters.removeAll { $0.count <= entered }
        lock.unlock()
        for waiter in ready { waiter.continuation.resume() }
        if wait {
            _ = gate.wait(timeout: .now() + limit)
            lock.lock(); waitingInside = false; holding = false; lock.unlock()
        }
        return ReadinessFixture.host(power: false)
    }
    /// The next probe waits again.
    func hold() { lock.lock(); holding = true; lock.unlock() }
    func release() {
        lock.lock(); let waiting = waitingInside; holding = false; lock.unlock()
        if waiting { gate.signal() }
    }
    /// Returns once this many probes have started.
    func reached(_ count: Int) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if counts.entered >= count { lock.unlock(); continuation.resume() }
            else { waiters.append((count, continuation)); lock.unlock() }
        }
    }
    /// A probe has started and has not been let go.
    var inside: Bool { lock.lock(); defer { lock.unlock() }; return waitingInside }
    var entered: Int { lock.lock(); defer { lock.unlock() }; return counts.entered }
    var onMain: Int { lock.lock(); defer { lock.unlock() }; return counts.onMain }
}
/// Replies from the service, kept in the order they arrived.
private final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(name: String, data: Data, probeRunning: Bool)] = []
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    func add(_ name: String, _ data: Data, probeRunning: Bool) {
        lock.lock(); values.append((name, data, probeRunning))
        let count = values.count
        let ready = waiters.filter { $0.count <= count }; waiters.removeAll { $0.count <= count }
        lock.unlock()
        for waiter in ready { waiter.continuation.resume() }
    }
    func reached(_ count: Int) async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if values.count >= count { lock.unlock(); continuation.resume() }
            else { waiters.append((count, continuation)); lock.unlock() }
        }
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return values.count }
    func publication(_ name: String) throws -> ReadinessPublication {
        lock.lock(); let data = values.last { $0.name == name }?.data; lock.unlock()
        return try JSONDecoder().decode(ReadinessPublication.self, from: try #require(data))
    }
    func probeWasRunning(_ name: String) -> Bool? { lock.lock(); defer { lock.unlock() }; return values.last { $0.name == name }?.probeRunning }
}
/// Stands in for the link's ten-second wait between heartbeats: each `tick` is ten seconds passing.
private final class LinkBeat: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: CheckedContinuation<Void, Error>?
    private var due = 0
    private var cancelled = false
    func wait() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled { lock.unlock(); continuation.resume(throwing: CancellationError()) }
                else if due > 0 { due -= 1; lock.unlock(); continuation.resume() }
                else { waiting = continuation; lock.unlock() }
            }
        } onCancel: {
            lock.lock(); cancelled = true; let pending = waiting; waiting = nil; lock.unlock()
            pending?.resume(throwing: CancellationError())
        }
    }
    func tick() {
        lock.lock(); let pending = waiting; waiting = nil; if pending == nil { due += 1 }; lock.unlock()
        pending?.resume()
    }
}
/// Waits up to five seconds for `ready`, then fails the test rather than hanging it.
@MainActor private func eventually(_ ready: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if ready() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return ready()
}
@MainActor private struct ReadinessRegistration: ServiceRegistering {
    var status: ServiceRegistration { .enabled }
    func register() throws {}
    func unregister() async throws {}
}
struct ReadinessTests {
    private func collector(_ host: HostReadiness = ReadinessFixture.host(), lease: LeaseReadiness? = .init(available: true, occupied: 0, source: "fixture")) -> ReadinessCollector {
        .init(host: FixtureHostReadinessObserver(value: host), leases: FixtureLeaseReadinessObserver(value: lease))
    }
    private func publication(sequence: UInt64 = 1, generation: UUID, kind: SnapshotEventKind = .full, report: ReadinessReport? = nil, values: SnapshotValues = ReadinessFixture.values()) -> ReadinessPublication {
        .init(report: report ?? ReadinessFixture.report("capabilities"), event: .init(source: ReadinessFixture.source, generation: generation, sequence: sequence,
            observedAtNanoseconds: 999_000_000_000, receivedAtNanoseconds: 0, kind: kind, values: values))
    }
    @Test func exactEnvironmentMismatchAndMissingToolsBlock() {
        let base = ReadinessFixture.policy
        #expect(collector().collect(policy: base, batteryAllowed: false).eligible)
        for mismatch in ["architecture", "sdk", "xcodeVersion", "xcodeBuild", "runtimeIdentifier", "runtimeBuild", "modelIdentifier", "verifierVersion", "protocolMajor", "workKind"] {
            let e = base.environment
            let environment = ArtifactEnvironment(sdk: mismatch == "sdk" ? "wrong" : e.sdk,
                architecture: mismatch == "architecture" ? "wrong" : e.architecture,
                xcodeVersion: mismatch == "xcodeVersion" ? "wrong" : e.xcodeVersion,
                xcodeBuild: mismatch == "xcodeBuild" ? "wrong" : e.xcodeBuild,
                runtimeIdentifier: mismatch == "runtimeIdentifier" ? "wrong" : e.runtimeIdentifier,
                runtimeBuild: mismatch == "runtimeBuild" ? "wrong" : e.runtimeBuild,
                modelIdentifier: mismatch == "modelIdentifier" ? "wrong" : e.modelIdentifier,
                verifierVersion: mismatch == "verifierVersion" ? "wrong" : e.verifierVersion,
                protocolMajor: mismatch == "protocolMajor" ? 2 : e.protocolMajor)
            let policy = ReadinessRequirements(identifier: base.identifier, environment: environment,
                workKind: mismatch == "workKind" ? .attachedPhysicalDevice : base.workKind, minimumStorageBytes: base.minimumStorageBytes)
            #expect(!collector().collect(policy: policy, batteryAllowed: false).eligible)
        }
        #expect(ReadinessFixture.report("missing-runtime").blockers.contains(.environmentMismatch))
        var host = ReadinessFixture.host(); host.capabilities = nil; host.issues = ["Required tools missing"]
        let report = collector(host).collect(policy: base, batteryAllowed: false)
        #expect(report.blockers.contains(.toolsUnavailable) && report.blockers.contains(.capabilitiesUnavailable))
        #expect(collector().collect(policy: nil, batteryAllowed: false).blockers == [.requirementsUnknown])
    }
    @Test func unreadableLeasesPressureStorageAndPowerLossBlockWithoutErasingWork() {
        #expect(collector(lease: nil).collect(policy: ReadinessFixture.policy, batteryAllowed: false).blockers.contains(.leaseUnavailable))
        #expect(collector(lease: .init(available: false, occupied: 0, source: "partial")).collect(policy: ReadinessFixture.policy, batteryAllowed: false).blockers.contains(.leaseUnavailable))
        #expect(collector(lease: .init(available: true, occupied: 1, source: "authoritative")).collect(policy: ReadinessFixture.policy, batteryAllowed: false).blockers.contains(.capacityOccupied))
        #expect(collector(ReadinessFixture.host(storage: 1)).collect(policy: ReadinessFixture.policy, batteryAllowed: false).blockers.contains(.storageLow))
        for pressure in [false, nil] as [Bool?] {
            var host = ReadinessFixture.host(); host.pressureNormal = pressure
            #expect(collector(host).collect(policy: ReadinessFixture.policy, batteryAllowed: false).blockers.contains(pressure == nil ? .pressureUnknown : .pressure))
        }
        #expect(ReadinessFixture.report("power-loss").blockers == [.externalPowerRequired])
        #expect(collector(ReadinessFixture.host(power: false)).collect(policy: ReadinessFixture.policy, batteryAllowed: true).eligible)
        var unknown = ReadinessFixture.host(); unknown.externalPower = nil
        #expect(collector(unknown).collect(policy: ReadinessFixture.policy, batteryAllowed: true).blockers.contains(.powerUnknown))
        #expect(collector().collect(policy: ReadinessFixture.policy, batteryAllowed: false, awake: false).blockers.contains(.sleeping))
        #expect(collector().collect(policy: ReadinessFixture.policy, batteryAllowed: false, loggedIn: false).blockers.contains(.executionUserUnavailable))
        let live = ReadinessCollector(host: FixtureHostReadinessObserver(value: .init()), leases: UnavailableLeaseObserver()).collect(policy: nil, batteryAllowed: false)
        #expect(!live.eligible && live.lease == .unknown)
    }
    @Test func heartbeatUsesTenSecondsAndSignificantEventsRetainSequence() throws {
        let clock = ReadinessClock(); let generation = UUID()
        var publisher = HeartbeatPublisher(source: ReadinessFixture.source, generation: generation, clock: clock)
        let report = ReadinessFixture.report("capabilities")
        #expect(publisher.publication(report: report, values: .init())?.event.sequence == 1)
        clock.set(9_999_999_999); #expect(publisher.publication(report: report, values: .init()) == nil)
        clock.set(10_000_000_000)
        let emitted = publisher.publication(report: report, values: ReadinessFixture.values())
        let heartbeat = try #require(emitted)
        #expect(heartbeat.event.sequence == 2 && heartbeat.event.generation == generation)
        #expect(heartbeat.event.observedAtNanoseconds == 10_000_000_000)
        #expect(publisher.publication(report: report, values: ReadinessFixture.values(), significant: true)?.event.sequence == 3)
        #expect(publisher.publication(report: ReadinessFixture.report("power-loss"), values: ReadinessFixture.values())?.event.sequence == 4)
        clock.set(1); #expect(publisher.publication(report: report, values: ReadinessFixture.values())?.event.sequence == 5)
        #expect(publisher.publication(report: report, values: .init())?.event.sequence == 6)
    }
    @Test func staleAndUnavailableUseReceiptClockAndRetainLastKnownWork() {
        let generation = UUID(); var receiver = NativeReadinessReceiver(source: ReadinessFixture.source)
        receiver.receive(publication(generation: generation), at: 10_000_000_000)
        for (now, status) in [(39_999_999_999, SourceStatus.current), (40_000_000_000, .stale), (70_000_000_000, .unavailable)] {
            let contact = receiver.contact(clock: FixedMonotonicClock(nanoseconds: UInt64(now)))
            #expect(contact.source.status == status)
            #expect(contact.source.values == ReadinessFixture.values())
            #expect(contact.source.observedAtNanoseconds == 999_000_000_000)
            #expect(!contact.executionEnabled)
        }
        receiver.receive(publication(sequence: 2, generation: generation, kind: .unreadable, values: .init()), at: 71_000_000_000)
        let contact = receiver.contact(clock: FixedMonotonicClock(nanoseconds: 71_000_000_000))
        #expect(contact.source.status == .unavailable && contact.source.snapshotRequired)
        #expect(contact.source.values == ReadinessFixture.values() && contact.report != nil)
    }
    @Test func localObservationAndControllerContactHaveIndependentFreshness() {
        let generation = UUID(); var receiver = NativeReadinessReceiver(source: ReadinessFixture.source)
        var first = publication(generation: generation); first.controllerContactAgeNanoseconds = 31_000_000_000
        receiver.receive(first, at: 100)
        let contact = receiver.contact(clock: FixedMonotonicClock(nanoseconds: 100))
        #expect(contact.source.status == .current && contact.controllerAgeNanoseconds == 31_000_000_000)
        let freshLocal = publication(sequence: 2, generation: generation)
        receiver.receive(freshLocal, at: 200)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 200)).controllerAgeNanoseconds == nil)
        #expect(ReadinessFixture.contact("stale").controllerAgeNanoseconds == 35_000_000_000)
        #expect(ReadinessFixture.contact("unavailable").controllerAgeNanoseconds == 65_000_000_000)
        #expect(ReadinessFixture.contact("capabilities").controllerAgeNanoseconds == 2_000_000_000)
    }
    /// The real probes are child processes: about a second on a quiet host, twenty on a busy one.
    /// They run off the main actor and only the render hops onto it, so a slow observation cannot
    /// hold up a test that needs the main thread against a deadline (B-03).
    @Test func actualLocalReadOnlyObservationExportsExplicitUnknownLeaseAndContact() async throws {
        let threads = ProbeThreads()
        let options = try WorkerOptions.parse(["--readiness-observation", "local", "--capture", "/dev/null", "--state", "/dev/null"])
        #expect(options.readinessLocal)
        let observer = NativeHostReadinessObserver(runtimeProbe: { threads.note(); return try ReadOnlyProbe.run(.runtimes) })
        let leases = AuthoritativeLeaseObserver(probe: { threads.note(); return try ReadOnlyProbe.run($0) })
        let (host, contact) = try await offMainActor { (observer.observe(), options.localContact(host: observer, leases: leases)) }
        #expect(threads.onMain == 0)
        #expect(threads.total > 0 || host.capabilities == nil)
        let report = collector(host, lease: nil).collect(policy: nil, batteryAllowed: false)
        #expect(!report.eligible && report.blockers.contains(.leaseUnavailable))
        #expect(report.blockers.contains(.requirementsUnknown))
        #expect(host.capabilities != nil || !host.issues.isEmpty)
        #expect(contact.report?.blockers.contains(.requirementsUnknown) == true)
        try await MainActor.run { try options.export(local: contact) }
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--readiness-observation", "remote"]) }
    }
    @Test func sequenceGapsReorderingRestartAndPartialRequestReconciliation() {
        let generation = UUID(); var receiver = NativeReadinessReceiver(source: ReadinessFixture.source)
        receiver.receive(publication(generation: generation), at: 1)
        receiver.receive(publication(sequence: 3, generation: generation, kind: .delta, values: .init()), at: 2)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 2)).source.snapshotRequired)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 2)).source.values == ReadinessFixture.values())
        receiver.receive(publication(sequence: 4, generation: generation), at: 3)
        #expect(!receiver.contact(clock: FixedMonotonicClock(nanoseconds: 3)).source.snapshotRequired)
        receiver.receive(publication(sequence: 3, generation: generation), at: 4)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 4)).source.issue == .outOfOrder)
        let restarted = UUID()
        receiver.receive(publication(generation: restarted, kind: .delta, values: .init()), at: 5)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 5)).source.issue == .generationChanged)
        receiver.receive(publication(sequence: 2, generation: restarted), at: 6)
        #expect(!receiver.contact(clock: FixedMonotonicClock(nanoseconds: 6)).source.snapshotRequired)
        receiver.receive(publication(sequence: 3, generation: restarted, kind: .partial, values: .init()), at: 7)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 7)).source.status == .partial)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 7)).source.values == ReadinessFixture.values())
        let other = SourceIdentity(machine: ReadinessFixture.source.machine, localSourceID: "independent-source")
        receiver.receive(.init(report: ReadinessFixture.report("power-loss"), event: .init(source: other, generation: restarted, sequence: 99, receivedAtNanoseconds: 8, kind: .full)), at: 8)
        #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 8)).report?.eligible == true)
    }
    @Test @MainActor func batteryPreferenceIsRetainedFailuresIsolatedAndRPCUsesServiceOwner() async throws {
        let clock = ReadinessClock(); var saved: Bool?
        let service = ReadinessService(collector: collector(ReadinessFixture.host(power: false)), clock: clock, source: ReadinessFixture.source,
            batteryAllowed: false, saveBattery: { saved = $0 })
        service.policy = ReadinessFixture.policy; service.values = ReadinessFixture.values()
        service.controllerContactAge = { 35_000_000_000 }
        service.onPublication = { _ in throw ReadinessFailure.unavailable }
        let first = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("snapshot", payload: Data()))
        #expect(!first.report.eligible && first.event.sequence == 1 && first.controllerContactAgeNanoseconds == 35_000_000_000)
        let supervisor = ServiceSupervisor(readinessAction: { action, payload in await service.perform(action, payload: payload) }) {}
        let reply: Data = await withCheckedContinuation { continuation in
            supervisor.readiness(action: "battery", payload: Data("true".utf8)) { continuation.resume(returning: $0) }
        }
        let second = try JSONDecoder().decode(ReadinessPublication.self, from: reply)
        #expect(saved == true && second.report.eligible && second.report.batteryAllowed && second.event.sequence == 2)
        let restored = ReadinessService(collector: collector(ReadinessFixture.host(power: false)), clock: clock, source: ReadinessFixture.source, batteryAllowed: saved!, saveBattery: { _ in })
        restored.policy = ReadinessFixture.policy
        #expect(try JSONDecoder().decode(ReadinessPublication.self, from: await restored.perform("snapshot", payload: Data())).report.batteryAllowed)
        let reconciled = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("reconcile", payload: Data()))
        #expect(reconciled.event.kind == .full && reconciled.event.sequence == 3)
        #expect(await service.perform("execute", payload: Data()).isEmpty)
        #expect(await service.perform("battery", payload: Data("garbage".utf8)).isEmpty)
        await service.setPresence(awake: false, loggedIn: true)
        let sleeping = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("snapshot", payload: Data()))
        #expect(sleeping.report.blockers.contains(.sleeping) && sleeping.event.values == ReadinessFixture.values())
        service.activeWork = { "actual-owned-work" }
        await service.setPresence(awake: true, loggedIn: false)
        let inactive = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("snapshot", payload: Data()))
        #expect(inactive.report.blockers.contains(.executionUserUnavailable) && inactive.event.values.resources["active"]?.jobKey == "actual-owned-work")
        await service.setPresence(awake: false)
        await service.setPresence(awake: true)
        let stillInactive = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("snapshot", payload: Data()))
        #expect(stillInactive.report.blockers.contains(.executionUserUnavailable))
        service.activeWork = { nil }; await service.sample(significant: true)
        let idle = try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("snapshot", payload: Data()))
        #expect(idle.event.values.resources.isEmpty)
        service.start(); service.start(); service.shutdown(); restored.shutdown()
    }
    @MainActor private func service(_ probe: HeldProbe, saveBattery: @escaping (Bool) -> Void = { _ in }) -> ReadinessService {
        .init(collector: .init(host: probe, leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "fixture"))),
              clock: FixedMonotonicClock(nanoseconds: 1), source: ReadinessFixture.source, batteryAllowed: false, saveBattery: saveBattery)
    }
    /// B-04. The service's replies to the menu need the main actor, and the real probes are child
    /// processes that take seconds, sometimes twenty. A probe that is still running must not hold
    /// the reply to "Request pairing", which also tells readiness that the old controller is gone.
    @Test @MainActor func aPairingReplyArrivesWhileAReadinessProbeIsStillRunning() async throws {
        let probe = HeldProbe(holding: false)
        let readiness = service(probe)
        let owner = PairingService(store: try PairingStore(persistence: MemoryPairingPersistence()), dialer: ControllerFixtureDialer(), worker: PairingFixture.worker, identity: PairingFixture.identity())
        defer { owner.shutdown(); readiness.shutdown() }
        // The helper's own wiring (`WorkerServiceMain`).
        owner.onDisconnect = { _ = readiness.clearControllerContext() }
        let supervisor = ServiceSupervisor(pairingAction: { action, payload in await owner.perform(action, payload: payload) },
                                           readinessAction: { action, payload in await readiness.perform(action, payload: payload) }) {}
        readiness.policy = ReadinessFixture.policy
        await readiness.sample()
        #expect(readiness.admissionBlockers() == ["Connect external power"])
        probe.hold()
        let sampling = Task { await readiness.sample() }
        await probe.reached(2)
        let address = try JSONEncoder().encode(ControllerAddress(host: "fixture.invalid", port: 4433))
        let (reply, probeRunning, policy, blockers): (Data, Bool, ReadinessRequirements?, [String]) = await withCheckedContinuation { continuation in
            supervisor.pairing(action: "begin", payload: address) { reply in
                continuation.resume(returning: (reply, probe.inside, readiness.policy, readiness.admissionBlockers()))
            }
        }
        #expect(probeRunning)
        #expect(try JSONDecoder().decode(PairingSnapshot.self, from: reply).status == "Compare both Macs")
        // The old controller's requirements are gone at once, for admission too, not when the probe returns.
        #expect(policy == nil && blockers.contains("Required environment not configured"))
        probe.release(); await sampling.value
        await readiness.sample()
        #expect(probe.onMain == 0)
        let after = try JSONDecoder().decode(ReadinessPublication.self, from: await readiness.perform("snapshot", payload: Data()))
        #expect(after.report.blockers.contains(.requirementsUnknown) && after.report.requirements == nil)
    }
    /// B-14. The Studio lets a link go after 30 seconds without a frame, and core promises a Worker
    /// heartbeat every 10. One readiness observation can take a minute (probes of up to 25 seconds
    /// each, then the lease exchange), and frame handlers run one at a time. Here one observation is
    /// out for 40 seconds of the link's clock: a heartbeat still leaves every 10, and the Studio's
    /// context and snapshot request are answered from the last observation while it is out.
    @Test @MainActor func theLinkHeartbeatsEveryTenSecondsWhileOneObservationTakesForty() async throws {
        let probe = HeldProbe(holding: false, limit: 60)
        let readiness = service(probe)
        readiness.values = ReadinessFixture.values()
        await readiness.sample()
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let proposal = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 7, count: 64))
        let dialer = ControllerFixtureDialer(); dialer.keepsOpen = true
        let requestID = UUID()
        dialer.controlBytes = try ControlFrameCodec.encode(ControlFrame(version: .init(major: 1, minor: 1), requestID: UUID(),
            operation: .readinessContext(.init(source: ReadinessFixture.source, requirements: ReadinessFixture.policy))))
            + ControlFrameCodec.encode(ControlFrame(requestID: requestID, operation: .requestSnapshot(ReadinessFixture.source)))
        let owner = PairingService(store: store, dialer: dialer, worker: PairingFixture.worker, identity: PairingFixture.identity(),
                                   address: ControllerAddress(host: "fixture.invalid", port: 4433))
        let beat = LinkBeat()
        owner.heartbeatWait = { try await beat.wait() }
        owner.onControl = { frame, _ in try await readiness.handleControl(frame) }
        readiness.onPublication = { try await owner.publish($0) }
        readiness.onSnapshotResponse = { try await owner.publishSnapshot($0) }
        defer { owner.shutdown(); readiness.shutdown(); probe.release() }
        // The observation that takes 40 seconds is out before the link comes up.
        probe.hold()
        let observing = Task { await readiness.sample() }
        await probe.reached(2)
        _ = await owner.perform("approve", payload: try JSONEncoder().encode(proposal.token))
        func sent() -> [ControlFrame] { dialer.opened >= 2 ? dialer.first().frames() : [] }
        func reply() -> ReadinessSnapshot? {
            sent().lazy.compactMap { frame -> ReadinessSnapshot? in
                guard case .readinessSnapshot(let snapshot) = frame.operation, snapshot.inReplyTo == requestID else { return nil }
                return snapshot
            }.first
        }
        func heartbeats() -> [UInt64] {
            sent().compactMap { frame -> UInt64? in
                guard case .heartbeat(let sequence) = frame.operation else { return nil }
                return sequence
            }
        }
        // Answered from the last observation, carrying the context that arrived just before it.
        #expect(await eventually { reply() != nil })
        #expect(probe.inside && probe.entered == 2)
        let answered = reply()
        #expect(answered?.event.kind == .full && answered?.report.requirements == ReadinessFixture.policy)
        #expect(answered?.event.values == ReadinessFixture.values())
        for second in stride(from: 10, through: 40, by: 10) {
            beat.tick()
            #expect(await eventually { heartbeats().count == second / 10 }, "no heartbeat by \(second) s")
            #expect(probe.inside, "the observation ended before \(second) s")
        }
        #expect(heartbeats() == [1, 2, 3, 4])
        probe.release(); await observing.value
        #expect(probe.entered == 2 && probe.onMain == 0)
    }
    /// B-15. The Studio judges a report's age from when it arrived and calls it stale at 30 seconds,
    /// and on the enrolled MacBook one observation took 26 (`simctl list runtimes` alone took 18). Here
    /// one observation is out for 40 seconds of the publisher's clock: the last observation is still
    /// published every 10, with the next sequence each time, and nothing waits for the one that is out.
    @Test @MainActor func reportsLeaveEveryTenSecondsWhileOneObservationTakesForty() async throws {
        let probe = HeldProbe(holding: false, limit: 60)
        let clock = ReadinessClock()
        let readiness = ReadinessService(collector: .init(host: probe, leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "fixture"))),
                                         clock: clock, source: ReadinessFixture.source, batteryAllowed: false, saveBattery: { _ in })
        var published: [ReadinessPublication] = []
        readiness.onPublication = { published.append($0) }
        let beat = LinkBeat()
        readiness.publicationWait = { try await beat.wait() }
        defer { readiness.shutdown(); probe.release() }
        await readiness.sample()
        #expect(published.map(\.event.sequence) == [1])
        probe.hold()
        readiness.start()
        await probe.reached(2)
        for second in stride(from: 10, through: 40, by: 10) {
            clock.set(UInt64(second) * 1_000_000_000)
            beat.tick()
            #expect(await eventually { published.count == 1 + second / 10 }, "no report by \(second) s")
            #expect(probe.inside && probe.entered == 2, "the observation ended before \(second) s")
        }
        #expect(published.map(\.event.sequence) == [1, 2, 3, 4, 5])
        #expect(published.allSatisfy { $0.report == published[0].report && $0.leaseObservation == published[0].leaseObservation })
        #expect(published.map(\.event.observedAtNanoseconds) == [0, 10, 20, 30, 40].map { UInt64($0) * 1_000_000_000 })
        // Not due yet: a look one second after the last report sends nothing.
        clock.set(41_000_000_000); beat.tick()
        try await Task.sleep(for: .milliseconds(50))
        #expect(published.count == 5)
    }
    /// One observation is out at a time. A request that arrives while it runs waits for that one
    /// instead of starting its own, and is answered from the service's state as it is when the
    /// observation lands. Once something has been published, the menu's poll is answered with it
    /// at once.
    @Test @MainActor func requestsThatOverlapAnObservationShareItAndThePollDoesNotWait() async throws {
        let probe = HeldProbe(); var saved: Bool?
        let readiness = service(probe, saveBattery: { saved = $0 })
        defer { readiness.shutdown() }
        readiness.policy = ReadinessFixture.policy
        let supervisor = ServiceSupervisor(pairingAction: { _, _ in Data() }, readinessAction: { action, payload in await readiness.perform(action, payload: payload) }) {}
        let answers = Answers()
        func ask(_ action: String, _ payload: Data = Data()) {
            supervisor.readiness(action: action, payload: payload) { answers.add(action, $0, probeRunning: probe.inside) }
        }
        let first = Task { await readiness.sample() }
        await probe.reached(1)
        ask("snapshot"); ask("battery", Data("true".utf8)); ask("reconcile")
        // Replies are served in order, so by the time this one is back the three above have been taken up.
        await withCheckedContinuation { continuation in supervisor.pairing(action: "snapshot", payload: Data()) { _ in continuation.resume() } }
        #expect(probe.inside && probe.entered == 1 && answers.count == 0)
        #expect(saved == true && readiness.admissionBlockers() == ["Observation unknown"])
        probe.release(); await first.value; await answers.reached(3)
        #expect(probe.entered == 1 && probe.onMain == 0)
        let battery = try answers.publication("battery")
        #expect(battery.report.batteryAllowed && battery.report.eligible)
        #expect(try answers.publication("snapshot").event.source == ReadinessFixture.source)
        #expect(try answers.publication("reconcile").event.kind == .full)
        // With something published, the poll is answered while the next probe is still running.
        probe.hold()
        let second = Task { await readiness.sample() }
        await probe.reached(2)
        ask("snapshot"); await answers.reached(4)
        #expect(answers.probeWasRunning("snapshot") == true && probe.entered == 2)
        #expect(try answers.publication("snapshot").report.batteryAllowed)
        probe.release(); await second.value
        // Nothing is left out: the next request starts a new observation.
        await readiness.sample()
        #expect(probe.entered == 3 && probe.onMain == 0)
    }
    /// B-07. Since B-04 one observation is out at a time, so a probe that never returned would
    /// stop every later one. The developer-directory probe now runs under the same time limit as
    /// the others: a child that outlives it is killed, the observation reports the tools as
    /// unavailable, and the next observation starts.
    @Test @MainActor func anObservationWhoseProbeNeverReturnsIsGivenUpOnAndTheNextStarts() async throws {
        let started = Date()
        #expect(throws: ReadinessFailure.unavailable) { try ReadOnlyProbe.run("/bin/sleep", ["600"], deadline: 0.5) }
        #expect(Date().timeIntervalSince(started) < 20)
        #expect(try ReadOnlyProbe.run("/bin/echo", ["/fixture/Developer"]) == Data("/fixture/Developer\n".utf8))
        #expect(throws: ReadinessFailure.unavailable) { try ReadOnlyProbe.run("/usr/bin/false", []) }
        #expect(ReadOnlyProbe.deadline == 25)
        let probes = ProbeThreads()
        let observer = NativeHostReadinessObserver(developerProbe: { probes.note(); return try ReadOnlyProbe.run("/bin/sleep", ["600"], deadline: 0.5) })
        let readiness = ReadinessService(collector: .init(host: observer, leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "fixture"))),
                                         clock: FixedMonotonicClock(nanoseconds: 1), source: ReadinessFixture.source, batteryAllowed: false, saveBattery: { _ in })
        defer { readiness.shutdown() }
        await readiness.sample()
        #expect(probes.total == 1)
        let first = try JSONDecoder().decode(ReadinessPublication.self, from: await readiness.perform("snapshot", payload: Data()))
        #expect(first.report.capabilities == nil && !first.report.eligible)
        await readiness.sample()
        #expect(probes.total == 2 && probes.onMain == 0)
    }
    @Test @MainActor func nativeClientPollingAndTransportFailureDoNotInventContactOrReady() async throws {
        let generation = UUID()
        let transport = ReadinessTransport(publication(generation: generation))
        let connection = ServiceConnection(registrar: ReadinessRegistration(), transport: transport)
        await connection.refresh()
        let receipt = connection.readiness?.source.receivedAtNanoseconds
        await connection.refreshReadiness()
        #expect(connection.readiness?.source.receivedAtNanoseconds == receipt)
        transport.publication = publication(sequence: 3, generation: generation, kind: .delta, values: .init())
        transport.reconciled = publication(sequence: 4, generation: generation)
        await connection.refreshReadiness()
        #expect(transport.actions.contains("reconcile"))
        #expect(connection.readiness?.source.sequence == 4 && connection.readiness?.source.snapshotRequired == false)
        transport.fails = true; await connection.refreshReadiness()
        #expect(connection.readiness?.source.values == ReadinessFixture.values())
        #expect(connection.readiness?.executionEnabled == false)
        connection.disconnect()
    }
    @Test func filesystemObservationPreservesMissingRootsPartialInventoriesAndSourceBytes() throws {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch/signalbox-readiness-tests-" + UUID().uuidString)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let developer = root.appendingPathComponent("Xcode.app/Contents/Developer")
        let tool = developer.appendingPathComponent("usr/bin/xctest")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture executable".utf8).write(to: tool); try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        func plist(_ value: [String: Any], _ url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: value, format: .xml, options: 0).write(to: url)
        }
        try plist(["CFBundleShortVersionString": "26.1"], developer.deletingLastPathComponent().appendingPathComponent("Info.plist"))
        try plist(["ProductBuildVersion": "17B55"], developer.deletingLastPathComponent().appendingPathComponent("version.plist"))
        let runtimes = root.appendingPathComponent("Runtimes")
        let runtime = runtimes.appendingPathComponent("test.simruntime")
        try plist(["CFBundleIdentifier": ReadinessFixture.policy.environment.runtimeIdentifier!, "ProductBuildVersion": ReadinessFixture.policy.environment.runtimeBuild!], runtime.appendingPathComponent("Contents/Info.plist"))
        try plist(["SupportedDeviceTypes": [["identifier": ReadinessFixture.policy.environment.modelIdentifier!]]], runtime.appendingPathComponent("Contents/Resources/profile.plist"))
        let missing = root.appendingPathComponent("missing")
        let unreadable = root.appendingPathComponent("file-instead-of-directory")
        try Data([1, 2, 3]).write(to: unreadable)
        func fingerprint() throws -> [String: String] {
            let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path)
            return try Dictionary(uniqueKeysWithValues: paths.sorted().map { path in
                let url = root.appendingPathComponent(path)
                let values = try url.resourceValues(forKeys: [.isRegularFileKey])
                return (path, values.isRegularFile == true ? SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined() : "directory")
            })
        }
        let before = try fingerprint()
        let observer = NativeHostReadinessObserver(developerDirectory: developer, runtimeRoots: [runtimes, missing, unreadable], storageRoot: root, verifier: tool)
        let host = observer.observe()
        #expect(host.capabilities?.xcodeBuild == "17B55")
        #expect(host.capabilities?.simulators.first?.modelIdentifiers == [ReadinessFixture.policy.environment.modelIdentifier!])
        #expect(host.issues.contains("Runtime inventory incomplete"))
        #expect(try fingerprint() == before)
        #expect(!FileManager.default.fileExists(atPath: missing.path))
        var broken = observer; broken.verifier = missing
        #expect(broken.observe().capabilities == nil)
        #expect(try fingerprint() == before)
        #expect(throws: (any Error).self) { try NativeHostReadinessObserver.plist(unreadable) }
        let isolated = collector(host).collect(policy: ReadinessFixture.policy, batteryAllowed: false)
        #expect(!isolated.eligible && isolated.lease != .unknown)
    }
    @Test(.mainThreadTurn) @MainActor func nativeFixturesAndAllLocaleSetupContactAndCountLabelsRender() throws {
        let labels = ["Environment mismatch", "Simulator capacity observed available", "Allow work on battery", "Architecture mismatch", "Available storage", "Battery work allowed", "Capabilities unavailable", "Connect external power", "Controller contact unknown", "Current observation", "Environment eligible — execution disabled", "Execution user unavailable", "External power required", "Full reconciliation required", "Last contact", "Last heard %lld s ago", "Last-known work", "Lease observation unavailable", "Local read-only observation", "Memory observation unavailable", "Memory pressure blocks new work", "New work blocked", "Occupied simulator slots", "Power state unavailable", "Readiness", "Required environment not configured", "Required simulator runtime missing", "Required tools missing", "Required tools or storage unavailable", "Runtime inventory incomplete", "Simulator capacity occupied", "Simulator runtimes", "Storage too low", "Worker sleeping", "Xcode mismatch"]
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label) }
            }
            for name in ReadinessFixture.names {
                let contact = ReadinessFixture.contact(name)
                let data = try NativeReadinessCapture.png(contact: contact, language: language, dark: language == "ja")
                let image = try #require(NSBitmapImageRep(data: data))
                #expect(image.pixelsWide == 880 && image.pixelsHigh > 400)
            }
        }
        #expect(try WorkerOptions.parse(["--readiness-fixture", "power-loss"]).readinessFixture == "power-loss")
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--readiness-fixture", "live"]) }
        let options = try WorkerOptions.parse(["--readiness-fixture", "stale", "--capture", "/dev/null", "--state", "/dev/null"])
        try options.export()
    }
    @Test @MainActor func enrolledOccupancyFollowsTheCurrentHostAndBootOnly() async throws {
        let files = FileManager.default
        let root = files.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch")
            .resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let file = root.appendingPathComponent("worker-enrollment.json")
        let boot = root.appendingPathComponent("boot")
        let machine = UUID(), session = UUID()
        let platform = try PropertyListSerialization.data(fromPropertyList: [["IOPlatformUUID": machine.uuidString]],
                                                           format: .xml, options: 0)
        func enroll(_ name: UUID, uid: UInt32 = getuid(), context: String = WorkerEnrollment.context) throws {
            let record = WorkerEnrollment(machine_id: name.uuidString, execution_uid: uid, context: context)
            try JSONEncoder().encode(record).write(to: file, options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        try enroll(machine)
        try Data((session.uuidString + "\n").utf8).write(to: boot)
        #expect(try WorkerEnrollment.read(file).machine_id == machine.uuidString)
        let nextBoot = UUID()
        let observer = AuthoritativeLeaseObserver(enrollment: file, probe: { query in
            switch query {
            case .platformIdentity: return platform
            case .bootSession: return try Data(contentsOf: boot)
            case .worker(_, let host, let current, let sequence):
                if sequence == 1 {
                    #expect(host == machine && current == session)
                } else if sequence == 2 || sequence == 3 {
                    #expect(host == machine && current == nextBoot)
                    if sequence == 2 { throw ReadinessFailure.unavailable }
                } else {
                    #expect(host == nil && current == nil)
                }
                // Even a producer replaying the original occupied claim cannot restore trust.
                return try producer(machine: machine, session: session, sequence: sequence, occupied: 1,
                                    observedAt: Date().timeIntervalSince1970)
            default: throw ReadinessFailure.unavailable
            }
        }, sourceDigest: { _ in AuthoritativeLeaseObserver.sourceHash })
        let service = ReadinessService(collector: .init(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
                                                       leases: observer), source: ReadinessFixture.source)
        service.policy = ReadinessFixture.policy
        func sample() async throws -> ReadinessPublication {
            try JSONDecoder().decode(ReadinessPublication.self, from: await service.perform("reconcile", payload: Data()))
        }
        func expectUnknown() async throws {
            let publication = try await sample()
            #expect(publication.report.lease == .unknown && publication.report.blockers.contains(.leaseUnavailable))
            #expect(publication.leaseObservation?.blockers == ["machine/session identity unavailable"])
            #expect(!publication.report.eligible)
        }
        let first = try await sample()
        #expect(first.event.source == ReadinessFixture.source)
        #expect(first.leaseObservation?.available == true && first.leaseObservation?.occupied == 1)
        #expect(first.report.lease == .occupied && first.report.blockers == [.capacityOccupied])
        try Data(nextBoot.uuidString.utf8).write(to: boot)
        let failed = try await sample()
        #expect(failed.leaseObservation == nil && failed.report.lease == .unknown)
        #expect(failed.report.blockers.contains(.leaseUnavailable))
        try await expectUnknown()
        try files.removeItem(at: file)
        try await expectUnknown()
        #expect(!files.fileExists(atPath: file.path))
        try enroll(UUID())
        try await expectUnknown()
        try enroll(machine, uid: getuid() + 1)
        try await expectUnknown()
        try JSONSerialization.data(withJSONObject: ["machine_id": machine.uuidString, "execution_uid": getuid(),
                                                   "context": WorkerEnrollment.context, "extra": 1]).write(to: file)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(throws: AdmissionFailure.unavailable) { _ = try WorkerEnrollment.read(file) }
        try enroll(machine, context: "studio")
        try await expectUnknown()
        try enroll(machine)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try await expectUnknown()
        try enroll(machine)
        let other = root.appendingPathComponent("other")
        try files.linkItem(at: file, to: other)
        try await expectUnknown()
        try files.removeItem(at: file)
        try files.createSymbolicLink(at: file, withDestinationURL: other)
        try await expectUnknown()
        try files.removeItem(at: file)
        try files.moveItem(at: other, to: file)
        try Data("kern.boottime text".utf8).write(to: boot)
        try await expectUnknown()
        try files.removeItem(at: boot)
        try await expectUnknown()
        let changed = AuthoritativeLeaseObserver(enrollment: file, probe: { query in
            switch query {
            case .platformIdentity: return platform
            case .bootSession: return Data(session.uuidString.utf8)
            default: Issue.record("unreviewed producer invoked"); throw ReadinessFailure.unavailable
            }
        }, sourceDigest: { _ in "changed" })
        #expect(throws: ReadinessFailure.unavailable) { _ = try changed.observe() }
    }
    private func producer(machine: UUID?, session: UUID?, sequence: UInt64, complete: Bool = true,
                          occupied: Int = 0, status: String = "available", observedAt: Double = 100,
                          blockers: [String]? = nil) throws -> Data {
        let source: [String: Any] = ["status": status]
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "kind": "worker_resource_observation", "observed_at": observedAt, "sequence": String(sequence),
            "producer": ["api": "simulator-lease.observe_resources", "api_version": 1, "source_sha256": AuthoritativeLeaseObserver.sourceHash],
            "machine": ["installation_id": machine?.uuidString as Any? ?? NSNull(), "boot_session_id": session?.uuidString as Any? ?? NSNull(), "identity_provenance": machine == nil ? "unknown" : "supplied"],
            "process_source": source,
            "simulator_pool": ["source": source, "inventory_source": source, "capacity_source": source,
                "complete": complete, "state": occupied > 0 ? "occupied" : "idle", "blockers": blockers ?? (complete ? [] : ["incomplete source"]),
                "occupied_observed_minimum": occupied, "unoccupied_observed": complete ? max(0, 1 - occupied) as Any : NSNull()]
        ])
    }
    @Test func authoritativeProducerMapsConservativeSourceStatesAndRefusesWrongProvenance() throws {
        let machine = UUID(), session = UUID()
        func map(_ bytes: Data, now: Double = 100) throws -> LeaseReadiness {
            try AuthoritativeLeaseObserver.map(bytes, expectedMachine: machine, expectedSession: session, expectedSequence: 1, now: now)
        }
        let idle = try producer(machine: machine, session: session, sequence: 1)
        #expect(try map(idle).available)
        let occupied = try map(producer(machine: machine, session: session, sequence: 1, occupied: 2))
        #expect(occupied.available && occupied.occupied == 2)
        for status in ["missing", "partial", "unavailable", "stale", "unknown"] {
            let mapped = try map(producer(machine: machine, session: session, sequence: 1, status: status))
            #expect(!mapped.available && mapped.sourceStates["lease"] == status)
            #expect(mapped.status != .current)
        }
        #expect(try !map(producer(machine: nil, session: nil, sequence: 1)).available)
        #expect(try !map(producer(machine: UUID(), session: session, sequence: 1)).available)
        #expect(try !map(producer(machine: machine, session: session, sequence: 1, complete: false)).available)
        #expect(try !map(idle, now: 131).available)
        #expect(try !map(idle, now: 99).available)
        for (key, value) in [("kind", "studio"), ("schema_version", 2), ("sequence", "2"), ("producer", [:])] as [(String, Any)] {
            var object = try JSONSerialization.jsonObject(with: idle) as! [String: Any]; object[key] = value
            let bad = try JSONSerialization.data(withJSONObject: object)
            #expect(throws: (any Error).self) { try map(bad) }
        }
        #expect(throws: (any Error).self) { try map(Data("partial".utf8)) }
        #expect(throws: (any Error).self) { try map(Data(repeating: 1, count: 1_048_577)) }
    }
    /// B-01. The pinned producer names a missing identity itself whenever it is given none, which is
    /// what production does today; the Worker adds the same words only for what the producer cannot
    /// see, an identity that was supplied and is not this Worker's.
    @Test func aMissingIdentityIsNamedOnceWhetherTheProducerOrTheWorkerNoticedIt() throws {
        let phrase = "machine/session identity unavailable", other = "process observation unavailable"
        let machine = UUID(), session = UUID()
        func named(_ lease: LeaseReadiness) -> Int { lease.blockers.filter { $0 == phrase }.count }
        // Nothing supplied on either side, as in the default export: the producer has already said so.
        let unsupplied = try AuthoritativeLeaseObserver.map(
            producer(machine: nil, session: nil, sequence: 1, complete: false, blockers: [other, phrase]),
            expectedMachine: nil, expectedSession: nil, expectedSequence: 1, now: 100)
        #expect(unsupplied.blockers == [other, phrase])
        #expect(!unsupplied.available && unsupplied.status != .current)
        // The Worker expected an identity and the producer was given none: still once.
        let expected = try AuthoritativeLeaseObserver.map(
            producer(machine: nil, session: nil, sequence: 1, complete: false, blockers: [phrase]),
            expectedMachine: machine, expectedSession: session, expectedSequence: 1, now: 100)
        #expect(expected.blockers == [phrase] && !expected.available)
        // Supplied, but another machine's: only the Worker can notice, so only the Worker says it.
        let foreign = try AuthoritativeLeaseObserver.map(
            producer(machine: UUID(), session: session, sequence: 1),
            expectedMachine: machine, expectedSession: session, expectedSequence: 1, now: 100)
        #expect(foreign.blockers == [phrase] && !foreign.available)
        // A producer that omitted the reason does not get to hide it.
        let silent = try AuthoritativeLeaseObserver.map(
            producer(machine: nil, session: nil, sequence: 1, complete: false, blockers: [other]),
            expectedMachine: nil, expectedSession: nil, expectedSequence: 1, now: 100)
        #expect(silent.blockers == [other, phrase])
        // A matching identity is never called missing.
        let matched = try AuthoritativeLeaseObserver.map(
            producer(machine: machine, session: session, sequence: 1),
            expectedMachine: machine, expectedSession: session, expectedSequence: 1, now: 100)
        #expect(named(matched) == 0 && matched.blockers.isEmpty && matched.available)
    }
    @Test func authoritativeFailureRetainsOriginalSourceAgeAndOccupancyWithoutAvailability() throws {
        final class Inputs: @unchecked Sendable {
            var calls = 0
            let bytes: Data
            init(_ bytes: Data) { self.bytes = bytes }
            func next() throws -> Data { calls += 1; if calls > 1 { throw ReadinessFailure.unavailable }; return bytes }
        }
        let machine = UUID(), session = UUID(), time = Date().timeIntervalSince1970
        let inputs = Inputs(try producer(machine: machine, session: session, sequence: 1, occupied: 1, observedAt: time))
        let observer = AuthoritativeLeaseObserver(root: URL(fileURLWithPath: "/never-created"), machine: machine, session: session,
            probe: { _ in try inputs.next() }, sourceDigest: { _ in AuthoritativeLeaseObserver.sourceHash })
        let first = try observer.observe(), failed = try observer.observe()
        #expect(first.available && first.occupied == 1)
        #expect(!failed.available && failed.occupied == 1 && failed.sourceObservedAt == time && failed.sourceStatus == "unavailable")
        let wrong = AuthoritativeLeaseObserver(root: URL(fileURLWithPath: "/never-created"), probe: { _ in Issue.record("must not invoke wrong source"); return Data() }, sourceDigest: { _ in "wrong" })
        #expect(throws: (any Error).self) { try wrong.observe() }
        #expect(!FileManager.default.fileExists(atPath: "/never-created"))
    }
    /// S-43. `tools/record-admission-fixtures.py` gave the selected lease script and the one it replaced the same
    /// enrolled inputs. They observe the same thing; only the selected script's observation is read.
    @Test func theSelectedProducerObservesWhatTheReplacedOneDidAndOnlyItIsRead() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let fixture = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent("Resources/Fixtures/lease-producers.json"))) as? [String: Any])
        let enrolled = try #require(fixture["enrolled"] as? [String: String])
        let machine = try #require(UUID(uuidString: enrolled["machine_id"] ?? "")), session = try #require(UUID(uuidString: enrolled["boot_id"] ?? ""))
        let now = try #require(fixture["now"] as? Double)
        let producers = try #require(fixture["producers"] as? [String: [String: Any]])
        let selected = try #require(producers["selected"]), previous = try #require(producers["previous"])
        #expect(selected["revision"] as? String == AuthoritativeLeaseObserver.sourceRevision)
        #expect(selected["sha256"] as? String == AuthoritativeLeaseObserver.sourceHash)
        #expect(previous["revision"] as? String == "6067886dc4209f10345e5529ecc1978d992d3db8")
        #expect(previous["sha256"] as? String == "a19e721176e1e0c4debb037c98a14d9369e4a44dff88b51fe08a39136cdd1bce")
        let ours = try #require(selected["observations"] as? [String: [String: Any]])
        let theirs = try #require(previous["observations"] as? [String: [String: Any]])
        #expect(Set(ours.keys) == ["idle", "occupied", "expired", "stale-owner"] && Set(theirs.keys) == Set(ours.keys))
        func withoutDigest(_ observation: [String: Any]) -> NSDictionary {
            var observation = observation, producer = observation["producer"] as? [String: Any] ?? [:]
            producer["source_sha256"] = nil; observation["producer"] = producer
            return observation as NSDictionary
        }
        func map(_ observation: [String: Any]?, machine: UUID) throws -> LeaseReadiness {
            try AuthoritativeLeaseObserver.map(JSONSerialization.data(withJSONObject: try #require(observation)),
                expectedMachine: machine, expectedSession: session, expectedSequence: 1, now: now)
        }
        for (name, observation) in ours {
            let other = try #require(theirs[name])
            #expect(withoutDigest(observation) == withoutDigest(other), "\(name) differs between the two scripts")
            // Changed bytes refuse work: the replaced script's observation is not read at all.
            #expect(throws: ReadinessFailure.unavailable) { _ = try map(other, machine: machine) }
        }
        let collector = ReadinessCollector(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()), leases: UnavailableLeaseObserver())
        func report(_ lease: LeaseReadiness) -> ReadinessReport {
            collector.report(.init(host: ReadinessFixture.host(), lease: lease), policy: ReadinessFixture.policy, batteryAllowed: false)
        }
        let idle = try map(ours["idle"], machine: machine)
        #expect(idle.available && idle.occupied == 0 && idle.status == .current && report(idle).eligible)
        let occupied = try map(ours["occupied"], machine: machine)
        #expect(occupied.available && occupied.occupied == 1 && report(occupied).blockers == [.capacityOccupied])
        // An expired inventory is unknown, never free and never occupied.
        let expired = try map(ours["expired"], machine: machine)
        #expect(!expired.available && expired.status == .stale && expired.sourceStates["inventory"] == "stale")
        #expect(report(expired).blockers == [.leaseUnavailable] && report(expired).lease == .unknown)
        // A claim whose owner is gone keeps the place and stops new work until its owner reconciles it.
        let abandoned = try map(ours["stale-owner"], machine: machine)
        #expect(!abandoned.available && abandoned.occupied == 1 && abandoned.blockers.contains("owner identity stale"))
        #expect(report(abandoned).blockers.contains(.leaseUnavailable) && !report(abandoned).eligible)
        // The same observation names another Mac when this Worker is enrolled as someone else.
        let foreign = try map(ours["idle"], machine: UUID())
        #expect(!foreign.available && foreign.blockers == ["machine/session identity unavailable"] && !report(foreign).eligible)
    }
    @Test func supportedRuntimeQueryMapsModernExactBuildAndModelsAndRefusesPartialData() throws {
        let complete = Data(#"{"runtimes":[{"identifier":"modern-cryptex","buildversion":"24B8117","isAvailable":true,"supportedDeviceTypes":[{"identifier":"phone-model"}]},{"identifier":"unavailable","buildversion":"old","isAvailable":false}]}"#.utf8)
        let result = try NativeHostReadinessObserver.runtimeCapabilities(complete)
        #expect(result == [.init(runtimeIdentifier: "modern-cryptex", runtimeBuild: "24B8117", modelIdentifiers: ["phone-model"])])
        for partial in [#"{"runtimes":[{"identifier":"runtime","buildversion":"build","isAvailable":true}]}"#, #"{"runtimes":[]"#] {
            #expect(throws: (any Error).self) { try NativeHostReadinessObserver.runtimeCapabilities(Data(partial.utf8)) }
        }
        #expect(try NativeHostReadinessObserver.runtimeCapabilities(Data(#"{"runtimes":[]}"#.utf8)).isEmpty)
    }

}
