import Foundation
import SignalboxCore

// Labelled replays of pause, drain and stop. App-only: not in the helper. Nothing here stops a service, a
// process or a simulator, and nothing here is evidence of a real host.

/// Replays of what someone at this Mac may ask, through the real drain owner, supervisor, journal, admission
/// coordinator, executor, collector, uploader and the service's own stop seam, with recorded stand-ins for
/// the adapter, the lease backend, this Mac's processes, the Studio and the moment the service would exit.
enum DrainFixture {
    static let names = ["pause", "drain", "stop-current", "stop-held", "restart"]

    struct Replay: Codable, Equatable, Sendable {
        /// One thing that happened, and how the Worker stood straight afterwards.
        struct Step: Codable, Equatable, Sendable {
            let name: String
            /// The answer to a simulator request made in this step, and the reasons given with it.
            var answer: AdmissionState?
            var diagnostics: [String] = []
            let phase: DrainPhase
            let holds: [DrainHold]
            /// Whether Core still held an attempt as current.
            let working: Bool
        }
        let fixture: String
        var label = "recorded pause and drain with a stand-in lease, processes, service and Studio: nothing was stopped, run or sent"
        var executionEnabled = false
        var xcodeInvoked = false
        var studioContacted = false
        var processSignalled = false
        var serviceStopped = false
        let steps: [Step]
        /// Pause and drain as the last service lifetime had them, with every request in order.
        let status: DrainStatus
        /// The first attempt as its own service lifetime read it.
        let report: ExecutionReport
        let receipt: EvidenceReceipt?
        let uploads: [UploadReport]
        let recovery: RecoveryReport
        /// Every reservation the last service lifetime knew of, in the order they were asked for.
        let reservations: [AdmissionState]
        let attemptOutcome: AttemptOutcome?
        let attemptEndReason: AttemptEndReason?
        let attemptCleanup: AttemptCleanup?
        let simulatorsStopped: [String]
        /// How many recorded processes the stand-in was asked to stop.
        let stopRequests: Int
        /// How many times the stand-in service was told to stop itself and agreed, over every lifetime.
        let serviceStopsAsked: Int
        /// What the recovery journal on disk said of new work afterwards. Nil is taking work.
        let journaledAdmission: AttemptAdmission?
        let studioReceipts: [String]
        let studioOpens: Int
        let evidenceKept: [String]
        /// Names left in the fixture's own scratch directory after it cleaned up. Always empty.
        let leftovers: [String]
    }

