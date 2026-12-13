import Foundation
import AppKit
import Darwin
import SignalboxCore
import Testing
@testable import SignalboxWorker

private typealias Fixture = UnitExecutionFixture
private typealias Bench = UnitExecutionFixture.Bench
private typealias Script = RecordedUnitRunner.Script
private typealias Package = ArtifactPackageFixture.Package

/// An owned scratch area. Every service lifetime under test gets a directory beneath it, and a restarted
/// one is given the directory the earlier one left.
private final class Scratch {
    let root: String
    private var made = 0
    init() throws {
        // Storage roots must be canonical and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-drain-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
    func directory() throws -> String {
        made += 1
        let path = root + "/lifetime-" + String(made)
        guard mkdir(path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return path
    }
}
private func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
/// Every regular file beneath a directory, by relative path, with its hash.
private func tree(_ path: String) -> [String: String] {
    var found: [String: String] = [:]
    guard let walker = FileManager.default.enumerator(atPath: path) else { return found }
    for case let relative as String in walker {
        var info = stat()
        if lstat(path + "/" + relative, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
           let bytes = FileManager.default.contents(atPath: path + "/" + relative) { found[relative] = EvidenceDigest.hex(bytes) }
    }
    return found
}
private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
private var failing: Script {
    var script = Script(tests: [Fixture.test("testAdmitsOneSimulator()"), Fixture.test("testKeepsItsTicket()", .failed), Fixture.test("testRefusesAForeignRelease()")])
    script.exitCode = 1
    return script
}
private let digest = String(repeating: "a", count: 64)
private let second = Fixture.binding(2, run: 2), third = Fixture.binding(3, run: 3)

/// One reserved attempt for an admitted package, ready to be ordered.
private struct Ready {
    let bench: Bench
    let package: Package
    let binding: AdmissionBinding
    var order: PartitionOrder { Fixture.order(package, binding) }
    var evidence: String { bench.roots.evidence.path + "/" + binding.backendAttemptID.uuidString.lowercased() }
    var udid: UUID { UUID(uuidString: binding.resource.localResourceID)! }
}
private func prepare(_ root: String, script: Script = .init(tests: Fixture.passing), lifetime: Bench.Lifetime = .init(journaled: true, queues: true)) throws -> Ready {
    let bench = try Bench(root: root, script: script, lifetime: lifetime)
    let package = try ArtifactPackageFixture.makePackage(), binding = Fixture.binding()
    #expect(try bench.admit(package) != nil)
    #expect(bench.ask(binding).state == .admitted)
    return Ready(bench: bench, package: package, binding: binding)
}
private func refused(_ bench: Bench, _ order: PartitionOrder) -> ExecutionRefusal? {
    do { _ = try bench.executor.execute(order); return nil } catch { return error as? ExecutionRefusal }
}
/// What the recovery journal on disk says of new work. Nil is taking work.
private func journaled(_ root: String) -> AttemptAdmission? {
    FileManager.default.contents(atPath: root + "/journal/" + RecoveryJournal.fileName).flatMap { try? JSONDecoder().decode(RecoveryRecord.self, from: $0) }?.admission
}
/// A stand-in Studio that lets a test look at the Worker at the moment a receipt is offered.
private final class NoticingTransport: ItemReceiptTransport, @unchecked Sendable {
    private let studio: RecordedStudio
    private let before: @Sendable () -> Void
    init(_ studio: RecordedStudio, before: @escaping @Sendable () -> Void) { self.studio = studio; self.before = before }
    func open(reference: String, header: Data) throws -> ReceiptHolding { before(); return try studio.open(reference: reference, header: header) }
    func send(_ chunk: ReceiptChunk) throws { try studio.send(chunk) }
    func commit(reference: String) throws -> ReceiptAnswer { try studio.commit(reference: reference) }
}
/// The owner of pause and drain on its own, over a journal directory a test made and a lease backend nobody reaches.
private struct Alone {
    let supervisor: AuthoritySupervisor
    let drain: DrainController
    let stops = FixtureCounter()
    let agrees = Box(true)
    init(journal directory: String?) throws {
        supervisor = try AuthoritySupervisor(controller: AdmissionFixture.controller, clock: FixtureClock(), localOwner: Fixture.localOwner,
                                             journal: directory.map { try RecoveryJournal(directory: URL(fileURLWithPath: $0, isDirectory: true)) }, processes: RecordedProcesses())
        let stops = stops, agrees = agrees
        drain = DrainController(supervisor: supervisor, admission: AdmissionCoordinator(source: AdmissionFixture.source, open: { throw AdmissionFailure.unavailable }),
                                stopService: { if agrees.value { stops.add() }; return agrees.value })
    }
}

/// Same journal and signed-client endpoint as the helper, with recorded host and lease observations.
@MainActor final class LocalControlFixture {
    let local: ServiceSupervisor
    let owner: ServiceAuthority
    let admission: AdmissionService
    let readiness: ReadinessService

    init(_ storage: WorkerStorage, restarting: Bool = false) throws {
        if !restarting {
            try RecoveryJournal(directory: #require(storage.journal)).store(.init(controller: AdmissionFixture.controller))
        }
        // A signed menu refresh reads pairing and readiness too. Keep those
        // calls on the fixture, away from the installed service and Keychain.
        local = ServiceSupervisor(storage: storage, pairingAction: { _, _ in
            (try? JSONEncoder().encode(PairingFixture.record(mode: "approved").snapshot)) ?? Data()
        }, readinessAction: { _, _ in
            (try? JSONEncoder().encode(ServiceMenuFixture.readiness("connected"))) ?? Data()
        }) {}
        owner = try ServiceAuthority(storage: storage, owner: restarting ? Fixture.restartedOwner : Fixture.localOwner,
                                     clock: FixtureClock())
        let backend = FixtureLeaseBackend(isDown: { _ in true })
        admission = AdmissionService(coordinator: .init(source: AdmissionFixture.source, open: { backend }))
        readiness = ReadinessService(collector: .init(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
            leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "fixture"))),
            source: ReadinessFixture.source)
        readiness.policy = ReadinessFixture.policy
        let pairing = PairingService(store: try PairingStore(persistence: MemoryPairingPersistence()),
            dialer: ControllerFixtureDialer(), worker: PairingFixture.worker, identity: PairingFixture.identity())
        ServiceAuthority.connect(pairing, authority: owner, admission: admission, local: local, readiness: readiness)
    }

    func acquire(_ binding: AdmissionBinding) async throws -> AdmissionResponse {
        var response: AdmissionResponse?
        admission.send = { response = $0 }
        try await admission.handleControl(.init(version: .init(minor: 2), requestID: UUID(),
            operation: .admissionRequest(.init(binding: binding, sequence: 1, action: .acquire(label: "fixture")))))
        return try #require(response)
    }
}

/// Serialized: this suite restarts stand-in service lifetimes over one directory.
@Suite(.serialized) struct DrainTests {
    // MARK: Pause

    @Test @MainActor func localModeSurvivesRestartAndRemoteTrafficCannotResumeIt() async throws {
        let scratch = try Scratch()
        let storage = WorkerStorage(buildDrive: URL(fileURLWithPath: try scratch.directory()))
        do {
            let first = try LocalControlFixture(storage)
            let paused = try #require(first.owner.localControl("pause"))
            #expect(paused.recorded && paused.phase == .paused)
            let stale: Data = await withCheckedContinuation { continuation in
                first.local.localControl(action: "resume", session: UUID().uuidString) { continuation.resume(returning: $0) }
            }
            #expect(stale.isEmpty)
            #expect(first.owner.localControl("stopCurrentWork") == nil)
            #expect(first.owner.localControl("stopAfterCurrentWork:invalid") == nil)
            let response = try await first.acquire(second)
            #expect(response.state == .blocked && response.diagnostics == ["Paused"])
        }
        let restored = try LocalControlFixture(storage, restarting: true)
        let readiness = restored.readiness
        #expect(restored.owner.localControl("status")?.phase == .paused)
        #expect(!restored.owner.canAdmit)
        try await readiness.handleControl(.init(version: .init(minor: 3), requestID: UUID(),
                                               operation: .heartbeat(sequence: 4)))
        let data = await readiness.perform("reconcile", payload: Data())
        let heartbeat = try JSONDecoder().decode(ReadinessPublication.self, from: data)
        #expect(heartbeat.report.blockers.contains(.paused))
        #expect(try await restored.acquire(second).state == .blocked)
        await readiness.clearControllerContext().value
        #expect(restored.owner.localControl("resume")?.phase == .accepting)
        let unavailable = try await restored.acquire(second)
        #expect(unavailable.state == .blocked && !unavailable.diagnostics.contains("Paused"))
        readiness.policy = ReadinessFixture.policy
        #expect(try await restored.acquire(second).state == .admitted)
        #expect(restored.admission.coordinator.finish(second) == .released)
        print("LOCAL_CONTROL restart paused, heartbeat blocked, resumed without policy blocked, policy restored admitted")
    }

    @Test @MainActor func menuStopRequestsSurviveSeparateServiceLifetimes() async throws {
        try await UnitExecutionTests().exerciseLocalStops()
    }

    @Test @MainActor func replayHoldsTheServiceUntilAllReceiptCheckpointsSettle() throws {
        let scratch = try Scratch()
        let fixture = try LocalControlFixture(WorkerStorage(buildDrive: URL(fileURLWithPath: scratch.directory())))
        let drain = try #require(fixture.owner.drain)
        try #require(drain.beginReplay())
        try #require(drain.beginReplay())
        #expect(fixture.owner.localControl("stopAfterCurrentWork")?.holds == [.receiptSending])
        drain.endReplay()
        var idle = true
        fixture.local.stopIfIdle { idle = $0 }
        #expect(!idle && !fixture.local.state().stopping)
        drain.endReplay()
        #expect(fixture.local.state().stopping && drain.status.phase == .stopped)
        #expect(!drain.beginReplay() && !drain.resume())
    }

    @Test @MainActor func pairedCollectionAndEveryUploadSettleOnOneOwner() async throws {
        try await UnitExecutionTests().exercisePausedDelivery()
    }


    @Test func pauseRefusesNewWorkWhileTheRunningAttemptFinishesAndStaysVisible() throws {
        let scratch = try Scratch()
        let clock = FixtureClock()
        let during = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.during = { during.value?() }
        let ready = try prepare(try scratch.directory(), script: script, lifetime: .init(journaled: true, clock: clock, queues: true))
        let bench = ready.bench, drain = bench.drain, attempt = ready.binding.attempt, root = bench.root
        let paused = Box(false), seen = Box<[DrainStatus]>([]), answers = Box<[AdmissionResponse]>([]), sent = Box<[Int]>([])
        let begins = Box<[AuthorityRefusal?]>([]), renewals = Box<[AttemptRejection?]>([]), disk = Box<AttemptAdmission?>(nil)
        during.value = {
            let before = bench.backend.requests.count
            paused.value = drain.pause()
            seen.value = [drain.status]
            answers.value = [bench.ask(second, blockers: drain.blockers())]
            sent.value = [before, bench.backend.requests.count]
            // Core itself refuses to begin anything, whoever asks.
            begins.value = [bench.supervisor.begin(second.attempt, binding: second, manifestDigest: digest)]
            // The Studio goes on renewing what it authorised, past the first ninety seconds.
            renewals.value = (0..<2).map { _ in clock.advance(seconds: 60); return bench.supervisor.renew(attempt) }
            disk.value = journaled(root)
        }
        let result = try bench.executor.execute(ready.order)
        during.value = nil

        let status = try #require(seen.value.first)
        #expect(paused.value && status.admission == .paused && status.phase == .paused && status.activeAttempt == attempt)
        #expect(status.recorded && status.journal == .current && status.holds.isEmpty && status.events.map(\.kind) == [.paused] && disk.value == .paused)
        // A new request is refused with the reason, and the lease backend is never asked.
        let answer = try #require(answers.value.first)
        #expect(answer.state == .blocked && answer.diagnostics == ["Paused"] && answer.ticket == nil && sent.value[0] == sent.value[1])
        #expect(bench.coordinator.snapshot().records.map(\.binding) == [ready.binding])
        #expect(begins.value == [.core(.admissionStopped)] && bench.supervisor.journaled.map(\.identity) == [attempt])
        // What was running finished exactly as it would have: renewed, passed, cleaned up.
        #expect(renewals.value == [nil, nil])
        let report = result.report
        #expect(report.stage == .finished && report.verdict == .testsPassed && report.fence == nil && report.cleanupConfirmed == true && report.doubts.isEmpty)
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(core.outcome == .succeeded && core.endReason == .reported && core.cleanup == .confirmed && bench.runner.calls == 1)
        // Its result is collected and the Studio holds the receipt, all while paused.
        let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: ready.order)
        let studio = RecordedStudio()
        let upload = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(receipt)
        #expect(receipt.observation == .testsPassed && receipt.complete && upload.stage == .held && studio.receipts.count == 1)
        // Still paused, still visible, and nothing stopped the service.
        let after = drain.status
        #expect(after.phase == .paused && after.activeAttempt == nil && after.recorded && bench.serviceStops == 0 && !bench.service.state().stopping)
        #expect(WorkerControlsView.offered(after) == [.resume, .stopAfterCurrentWork] && drain.blockers() == ["Paused"])
        #expect(drain.settle().phase == .paused && bench.serviceStops == 0)

        // The Studio is told, through the readiness report its heartbeat carries.
        let collector = ReadinessCollector(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
                                           leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "fixture")))
        let open = collector.collect(policy: ReadinessFixture.policy, batteryAllowed: false)
        let closed = collector.collect(policy: ReadinessFixture.policy, batteryAllowed: false, admission: bench.supervisor.snapshot.admission)
        #expect(open.eligible && closed.blockers == [.paused] && !closed.eligible && closed.advice == .blocked)
        #expect(collector.collect(policy: ReadinessFixture.policy, batteryAllowed: false, admission: .draining).blockers == [.draining])
        var publisher = HeartbeatPublisher(source: ReadinessFixture.source, generation: UUID(), clock: clock)
        let first = publisher.publication(report: open, values: ReadinessFixture.values())
        let next = publisher.publication(report: closed, values: ReadinessFixture.values())
        #expect(first?.report.blockers == [] && next?.report.blockers == [.paused] && next?.event.sequence == 2)
    }

    @Test func aReservedAttemptThatHasNotBegunWaitsForResumeAndLosesNothing() throws {
        let scratch = try Scratch()
        let ready = try prepare(try scratch.directory())
        let bench = ready.bench, drain = bench.drain
        #expect(drain.pause())
        // Its order is refused in Core's own word and in words a person reads; nothing ran and nothing was taken.
        #expect(refused(bench, ready.order) == .authority(.admissionStopped))
        let shown = bench.executor.status
        #expect(shown.stage == .refused && shown.refusal == "admissionStopped" && shown.refusalLabel == "Not taking new work")
        #expect(bench.runner.calls == 0 && bench.supervisor.journaled.isEmpty && bench.cache.snapshot().pinned.isEmpty)
        // The reservation is where it was, and its own poll is never stood in the way of.
        let ticket = try #require(bench.coordinator.snapshot().records.first?.ticket)
        #expect(bench.ask(ready.binding, .poll(ticket: ticket), blockers: drain.blockers()).state == .admitted)
        // After a resume the very same order runs.
        #expect(drain.resume() && journaled(bench.root) == nil)
        let result = try bench.executor.execute(ready.order)
        #expect(result.report.verdict == .testsPassed && bench.runner.calls == 1)
    }

    @Test func resumeKeepsAWaitingTicketAndStillAnswersToReadinessAndCapacity() throws {
        let scratch = try Scratch()
        let bench = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true, idleSimulatorDown: true))
        let drain = bench.drain, first = Fixture.binding()
        let held = bench.ask(first), waiting = bench.ask(second)
        let ticket = try #require(waiting.ticket), holding = try #require(held.ticket)
        #expect(held.state == .admitted && waiting.state == .waiting && waiting.order == 1 && waiting.position == 1)
        #expect(drain.pause())
        let sent = bench.backend.requests.count
        // Paused: the waiting ticket keeps its ticket and its place, and is not put to the lease backend.
        let kept = bench.ask(second, .poll(ticket: ticket), blockers: drain.blockers())
        #expect(kept.state == .blocked && kept.ticket == ticket && kept.order == 1 && kept.diagnostics == ["Paused"])
        #expect(bench.ask(third, blockers: drain.blockers()).state == .blocked)
        #expect(bench.backend.requests.count == sent && bench.coordinator.snapshot().records.map(\.state) == [.admitted, .waiting])
        // Pausing gives nothing back, however often it is looked at.
        #expect(drain.settle().phase == .paused && bench.backend.requests.count == sent && drain.status.events.map(\.kind) == [.paused])

        #expect(drain.resume() && drain.blockers().isEmpty && drain.status.phase == .accepting)
        // Readiness still decides.
        let unready = bench.ask(second, .poll(ticket: ticket), blockers: drain.blockers() + ["Connect external power"])
        #expect(unready.state == .blocked && unready.diagnostics == ["Connect external power"] && unready.ticket == ticket)
        // Capacity still decides, in the order the tickets were taken.
        let still = bench.ask(second, .poll(ticket: ticket), blockers: drain.blockers())
        #expect(still.state == .waiting && still.ticket == ticket && still.order == 1 && still.position == 1)
        let later = bench.ask(third, blockers: drain.blockers())
        let behind = try #require(later.ticket)
        #expect(later.state == .waiting && later.order == 2 && later.position == 2)
        #expect(bench.ask(first, .release(ticket: holding)).state == .released)
        // The newer request asks first for the free place and does not get past the older ticket.
        #expect(bench.ask(third, .poll(ticket: behind)).state == .waiting)
        let admitted = bench.ask(second, .poll(ticket: ticket))
        #expect(admitted.state == .admitted && admitted.ticket == ticket)
        #expect(bench.ask(third, .poll(ticket: behind)).position == 1)
        #expect(bench.coordinator.snapshot().records.map(\.state) == [.released, .admitted, .waiting] && bench.serviceStops == 0)
    }

    // MARK: Stop after current work

    @Test func stopAfterCurrentWorkIsRecordedAndStopsTheServiceOnlyAfterTheEvidenceIsCollected() throws {
        let scratch = try Scratch()
        let clock = FixtureClock(), root = try scratch.directory(), studio = RecordedStudio()
        let first = Fixture.binding()
        do {
            let during = Box<(@Sendable () -> Void)?>(nil)
            var script = failing
            script.during = { during.value?() }
            let ready = try prepare(root, script: script, lifetime: .init(journaled: true, clock: clock, queues: true))
            let bench = ready.bench, drain = bench.drain
            let queued = bench.ask(second)
            #expect(queued.state == .waiting)
            // The service's own stop refuses while anything is held, whoever asks.
            #expect(bench.service.state().activeWorkID != nil && !bench.service.stopDrained() && bench.serviceStops == 0)
            let mid = Box<[DrainStatus]>([]), answers = Box<[AdmissionResponse]>([]), disk = Box<AttemptAdmission?>(nil)
            during.value = {
                _ = drain.stopAfterCurrentWork()
                mid.value = [drain.status]
                answers.value = [bench.ask(third, blockers: drain.blockers())]
                disk.value = journaled(root)
            }
            let result = try bench.executor.execute(ready.order)
            during.value = nil
            // Asked mid-run: recorded, the waiting ticket withdrawn on the backend's word, nothing running touched.
            let asked = try #require(mid.value.first)
            #expect(asked.phase == .draining && asked.admission == .draining && asked.recorded && asked.activeAttempt == first.attempt && disk.value == .draining)
            #expect(asked.holds == [.attemptRunning, .placeHeld] && asked.events.map(\.kind) == [.drainRequested, .requestWithdrawn])
            #expect(asked.events.last?.attempt == second.attempt && asked.events.map(\.sequence) == [1, 2])
            let cancels = bench.backend.requests.filter { $0["operation"] == "cancel" }
            #expect(cancels.count == 1 && cancels.first?["attempt_id"] == second.backendAttemptID.uuidString.lowercased())
            #expect(answers.value.map(\.state) == [.blocked] && answers.value.first?.diagnostics == ["Draining"])
            #expect(bench.coordinator.snapshot().records.map(\.state) == [.released, .cancelled])
            // The Studio's next request for the withdrawn ticket is told plainly, and its sequence was left alone.
            let late = bench.ask(second, .poll(ticket: try #require(queued.ticket)))
            #expect(late.state == .refused && late.diagnostics == ["Reservation already finished"] && late.requestSequence == 2)
            // The failure finished as a failure.
            #expect(result.report.verdict == .testsFailed && result.report.fence == nil && result.report.cleanupConfirmed == true)

            // Not while its evidence is uncollected.
            let pending = drain.settle()
            #expect(pending.phase == .draining && pending.holds == [.evidencePending] && bench.serviceStops == 0)
            let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: ready.order)
            drain.collectionSettled(for: first.attempt, uploading: true)
            // The handoff is a hold even before the uploader journals .sending.
            #expect(drain.status.holds == [.receiptSending] && bench.serviceStops == 0)
            // Not while its receipt is on its way.
            let sending = Box<[DrainStatus]>([])
            let upload = ReceiptUploader(transport: NoticingTransport(studio) { sending.value.append(drain.settle()) }, evidenceRoot: bench.roots.evidence,
                                         ledger: bench.supervisor).upload(receipt)
            #expect(sending.value.map(\.holds) == [[.receiptSending]] && sending.value.map(\.phase) == [.draining] && bench.serviceStops == 0)
            #expect(upload.stage == .held && receipt.observation == .testsFailed && studio.receipts.count == 1)
            // Then, once.
            drain.uploadSettled(upload)
            let done = drain.status
            #expect(done.phase == .stopped && done.holds.isEmpty && bench.serviceStops == 1 && bench.service.state().stopping)
            #expect(done.events.map(\.kind) == [.drainRequested, .requestWithdrawn, .serviceStopped])
            #expect(drain.settle().phase == .stopped && bench.serviceStops == 1)
            // Nothing changes it afterwards in this service lifetime, and the stopping service takes nothing.
            #expect(!drain.resume() && !drain.pause() && !drain.stopAfterCurrentWork() && drain.status == done)
            #expect(WorkerControlsView.offered(done).isEmpty)
            let turned = bench.ask(third)
            #expect(turned.state == .refused && turned.diagnostics == ["Service is stopping"])
        }
        // Something starts the service again before it is removed. It knows what was asked of it.
        do {
            let bench = try Bench(root: root, lifetime: .init(journaled: true, restarted: true, clock: clock, queues: true))
            let drain = bench.drain, again = drain.status
            #expect(again.phase == .draining && again.recorded && again.holds.isEmpty && again.events.isEmpty && bench.supervisor.snapshot.admission == .draining)
            #expect(bench.ask(third, blockers: drain.blockers()).state == .blocked)
            let retry = Fixture.binding(4, run: 4)
            #expect(bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == .core(.admissionStopped))
            // The failure it reported is still the result, and still held.
            #expect(bench.supervisor.keptReceipts.map(\.stage) == [.held] && bench.supervisor.standing(of: first.attempt) == .completed)
            #expect(drain.settle().phase == .stopped && bench.serviceStops == 1 && journaled(root) == .draining)
        }
        // Only a resume takes work again, and it is written down.
        do {
            let bench = try Bench(root: root, lifetime: .init(journaled: true, restarted: true, clock: clock, queues: true))
            #expect(bench.drain.resume() && journaled(root) == nil && bench.drain.status.phase == .accepting && bench.drain.status.events.map(\.kind) == [.resumed])
            #expect(bench.ask(third, blockers: bench.drain.blockers()).state == .admitted && bench.serviceStops == 0)
        }
    }

    @Test func aDrainingServiceGivesBackOnlyWhatNoAttemptBeganAndOnlyOnTheLeaseBackendsWord() throws {
        let scratch = try Scratch()
        let first = Fixture.binding()
        // A reservation nothing used, whose simulator the backend finds shut down, and a waiting ticket.
        do {
            let bench = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true, idleSimulatorDown: true))
            #expect(bench.ask(first).state == .admitted && bench.ask(second).state == .waiting)
            #expect(bench.drain.stopAfterCurrentWork())
            let status = bench.drain.status
            #expect(status.phase == .stopped && status.events.map(\.kind) == [.drainRequested, .reservationReleased, .requestWithdrawn, .serviceStopped])
            #expect(status.events.map(\.attempt) == [nil, first.attempt, second.attempt, nil])
            #expect(bench.coordinator.snapshot().records.map(\.state) == [.released, .cancelled] && bench.simulator.stopped.isEmpty && bench.serviceStops == 1)
        }
        // The backend does not find the simulator shut down: the place stays held and the service stays up.
        do {
            let bench = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true))
            #expect(bench.ask(first).state == .admitted && bench.drain.stopAfterCurrentWork())
            let status = bench.drain.status
            #expect(status.phase == .draining && status.holds == [.placeHeld] && status.events.map(\.kind) == [.drainRequested])
            #expect(bench.coordinator.snapshot().records.map(\.state) == [.quarantined] && bench.simulator.stopped.isEmpty && bench.serviceStops == 0)
            // Once it is found shut down, looking again gives the place back and stops.
            let udid = try #require(UUID(uuidString: first.resource.localResourceID))
            #expect(bench.simulator.shutdown(udid, log: URL(fileURLWithPath: bench.root + "/stand-in-shutdown.log")))
            #expect(bench.drain.settle().phase == .stopped && bench.coordinator.snapshot().records.map(\.state) == [.released] && bench.serviceStops == 1)
        }
        // The backend answers a withdrawal with something else: the ticket is as it was.
        do {
            let bench = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true, idleSimulatorDown: true))
            #expect(bench.ask(first).state == .admitted && bench.ask(second).state == .waiting)
            // Only a waiting ticket can be withdrawn, and only one this service knows.
            #expect(bench.coordinator.withdraw(first) == .unknown && bench.coordinator.withdraw(third) == .unknown)
            bench.backend.answer { $0["operation"] == "cancel" ? ["state": "rejected", "reason": "operation does not match owned resource state"] : nil }
            #expect(bench.drain.stopAfterCurrentWork())
            let status = bench.drain.status
            #expect(status.phase == .draining && status.holds == [.requestWaiting] && status.events.map(\.kind) == [.drainRequested, .reservationReleased])
            #expect(bench.coordinator.snapshot().records.map(\.state) == [.released, .waiting] && bench.coordinator.snapshot().current && bench.serviceStops == 0)
            bench.backend.answer(nil)
            #expect(bench.drain.settle().phase == .stopped && bench.serviceStops == 1)
        }
        // The backend fails outright: nothing is assumed free, and the service does not stop.
        do {
            let bench = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true, idleSimulatorDown: true))
            #expect(bench.ask(first).state == .admitted && bench.ask(second).state == .waiting)
            bench.backend.fail()
            #expect(bench.drain.stopAfterCurrentWork())
            let status = bench.drain.status
            #expect(status.phase == .draining && status.holds == [.placeHeld, .requestWaiting, .admissionUnknown] && status.events.map(\.kind) == [.drainRequested])
            #expect(!bench.coordinator.snapshot().current && bench.serviceStops == 0 && bench.drain.settle().phase == .draining && bench.serviceStops == 0)
        }
    }

    // MARK: Stop current work

    private struct Stopped {
        let ready: Ready
        let result: PartitionResult
        /// The attempt's evidence as it was the moment before the stop was asked.
        let before: [String: String]
        let named: AttemptIdentity?
        let offered: [WorkerControl]
    }
    private func stopped(_ root: String, leaves: Bool) throws -> Stopped {
        let process = Fixture.recordedProcess
        let during = Box<(@Sendable () -> Void)?>(nil), stop = Box<(@Sendable () -> Bool)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.process = process
        script.during = { during.value?() }
        script.stop = { stop.value?() ?? true }
        let ready = try prepare(root, script: script)
        let bench = ready.bench, evidence = ready.evidence
        bench.processes.set(process, .running)
        bench.processes.stops(leaves)
        let before = Box<[String: String]>([:]), named = Box<AttemptIdentity?>(nil), offered = Box<[WorkerControl]>([])
        during.value = {
            before.value = tree(evidence)
            offered.value = WorkerControlsView.offered(bench.drain.status)
            named.value = bench.drain.stopCurrentWork()
        }
        stop.value = { bench.processes.stopGroup(process) }
        let result = try bench.executor.execute(ready.order)
        during.value = nil; stop.value = nil
        return Stopped(ready: ready, result: result, before: before.value, named: named.value, offered: offered.value)
    }

    @Test func stopCurrentWorkFencesTheAttemptAsInconclusiveKeepsItsEvidenceAndReleasesOnlyWhatIsConfirmed() throws {
        let scratch = try Scratch()
        // Nothing running: nothing is done, and nothing is said to have been.
        do {
            let idle = try Bench(root: try scratch.directory(), lifetime: .init(journaled: true, queues: true))
            #expect(idle.drain.stopCurrentWork() == nil && !idle.drain.perform(.stopCurrentWork) && idle.drain.status.events.isEmpty)
        }
        let stopped = try stopped(try scratch.directory(), leaves: true)
        let ready = stopped.ready, bench = ready.bench, attempt = ready.binding.attempt, report = stopped.result.report
        // Fenced in the operator's own name, inconclusive, and never a pass, though every test it ran passed.
        #expect(stopped.named == attempt && stopped.offered == [.pause, .stopAfterCurrentWork, .stopCurrentWork])
        #expect(report.stage == .finished && report.verdict == .unableToVerify && report.fence == .operatorStopped && report.doubts == [.authority])
        #expect(report.tests == Fixture.passing && report.cleanupConfirmed == true && bench.supervisor.fence(of: attempt) == .operatorStopped)
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(core.outcome == .infrastructureInconclusive && core.endReason == .invalidated && core.cleanup == .confirmed)
        #expect(bench.supervisor.complete(attempt, .succeeded) == .notActive && bench.drain.stopCurrentWork() == nil)
        // Only its own process group and the one simulator it reserved were asked to stop, and the place is back.
        #expect(bench.processes.stopRequests == [Fixture.recordedProcess] && bench.simulator.stopped == [ready.udid])
        #expect(bench.coordinator.snapshot().records.map(\.state) == [.released] && bench.supervisor.journaled.map(\.claim) == [.released])
        #expect(!bench.supervisor.report.quarantined && bench.cache.snapshot().pinned.isEmpty)
        // Everything it had left is byte for byte what it was. The simulator stop's own log is the one new file.
        let after = tree(ready.evidence)
        #expect(!stopped.before.isEmpty && stopped.before.allSatisfy { after[$0.key] == $0.value })
        #expect(Set(after.keys).subtracting(stopped.before.keys) == ["simulator-shutdown.log"])
        // Its receipt is collected and never offered.
        let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(stopped.result, order: ready.order)
        let studio = RecordedStudio()
        let upload = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(receipt)
        #expect(receipt.observation == .unableToVerify && upload.stage == .withheld && upload.refusal == "operatorStopped" && studio.opens == 0)
        #expect(tree(ready.evidence) == after)
        // It paused nothing: the next attempt of the same partition is admitted and may begin.
        let status = bench.drain.status
        #expect(status.phase == .accepting && status.activeAttempt == nil && journaled(bench.root) == nil && bench.serviceStops == 0)
        #expect(status.events.map(\.kind) == [.currentWorkStopped] && status.events.first?.attempt == attempt)
        let retry = Fixture.binding(2, generation: 2)
        #expect(bench.ask(retry, blockers: bench.drain.blockers()).state == .admitted)
        #expect(bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == nil)
    }

    @Test func aStoppedAttemptWhoseProcessWillNotLeaveKeepsItsPlaceAndKeepsTheServiceUp() throws {
        let scratch = try Scratch()
        let stopped = try stopped(try scratch.directory(), leaves: false)
        let ready = stopped.ready, bench = ready.bench, report = stopped.result.report
        #expect(report.fence == .operatorStopped && report.verdict == .unableToVerify && report.cleanupConfirmed == false)
        // Nothing was stopped that could not be confirmed, nothing released, nothing of its evidence touched.
        #expect(bench.simulator.stopped.isEmpty && bench.coordinator.snapshot().records.map(\.state) == [.admitted])
        #expect(bench.supervisor.journaled.map(\.claim) == [.held] && bench.supervisor.report.quarantined && tree(ready.evidence) == stopped.before)
        let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(stopped.result, order: ready.order)
        #expect(ReceiptUploader(transport: RecordedStudio(), evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(receipt).stage == .withheld)
        bench.drain.evidenceSettled(for: ready.binding.attempt)
        // A service asked to stop after that does not stop, and says what is in the way. It forces nothing.
        #expect(bench.drain.stopAfterCurrentWork())
        let held = bench.drain.status
        #expect(held.phase == .draining && held.holds == [.placeHeld] && bench.serviceStops == 0 && !bench.service.state().stopping)
        #expect(held.events.map(\.kind) == [.currentWorkStopped, .drainRequested])
        #expect(!bench.backend.requests.contains { $0["operation"] == "release" } && bench.processes.stopRequests.count == 1)
        // When the process is confirmed gone, the usual reconciliation gives the place back, and then it stops.
        bench.processes.stops(true)
        #expect(!bench.executor.reconcile().quarantined)
        #expect(bench.drain.settle().phase == .stopped && bench.serviceStops == 1 && bench.simulator.stopped == [ready.udid])
    }

    // MARK: What is written down, and what is refused

    @Test func aChangeThatTakesMoreWorkIsMadeOnlyOnceItIsWrittenDown() throws {
        let scratch = try Scratch()
        // A journal written before there was a pause has no such field, and reads as taking work.
        let older = try scratch.directory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(RecoveryRecord(controller: AdmissionFixture.controller))
        #expect(!String(decoding: bytes, as: UTF8.self).contains("admission"))
        #expect(FileManager.default.createFile(atPath: older + "/" + RecoveryJournal.fileName, contents: bytes, attributes: [.posixPermissions: 0o600]))
        do {
            let alone = try Alone(journal: older)
            #expect(alone.supervisor.journalState == .current && alone.supervisor.snapshot.admission == .accepting && alone.drain.status.phase == .accepting)
            #expect(alone.drain.status.recorded && alone.drain.blockers().isEmpty)
        }

        // With a journal: each request once, in order, and each on disk before it counts.
        let directory = try scratch.directory()
        func disk() -> AttemptAdmission? {
            FileManager.default.contents(atPath: directory + "/" + RecoveryJournal.fileName).flatMap { try? JSONDecoder().decode(RecoveryRecord.self, from: $0) }?.admission
        }
        do {
            let alone = try Alone(journal: directory)
            let drain = alone.drain
            #expect(drain.resume() && drain.status.events.isEmpty)
            #expect(drain.pause() && drain.pause() && drain.perform(.pause) && drain.status.events.map(\.kind) == [.paused] && disk() == .paused)
            #expect(drain.perform(.resume) && drain.resume() && drain.status.events.map(\.kind) == [.paused, .resumed] && disk() == nil)
            // A service that will not stop yet says so, and a pause calls the stop off without opening up.
            alone.agrees.value = false
            #expect(drain.perform(.stopAfterCurrentWork) && drain.status.phase == .draining && drain.status.holds == [.serviceBusy] && disk() == .draining)
            #expect(drain.stopAfterCurrentWork() && drain.status.events.map(\.kind) == [.paused, .resumed, .drainRequested] && alone.stops.count == 0)
            #expect(drain.pause() && drain.status.phase == .paused && drain.status.holds.isEmpty && disk() == .paused && drain.blockers() == ["Paused"])
            // The log keeps the latest sixty-four, numbered from the first.
            for _ in 0..<40 { #expect(drain.resume() && drain.pause()) }
            let events = drain.status.events
            #expect(events.count == DrainController.eventLimit && events.last?.sequence == 84 && events.first?.sequence == 21 && events.last?.kind == .paused)

            // The journal can no longer be written. Asking for less still counts; asking for more does not.
            #expect(chmod(directory, 0o500) == 0)
            defer { chmod(directory, 0o700) }
            #expect(!drain.resume())
            let refused = drain.status
            #expect(refused.phase == .paused && refused.journal == .unwritable && !refused.recorded && refused.events.last?.kind == .resumeRefused && disk() == .paused)
            #expect(drain.blockers() == ["Paused"] && alone.supervisor.begin(second.attempt, binding: second, manifestDigest: digest) == .journal)
            alone.agrees.value = true
            #expect(drain.stopAfterCurrentWork())
            let stopped = drain.status
            #expect(stopped.phase == .stopped && !stopped.recorded && alone.stops.count == 1 && disk() == .paused)
            #expect(!drain.pause() && !drain.resume() && !drain.perform(.stopAfterCurrentWork) && drain.status == stopped)
        }

        // A journal that cannot be read: nothing about it is assumed, less work is still allowed, and it is left alone.
        let unreadable = try scratch.directory()
        let junk = Data("not a journal".utf8)
        #expect(FileManager.default.createFile(atPath: unreadable + "/" + RecoveryJournal.fileName, contents: junk, attributes: [.posixPermissions: 0o600]))
        do {
            let alone = try Alone(journal: unreadable)
            #expect(alone.supervisor.journalState == .unreadable && alone.supervisor.setAdmission(.paused) == .unrecorded)
            #expect(alone.drain.status.phase == .paused && !alone.drain.status.recorded && alone.drain.status.journal == .unreadable)
            #expect(alone.supervisor.setAdmission(.accepting) == .refused && !alone.drain.resume() && alone.drain.status.phase == .paused)
            #expect(tree(unreadable)[RecoveryJournal.fileName] == EvidenceDigest.hex(junk))
        }

        // No journal at all, as in the fixtures that predate it: in force, and never called recorded.
        let unkept = try Alone(journal: nil)
        #expect(unkept.supervisor.setAdmission(.draining) == .recorded && unkept.supervisor.setAdmission(.accepting) == .recorded)
        #expect(unkept.drain.pause() && unkept.drain.status.phase == .paused && !unkept.drain.status.recorded && unkept.drain.status.journal == .none)

        // The service's own stop: only with nothing held, only once, and the menu's stop is refused after it.
        let exits = FixtureCounter()
        let service = ServiceSupervisor(processID: 7) { exits.add() }
        #expect(service.setActiveWork("held") && !service.stopDrained() && exits.count == 0 && !service.state().stopping)
        #expect(service.setActiveWork(nil) && service.stopDrained() && exits.count == 1 && service.state().stopping)
        #expect(!service.stopDrained() && exits.count == 1 && !service.setActiveWork("late"))
        let replied = Box<Bool?>(nil)
        service.stopIfIdle { replied.value = $0 }
        #expect(replied.value == false && exits.count == 1)
    }

    // MARK: What a person reads

    @Test @MainActor func controlLabelsCoverEveryLocaleAndFixturesRenderAndExport() async throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let heading = "Fixture — recorded pause and drain, no service or process stopped"
        let rows = ["Worker controls", "Current work", "No current work", "Not stopped yet", "Recorded — a restart keeps it", "Not recorded — a restart forgets it",
                    "Requests from this Mac", heading, FenceReason.operatorStopped.label, ExecutionRefusal.authority(.admissionStopped).label,
                    ReadinessBlocker.paused.label, ReadinessBlocker.draining.label]
        let labels = rows + WorkerControl.allCases.map(\.label) + WorkerControl.allCases.map(\.hint) + DrainPhase.allCases.map(\.label)
            + DrainHold.allCases.map(\.label) + DrainEvent.Kind.allCases.map(\.label)
        #expect(Set(labels).count == 39 && labels.count == 39)
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label, "\(language): \(label)") }
            }
            // Every control has its own name and its own explanation in every language.
            #expect(Set(WorkerControl.allCases.map { WorkerStrings.text($0.label, language) }).count == 4, "\(language)")
            #expect(Set(WorkerControl.allCases.map { WorkerStrings.text($0.hint, language) }).count == 4, "\(language)")
        }
        #expect(Set(WorkerControl.allCases.map(WorkerControlsView.symbol)).count == 4 && Set(DrainPhase.allCases.map(WorkerControlsView.symbol)).count == 4)
        #expect(Set(DrainEvent.Kind.allCases.map(WorkerControlsView.symbol)).count == 8)

        // A control is offered only where it can do something. Stopping current work is never implied.
        let attempt = Fixture.binding().attempt
        func status(_ phase: DrainPhase, working: Bool = false) -> DrainStatus {
            DrainStatus(admission: phase == .accepting ? .accepting : phase == .paused ? .paused : .draining, phase: phase, activeAttempt: working ? attempt : nil)
        }
        #expect(WorkerControlsView.offered(status(.accepting)) == [.pause, .stopAfterCurrentWork])
        #expect(WorkerControlsView.offered(status(.accepting, working: true)) == [.pause, .stopAfterCurrentWork, .stopCurrentWork])
        #expect(WorkerControlsView.offered(status(.paused, working: true)) == [.resume, .stopAfterCurrentWork, .stopCurrentWork])
        #expect(WorkerControlsView.offered(status(.draining)) == [.resume] && WorkerControlsView.offered(status(.stopped)).isEmpty)

        // What is said, in order, without drawing it.
        let busy = DrainStatus(admission: .draining, phase: .draining, journal: .current, recorded: true, activeAttempt: attempt, holds: [.attemptRunning, .placeHeld],
                               events: [.init(sequence: 1, kind: .drainRequested), .init(sequence: 2, kind: .requestWithdrawn, attempt: second.attempt)])
        #expect(WorkerControlsView.lines(busy, language: "en").map(\.text) == ["Stopping after current work", "Recorded — a restart keeps it",
            "Current work: " + attempt.partitionID + " · Attempt generation 1", "Not stopped yet", "Tests still running", "Simulator place not yet released"])
        #expect(WorkerControlsView.history(busy, language: "en").map(\.text) == ["Stop after current work requested", "Waiting request withdrawn"])
        #expect(WorkerControlsView.lines(DrainStatus(), language: "en").map(\.text) == ["Taking new work", "No current work"])
        #expect(WorkerControlsView.lines(status(.paused), language: "de").map(\.text) == ["Neue Arbeit pausiert", "Nicht aufgezeichnet – geht bei einem Neustart verloren", "Keine laufende Arbeit"])
        let quiet = try #require(NSBitmapImageRep(data: NativePairingCapture.render(WorkerControlsView(status: status(.stopped), language: "ja").frame(width: 440))))
        let full = try #require(NSBitmapImageRep(data: NativePairingCapture.render(WorkerControlsView(status: busy, language: "ja").frame(width: 440))))
        let offering = try #require(NSBitmapImageRep(data: NativePairingCapture.render(WorkerControlsView(status: status(.accepting, working: true), language: "es").frame(width: 440))))
        #expect(quiet.pixelsHigh > 40 && full.pixelsHigh > quiet.pixelsHigh && offering.pixelsHigh > quiet.pixelsHigh)

        // Every replay renders and every language renders, one of each at a time.
        #expect(DrainFixture.names == ["pause", "drain", "stop-current", "stop-held", "restart"] && DrainFixture.names.count == WorkerStrings.languages.count)
        var replays: [String: DrainFixture.Replay] = [:]
        for (index, (name, language)) in zip(DrainFixture.names, WorkerStrings.languages).enumerated() {
            let replay = try DrainFixture.run(name, scratch: root)
            replays[name] = replay
            let image = try #require(NSBitmapImageRep(data: NativeDrainCapture.png(replay: replay, language: language, dark: index % 2 == 1)))
            #expect(image.pixelsWide == 880 && image.pixelsHigh > 400)
            // A replay says what it is and carries no path on this Mac, and no backend token.
            let exported = String(decoding: try JSONEncoder().encode(replay), as: UTF8.self)
            #expect(!exported.contains(scratch.root) && !exported.contains("/Users/") && !exported.contains("/Volumes/") && !exported.contains("00000000-0000-0000-0000-000000000001"))
            #expect(replay.label == "recorded pause and drain with a stand-in lease, processes, service and Studio: nothing was stopped, run or sent")
            #expect(!replay.executionEnabled && !replay.xcodeInvoked && !replay.studioContacted && !replay.processSignalled && !replay.serviceStopped && replay.leftovers.isEmpty)
            await Task.yield()
        }
        let pause = try #require(replays["pause"]), drain = try #require(replays["drain"]), current = try #require(replays["stop-current"])
        let held = try #require(replays["stop-held"]), restart = try #require(replays["restart"])
        let kept = ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"]
        // An active attempt, pause, another request, finish, resume, and drain.
        #expect(pause.steps.map(\.name) == ["tests running", "pause new work", "another request arrives", "authorization renewed twice", "attempt finished",
                                            "evidence collected", "resume", "the request arrives again", "stop service after current work"])
        #expect(pause.steps.map(\.phase) == [.accepting, .paused, .paused, .paused, .paused, .paused, .accepting, .accepting, .stopped])
        #expect(pause.steps.map(\.working) == [true, true, true, true, false, false, false, false, false])
        #expect(pause.steps.compactMap(\.answer) == [.blocked, .admitted] && pause.steps[2].diagnostics == ["Paused"])
        #expect(pause.report.verdict == .testsPassed && pause.report.fence == nil && pause.uploads.map(\.stage) == [.held] && pause.studioReceipts.count == 1)
        #expect(pause.status.events.map(\.kind) == [.paused, .resumed, .drainRequested, .reservationReleased, .serviceStopped])
        #expect(pause.reservations == [.released, .released] && pause.serviceStopsAsked == 1 && pause.journaledAdmission == .draining && pause.stopRequests == 0)
        #expect(pause.attemptOutcome == .succeeded && pause.attemptEndReason == .reported && pause.attemptCleanup == .confirmed && pause.evidenceKept == kept)
        // A failure under a drain: the waiting ticket withdrawn, the failure collected, and only then the stop.
        #expect(drain.steps.map(\.name) == ["a second request waits for the simulator", "tests running", "stop service after current work", "another request arrives",
                                            "attempt finished", "looked whether the service can stop", "evidence collected", "looked again"])
        #expect(drain.steps.map(\.phase) == [.accepting, .accepting, .draining, .draining, .draining, .draining, .draining, .stopped])
        #expect(drain.steps.map(\.holds) == [[], [], [.attemptRunning, .placeHeld], [.attemptRunning, .placeHeld], [.evidencePending], [.evidencePending], [], []])
        #expect(drain.steps.compactMap(\.answer) == [.waiting, .blocked] && drain.steps[3].diagnostics == ["Draining"])
        #expect(drain.report.verdict == .testsFailed && drain.receipt?.observation == .testsFailed && drain.uploads.map(\.stage) == [.held])
        #expect(drain.status.events.map(\.kind) == [.drainRequested, .requestWithdrawn, .serviceStopped] && drain.reservations == [.released, .cancelled])
        #expect(drain.serviceStopsAsked == 1 && drain.journaledAdmission == .draining && drain.attemptOutcome == .testFailed)
        // Current work stopped: fenced, inconclusive, kept, withheld, and the Worker still taking work.
        #expect(current.report.fence == .operatorStopped && current.report.verdict == .unableToVerify && current.report.cleanupConfirmed == true)
        #expect(current.attemptOutcome == .infrastructureInconclusive && current.attemptEndReason == .invalidated && current.attemptCleanup == .confirmed)
        #expect(current.uploads.map(\.stage) == [.withheld] && current.uploads.map(\.refusal) == ["operatorStopped"] && current.studioOpens == 0)
        #expect(current.stopRequests == 1 && current.simulatorsStopped.count == 1 && current.evidenceKept == kept && current.recovery.receiptsWithheld == 1)
        #expect(current.status.phase == .accepting && current.status.events.map(\.kind) == [.currentWorkStopped] && current.reservations == [.released, .admitted])
        #expect(current.steps.compactMap(\.answer) == [.admitted] && current.serviceStopsAsked == 0 && current.journaledAdmission == nil)
        // The test process would not leave: nothing released, and the service asked to stop afterwards stays up.
        #expect(held.report.fence == .operatorStopped && held.report.cleanupConfirmed == false && held.stopRequests == 2 && held.simulatorsStopped.isEmpty)
        #expect(held.recovery.quarantined && held.recovery.attempts.map(\.claim) == [.held] && held.recovery.attempts.map(\.fence) == [.operatorStopped])
        #expect(held.status.phase == .draining && held.status.holds == [.placeHeld] && held.serviceStopsAsked == 0 && held.reservations == [.admitted])
        #expect(held.status.events.map(\.kind) == [.currentWorkStopped, .drainRequested] && held.uploads.map(\.stage) == [.withheld])
        // Started again after the stop: still stopping, still refusing, and it stops again.
        #expect(restart.steps.map(\.name).suffix(3) == ["service started again", "another request arrives", "looked whether the service can stop"])
        #expect(restart.steps.map(\.phase) == [.accepting, .draining, .draining, .draining, .draining, .draining, .stopped, .draining, .draining, .stopped])
        #expect(restart.steps.compactMap(\.answer) == [.blocked, .blocked] && restart.serviceStopsAsked == 2 && restart.journaledAdmission == .draining)
        #expect(restart.report.verdict == .testsPassed && restart.uploads.map(\.stage) == [.held] && restart.status.events.map(\.kind) == [.serviceStopped])
        #expect(restart.attemptOutcome == .succeeded && restart.attemptEndReason == .reported && restart.reservations.isEmpty && !restart.recovery.quarantined)

        let options = try WorkerOptions.parse(["--drain-fixture", "pause", "--drain-scratch", scratch.root])
        #expect(options.drainFixture == "pause" && options.drainScratch == scratch.root)
        for arguments in [["--drain-fixture", "live", "--drain-scratch", scratch.root], ["--drain-fixture", "drain"],
                          ["--drain-scratch", scratch.root], ["--drain-fixture", "drain", "--drain-scratch", "relative"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(arguments) }
        }
        try WorkerOptions.parse(["--drain-fixture", "drain", "--drain-scratch", scratch.root, "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--drain-fixture", "stop-held", "--drain-scratch", scratch.root, "--language", "fr", "--appearance", "dark", "--capture", "/dev/null"]).export()
        #expect(throws: (any Error).self) {
            try WorkerOptions.parse(["--drain-fixture", "drain", "--drain-scratch", scratch.root + "/missing", "--capture", "/dev/null"]).export()
        }
        #expect(throws: Fixture.Invalid.self) { try DrainFixture.run("live", scratch: root) }
        #expect(throws: Fixture.Invalid.self) { try DrainFixture.run("pause", scratch: URL(fileURLWithPath: scratch.root + "/missing")) }
        #expect(names(scratch.root).isEmpty)
    }
}