    /// Runs one named scenario beneath the caller's existing scratch directory and removes what it made.
    static func run(_ name: String, scratch: URL, observe: (@Sendable (String, DrainStatus) -> Void)? = nil) throws -> Replay {
        typealias Fixture = UnitExecutionFixture
        guard names.contains(name) else { throw Fixture.Invalid.name }
        guard scratch.path.hasPrefix("/"), let resolved = ArtifactTree.canonical(scratch.path), ArtifactTree.isOwnedDirectory(resolved)
        else { throw Fixture.Invalid.scratch }
        let root = resolved + "/drain-fixture-" + UUID().uuidString
        guard mkdir(root, 0o700) == 0 else { throw Fixture.Invalid.scratch }
        defer { ArtifactTree.remove(root) }
        let studio = RecordedStudio(), clock = FixtureClock(), process = Fixture.recordedProcess
        let package = try ArtifactPackageFixture.makePackage()
        let first = Fixture.binding(), second = Fixture.binding(2, run: 2), third = Fixture.binding(3, run: 3)
        let order = Fixture.order(package, first)
        let steps = StepLog(observe: observe)
        var result: PartitionResult?, receipt: EvidenceReceipt?, uploads: [UploadReport] = []
        var stopRequests = 0, serviceStops = 0, simulators: [String] = []
        // The first service lifetime. It is gone, with everything it held in memory, before a second begins.
        var last: Fixture.Bench? = try { () throws -> Fixture.Bench? in
            let hook = Hook()
            var script = RecordedUnitRunner.Script(tests: Fixture.passing)
            script.process = process
            script.during = { hook.during?() }
            script.stop = { hook.stop?() ?? true }
            if name == "drain" {
                // A failure, so the replay shows it is kept and collected before the service stops.
                script.tests = [Fixture.test("testAdmitsOneSimulator()"), Fixture.test("testKeepsItsTicket()", .failed), Fixture.test("testRefusesAForeignRelease()")]
                script.exitCode = 1
            }
            let bench = try Fixture.Bench(root: root, script: script, lifetime: .init(journaled: true, clock: clock, queues: true))
            guard try bench.admit(package) != nil, bench.ask(first).state == .admitted else { throw Fixture.Invalid.setup }
            bench.processes.set(process, .running)
            // The test process will not leave when it is asked to.
            if name == "stop-held" { bench.processes.stops(false) }
            if name == "drain" { steps.add("a second request waits for the simulator", bench, bench.ask(second)) }
            hook.stop = { bench.processes.stopGroup(process) }
            hook.during = {
                steps.add("tests running", bench)
                switch name {
                case "pause":
                    bench.drain.pause()
                    steps.add("pause new work", bench)
                    steps.add("another request arrives", bench, bench.ask(second, blockers: bench.drain.blockers()))
                    // The Studio goes on renewing the attempt it authorised, past its first ninety seconds.
                    for _ in 0..<2 { clock.advance(seconds: 60); bench.supervisor.renew(first.attempt) }
                    steps.add("authorization renewed twice", bench)
                case "drain", "restart":
                    bench.drain.stopAfterCurrentWork()
                    steps.add("stop service after current work", bench)
                    steps.add("another request arrives", bench, bench.ask(third, blockers: bench.drain.blockers()))
                default:
                    bench.drain.stopCurrentWork()
                    steps.add("stop current work", bench)
                }
            }
            result = try? bench.executor.execute(order)
            steps.add("attempt finished", bench)
            if name == "drain" || name == "restart" {
                bench.drain.settle()
                steps.add("looked whether the service can stop", bench)
            }
            if let result {
                let collected = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: order)
                receipt = collected
                uploads.append(ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(collected))
            }
            bench.executor.reconcile()
            bench.drain.evidenceSettled(for: first.attempt)
            steps.add("evidence collected", bench)
            switch name {
            case "pause":
                bench.drain.resume()
                steps.add("resume", bench)
                steps.add("the request arrives again", bench, bench.ask(second, blockers: bench.drain.blockers()))
                bench.drain.stopAfterCurrentWork()
                steps.add("stop service after current work", bench)
            case "drain", "restart":
                bench.drain.settle()
                steps.add("looked again", bench)
            case "stop-current":
                steps.add("the next attempt's request arrives", bench, bench.ask(Fixture.binding(2, generation: 2), blockers: bench.drain.blockers()))
            default:
                bench.drain.stopAfterCurrentWork()
                steps.add("stop service after current work", bench)
            }
            stopRequests = bench.processes.stopRequests.count; serviceStops = bench.serviceStops
            simulators = bench.simulator.stopped.map(\.uuidString)
            hook.clear()
            return name == "restart" ? nil : bench
        }()
        if name == "restart" {
            // Something starts the service again before anyone has removed it. It knows what was asked.
            let bench = try Fixture.Bench(root: root, lifetime: .init(journaled: true, restarted: true, clock: clock, queues: true))
            steps.add("service started again", bench)
            steps.add("another request arrives", bench, bench.ask(second, blockers: bench.drain.blockers()))
            bench.drain.settle()
            steps.add("looked whether the service can stop", bench)
            serviceStops += bench.serviceStops
            last = bench
        }
        guard let bench = last else { throw Fixture.Invalid.setup }
        let directory = bench.roots.evidence.appendingPathComponent(first.backendAttemptID.uuidString.lowercased())
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        let attempt = bench.executor.attempts.attempts.first { $0.assignment.identity == first.attempt }
        let status = bench.drain.status, recovery = bench.supervisor.report
        let reservations = bench.coordinator.snapshot().records.map(\.state)
        let journaled = (try? Data(contentsOf: URL(fileURLWithPath: root + "/journal/" + RecoveryJournal.fileName)))
            .flatMap { try? JSONDecoder().decode(RecoveryRecord.self, from: $0) }?.admission
        last = nil
        for owned in ["cache", "arena", "evidence", "journal"] { ArtifactTree.remove(root + "/" + owned) }
        return Replay(fixture: name, steps: steps.steps, status: status, report: result?.report ?? ExecutionReport(), receipt: receipt, uploads: uploads,
                      recovery: recovery, reservations: reservations, attemptOutcome: attempt?.outcome, attemptEndReason: attempt?.endReason,
                      attemptCleanup: attempt?.cleanup, simulatorsStopped: simulators, stopRequests: stopRequests, serviceStopsAsked: serviceStops,
                      journaledAdmission: journaled, studioReceipts: studio.receipts, studioOpens: studio.opens, evidenceKept: kept,
                      leftovers: ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted())
    }

    /// The steps of one replay, in order, some of them noted from inside the recorded run.
    private final class StepLog: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [Replay.Step] = []
        /// Told the name of each step and how pause and drain stood straight after it.
        private let observe: (@Sendable (String, DrainStatus) -> Void)?
        init(observe: (@Sendable (String, DrainStatus) -> Void)?) { self.observe = observe }
        var steps: [Replay.Step] { lock.lock(); defer { lock.unlock() }; return kept }
        func add(_ name: String, _ bench: UnitExecutionFixture.Bench, _ answer: AdmissionResponse? = nil) {
            let status = bench.drain.status
            let step = Replay.Step(name: name, answer: answer?.state, diagnostics: answer?.diagnostics ?? [], phase: status.phase, holds: status.holds,
                                   working: status.activeAttempt != nil)
            lock.lock(); kept.append(step); lock.unlock()
            observe?(name, status)
        }
    }

    /// What a replay does at two moments of the recorded run, set once the bench it acts on exists.
    private final class Hook: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: (during: (@Sendable () -> Void)?, stop: (@Sendable () -> Bool)?) = (nil, nil)
        var during: (@Sendable () -> Void)? {
            get { lock.lock(); defer { lock.unlock() }; return stored.during }
            set { lock.lock(); stored.during = newValue; lock.unlock() }
        }
        var stop: (@Sendable () -> Bool)? {
            get { lock.lock(); defer { lock.unlock() }; return stored.stop }
            set { lock.lock(); stored.stop = newValue; lock.unlock() }
        }
        func clear() { lock.lock(); stored = (nil, nil); lock.unlock() }
    }
}
