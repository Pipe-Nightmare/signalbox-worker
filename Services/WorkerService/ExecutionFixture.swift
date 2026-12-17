import Foundation
import SignalboxCore

// Labelled stand-ins for exercising the real executor without Xcode, a simulator or a lease on this Mac.
// App-only: not in the helper. Nothing here is evidence of a real unit run.

/// A recorded stand-in for the execution adapter. It asks the owner what the adapter asks, in the adapter's
/// order, leaves the records the adapter leaves in the attempt's own directories, and returns a recorded
/// result. It starts no process and runs no test.
final class RecordedUnitRunner: UnitRunning, @unchecked Sendable {
    enum Invalid: Error { case storage, claim, refused }
    struct Script: Sendable {
        /// The tests the extraction would have named, each with its outcome.
        var tests: [ResultTest] = []
        var exitCode = 0
        var parseState = ResultParseState.parsed
        /// False stands for a test process that never left.
        var processExited = true
        /// Stands for the adapter refusing before it starts anything.
        var refuses = false
        /// Runs while the stand-in is "running", after its records are written.
        var during: @Sendable () -> Void = {}
        /// Changes to what is left or returned, for showing what the owner does with a record it should not trust.
        var invocation: @Sendable (inout [String: Any]) -> Void = { _ in }
        var record: @Sendable (inout UnitRunRecord) -> Void = { _ in }
        /// The process the adapter would have started, told to the owner before the run.
        var process: OwnedProcessRecord?
        /// Stands for the adapter stopping its own process group once the owner says the attempt is no
        /// longer current. True when nothing is left of the group.
        var stop: @Sendable () -> Bool = { true }
    }
    private let lock = NSLock()
    private var script: Script
    private var seen: [UnitRunAuthorization] = []
    private var claimed: [Data] = []
    private var count = 0
    private var tell: (@Sendable (AttemptIdentity, OwnedProcessRecord) -> Void)?
    init(_ script: Script) { self.script = script }
    /// Where a started process is reported: the owner's supervisor, set by whoever composes the two.
    func reportProcesses(to tell: (@Sendable (AttemptIdentity, OwnedProcessRecord) -> Void)?) { lock.lock(); self.tell = tell; lock.unlock() }
    /// Every authorization the owner gave, in order, and every reservation reply.
    var authorizations: [UnitRunAuthorization] { lock.lock(); defer { lock.unlock() }; return seen }
    var claims: [Data] { lock.lock(); defer { lock.unlock() }; return claimed }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    private func note(_ authorization: UnitRunAuthorization) { lock.lock(); seen.append(authorization); lock.unlock() }
    /// What the next run will stand for. A run already under way keeps the script it started with.
    func rescript(_ script: Script) { lock.lock(); self.script = script; lock.unlock() }

    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity,
             roots: ExecutionRoots) throws -> UnitRunRecord {
        lock.lock(); count += 1; let script = script, tell = tell; lock.unlock()
        let first = try owner.currentExecution(for: binding)
        note(first)
        if script.refuses { throw Invalid.refused }
        let name = binding.backendAttemptID.uuidString.lowercased(), manifest = first.manifest
        let arena = roots.arena.appendingPathComponent(name), evidence = roots.evidence.appendingPathComponent(name)
        let raw = evidence.appendingPathComponent("test.xcresult")
        // Each attempt gets directories that did not exist before it.
        for directory in [arena, evidence] { guard mkdir(directory.path, 0o700) == 0 else { throw Invalid.storage } }
        var invocation: [String: Any] = [
            "xctestrun": arena.appendingPathComponent("Install/" + manifest.xctestrunPath).path,
            "simulator": binding.resource.localResourceID, "arena": arena.path, "result": raw.path,
            "configuration": manifest.configuration, "suites": manifest.partition.testIdentifiers
        ]
        script.invocation(&invocation)
        let selection: [String: Any] = ["manifestDigest": first.manifestDigest.sha256, "provenanceDigest": first.provenanceDigest.sha256,
                                        "partition": manifest.partition.identifier, "isolation": manifest.partition.bundlePaths]
        try JSONSerialization.data(withJSONObject: selection, options: [.sortedKeys]).write(to: evidence.appendingPathComponent("selection.json"), options: .withoutOverwriting)
        try JSONSerialization.data(withJSONObject: invocation, options: [.sortedKeys]).write(to: evidence.appendingPathComponent("invocation.json"), options: .withoutOverwriting)
        let claim = try owner.currentAdmission(for: binding)
        guard (try? LeaseReply.decode(claim))?.state == .granted else { throw Invalid.claim }
        lock.lock(); claimed.append(claim); lock.unlock()
        try Data("recorded invocation: no Xcode process was started\n".utf8).write(to: evidence.appendingPathComponent("test.log"), options: .withoutOverwriting)
        guard mkdir(raw.path, 0o700) == 0 else { throw Invalid.storage }
        try Data("recorded result placeholder, not an Xcode result bundle\n".utf8).write(to: raw.appendingPathComponent("recorded.txt"), options: .withoutOverwriting)
        if let process = script.process { tell?(binding.attempt, process) }
        script.during()
        // The adapter asks again while it runs. When the answer has changed it stops its own process group,
        // and only that, and then finishes as it would have: it does not throw the attempt away.
        var fenced = false, exited = script.processExited
        do { note(try owner.currentExecution(for: binding)) } catch { fenced = true; exited = script.stop() && script.processExited }
        let cleanup = (try? owner.finishExecution(for: binding, processExited: exited)) ?? false
        var code = script.exitCode
        // The adapter's own rule: only a failure survives lost authority, an unfinished process, cleanup or collection.
        if code != 1, fenced || !exited || !cleanup || script.parseState != .parsed || script.tests.isEmpty { code = 2 }
        let receipt = ResultReceipt(attempt: binding.attempt, owner: localOwner, manifestDigest: first.manifestDigest,
                                    candidateTree: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
                                    environment: manifest.environment, parseState: script.parseState,
                                    bundlePaths: Set(script.tests.map(\.identity.bundlePath)).sorted(), tests: script.tests)
        var record = UnitRunRecord(resultDirectory: evidence, receipt: receipt, exitCode: code, cleanupConfirmed: cleanup && exited,
                                   manifestDigest: first.manifestDigest, provenanceDigest: first.provenanceDigest,
                                   isolation: manifest.partition.bundlePaths)
        script.record(&record)
        return record
    }
}

/// Records which simulators the owner asked to stop. It touches none.
final class RecordedSimulator: OwnedSimulatorStopping, @unchecked Sendable {
    private let lock = NSLock()
    private var asked: [UUID] = []
    var stopped: [UUID] { lock.lock(); defer { lock.unlock() }; return asked }
    func shutdown(_ udid: UUID, log: URL) -> Bool {
        lock.lock(); asked.append(udid); lock.unlock()
        try? Data("recorded stop: no simulator was touched\n".utf8).write(to: log, options: .withoutOverwriting)
        return true
    }
}

/// A stand-in for what this Mac says about recorded processes. It looks at none and signals none: it answers
/// from what a caller told it, and counts what it was asked to stop.
final class RecordedProcesses: OwnedProcessInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var states: [OwnedProcessRecord: OwnedProcessState] = [:]
    private var stoppable = true
    private var asked: [OwnedProcessRecord] = []
    /// Every process it was asked to stop, in order.
    var stopRequests: [OwnedProcessRecord] { lock.lock(); defer { lock.unlock() }; return asked }
    func set(_ process: OwnedProcessRecord, _ state: OwnedProcessState) { lock.lock(); states[process] = state; lock.unlock() }
    /// False stands for a group that will not leave.
    func stops(_ value: Bool) { lock.lock(); stoppable = value; lock.unlock() }
    func state(_ process: OwnedProcessRecord) -> OwnedProcessState { lock.lock(); defer { lock.unlock() }; return states[process] ?? .gone }
    func groupEmpty(_ process: OwnedProcessRecord) -> Bool { state(process) == .gone }
    func stopGroup(_ process: OwnedProcessRecord) -> Bool {
        lock.lock(); defer { lock.unlock() }
        asked.append(process)
        guard states[process] == .running, stoppable else { return (states[process] ?? .gone) == .gone }
        states[process] = .gone
        return true
    }
}

/// Counts how often something a fixture stands in for was asked to happen.
final class FixtureCounter: @unchecked Sendable {
    private let lock = NSLock(); private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    func add() { lock.lock(); value += 1; lock.unlock() }
}

/// A one-place stand-in for the lease backend in its reply schema. It frees its place only for a simulator
/// the owner asked to stop. Synthetic: the recorded admission transcripts are the evidence for the pinned backend.
final class FixtureLeaseBackend: LeaseBackend, @unchecked Sendable {
    var identity: LeaseBackendIdentity {
        lock.lock(); defer { lock.unlock() }
        return LeaseBackendIdentity(machine_id: "fixture-host", execution_uid: 501, process_id: pid)
    }
    private var pid: Int32 = 4242
    private var restarts = false, replaceable = false
    private let isDown: @Sendable (String) -> Bool
    private let lock = NSLock()
    private var tokens: [String: String] = [:], udids: [String: String] = [:], holder: String?, sent: [[String: String]] = [], closes = 0
    private var failing = false, failure = AdmissionFailure.unavailable
    private var replacement: (@Sendable ([String: String]) -> [String: Any]?)?
    private let stale: Bool
    private let queues: Bool
    private var waiting: [String] = [], orders: [String: Int] = [:]
    /// `stale` stands for a backend that still holds a reservation made by an earlier run of the service.
    /// The pinned backend then answers every request as blocked and lets nobody else release it.
    /// `queues` makes a request for a taken place wait in order with a ticket, as the pinned backend does,
    /// and lets a waiting one be cancelled. Without it a second request is simply rejected.
    init(isDown: @escaping @Sendable (String) -> Bool, stale: Bool = false, queues: Bool = false) {
        self.isDown = isDown; self.stale = stale; self.queues = queues
    }
    var requests: [[String: String]] { lock.lock(); defer { lock.unlock() }; return sent }
    var closed: Int { lock.lock(); defer { lock.unlock() }; return closes }
    /// Makes every later exchange fail, or answers some requests with a caller's reply instead.
    func fail() { lock.lock(); failing = true; lock.unlock() }
    /// Stands for a backend process that fails its next exchanges and, once the owner closes it, is replaced by
    /// a new process (another number) that answers again and can reconcile the grant the failed one gave.
    /// `failure` is how each exchange fails: `.timeout` stands for a backend that stopped answering, as the
    /// real child reports one that outlives its 30 s limit.
    func failUntilReplaced(_ failure: AdmissionFailure = .unavailable) {
        lock.lock(); failing = true; restarts = true; replaceable = true; self.failure = failure; lock.unlock()
    }
    func answer(_ replacement: (@Sendable ([String: String]) -> [String: Any]?)?) { lock.lock(); self.replacement = replacement; lock.unlock() }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        // A reconcile request also carries the prior owner and a flag; only a replaceable backend reads one, and
        // only its string fields. Any other stand-in refuses it unread, as it always has.
        guard let object = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw AdmissionFailure.invalid }
        let request = object.compactMapValues { $0 as? String }
        guard let attempt = request["attempt_id"], let operation = request["operation"],
              (replaceable && operation == "reconcile") || request.count == object.count else { throw AdmissionFailure.invalid }
        sent.append(request)
        if failing { throw failure }
        var reply = replacement?(request) ?? model(operation, attempt, request["udid"])
        reply["schema_version"] = 1; reply["kind"] = "worker_admission"; reply["api_version"] = 1
        if reply["state"] as? String != "rejected", reply["owner"] == nil {
            reply["owner"] = ["machine_id": "fixture-host", "execution_uid": 501, "boot_session_id": "fixture-boot",
                              "pid": pid, "process_start": "fixture-start-\(pid)"]
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
    private func model(_ operation: String, _ attempt: String, _ udid: String?) -> [String: Any] {
        if stale { return ["state": "blocked", "blockers": ["foreign or stale Worker ownership requires lifecycle reconciliation"]] }
        if operation == "acquire", let udid {
            if tokens[attempt] == nil { tokens[attempt] = String(format: "00000000-0000-0000-0000-%012x", tokens.count + 1); udids[attempt] = udid }
            if holder == nil, waiting.isEmpty { holder = attempt }
            else if queues, holder != attempt, orders[attempt] == nil { orders[attempt] = orders.count + 1; waiting.append(attempt) }
        }
        guard let token = tokens[attempt], let known = udids[attempt] else { return ["state": "rejected", "reason": "attempt not found"] }
        switch operation {
        case "acquire", "poll":
            // The free place goes to whoever has waited longest, and only when that one asks.
            if holder == nil, waiting.first == attempt { waiting.removeFirst(); holder = attempt }
            if holder == attempt { return ["state": "granted", "token": token, "udid": known] }
            if let index = waiting.firstIndex(of: attempt), let order = orders[attempt] {
                return ["state": "queued", "token": token, "udid": known, "order": order, "position": index + 1]
            }
            return ["state": "rejected", "reason": "place taken"]
        case "cancel":
            guard let index = waiting.firstIndex(of: attempt) else { return ["state": "rejected", "reason": "operation does not match owned resource state"] }
            waiting.remove(at: index)
            return ["state": "cancelled", "token": token, "udid": known]
        case "release":
            guard isDown(known) else { return ["state": "quarantined", "token": token, "udid": known, "blockers": ["owned simulator shutdown not confirmed"]] }
            if holder == attempt { holder = nil }
            return ["state": "released", "token": token, "udid": known]
        case "reconcile":
            // Only a replacement may answer for the grant its failed predecessor gave, once the simulator is down.
            guard pid != 4242, holder == attempt, isDown(known) else { return ["state": "blocked", "blockers": ["shutdown or remaining lease state unconfirmed"]] }
            holder = nil
            return ["state": "reconciled", "udid": known]
        default: return ["state": "rejected", "reason": "unsupported in this fixture"]
        }
    }
    func close() {
        lock.lock(); closes += 1
        if restarts { restarts = false; failing = false; pid += 1 }
        lock.unlock()
    }
}

/// A clock a caller moves by hand.
final class FixtureClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock(); private var value: UInt64
    init(_ nanoseconds: UInt64 = 1_000_000_000) { value = nanoseconds }
    func nowNanoseconds() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    func advance(seconds: UInt64) { lock.lock(); value += seconds * 1_000_000_000; lock.unlock() }
    /// Stands for a clock that cannot be trusted: it goes back.
    func rewind(seconds: UInt64) { lock.lock(); value -= min(value, seconds * 1_000_000_000); lock.unlock() }
}

/// Replays of one order through the real cache, receiver, coordinator and executor, with the recorded runner
/// in the adapter's place. They prove no Xcode run, host, relocation, gate or acceptance.
enum UnitExecutionFixture {
    enum Invalid: Error { case name, scratch, setup }
    static let names = ["passed", "failed", "inconclusive", "held", "refused"]
    static let localOwner = QualifiedProcessIdentity(machine: AdmissionFixture.source.machine, bootGeneration: AdmissionFixture.identifier(0xB007_0000, 1),
                                                     processID: 4242, startNanoseconds: 1)
    /// The same service after it was stopped and started again on the same boot: another process.
    static let restartedOwner = QualifiedProcessIdentity(machine: AdmissionFixture.source.machine, bootGeneration: AdmissionFixture.identifier(0xB007_0000, 1),
                                                         processID: 4343, startNanoseconds: 2)
    /// A process number no stand-in ever looks up on this Mac.
    static let recordedProcess = OwnedProcessRecord(processID: 5151, startMicroseconds: 7)
    static func test(_ name: String, _ outcome: ResultTestOutcome = .passed, bundle: String = "Fixture.app") -> ResultTest {
        .init(identity: .init(bundlePath: bundle, testIdentifier: "FixtureTests/" + name), outcome: outcome)
    }
    static let passing = [test("testAdmitsOneSimulator()"), test("testKeepsItsTicket()"), test("testRefusesAForeignRelease()"),
                          test("testNeedsABootedDevice()", .skipped)]
    static func binding(_ number: Int = 1, generation: UInt64 = 1, partition: String = ArtifactPackageFixture.partition.identifier,
                        controller: ControllerIdentity = AdmissionFixture.controller, run: Int = 1) -> AdmissionBinding {
        .init(attempt: .init(run: .init(controller: controller, runID: AdmissionFixture.identifier(0xA700_0000, run)), partitionID: partition, generation: generation),
              backendAttemptID: AdmissionFixture.identifier(0xB700_0000, number),
              resource: .init(machine: AdmissionFixture.source.machine, poolKind: "simulator", localResourceID: AdmissionFixture.identifier(0x51D0_0000, 1).uuidString))
    }
    /// The order a controller would send for a reserved attempt and the package it was admitted from.
    static func order(_ package: ArtifactPackageFixture.Package, _ binding: AdmissionBinding) -> PartitionOrder {
        let attempt = binding.attempt
        return PartitionOrder(command: .init(attempt: .init(run: attempt.run, partitionID: attempt.partitionID, generation: attempt.generation),
                                             artifactID: package.offer.manifestDigest.sha256),
                              envelope: RunEnvelope(identity: attempt.run, repository: .init(key: "fixture-repository"), candidateTree: package.manifest.candidateTree,
                                                    plan: package.manifest.plan, configuration: package.manifest.configuration,
                                                    partitionID: attempt.partitionID, attemptGeneration: attempt.generation),
                              offer: package.offer)
    }

    /// Everything one attempt needs, built beneath an owned directory the caller removes: the real cache and
    /// receiver, the real coordinator over the fixture backend, and the real executor over the recorded runner.
    final class Bench: @unchecked Sendable {
        let root: String
        let cache: ArtifactCache
        let simulator = RecordedSimulator()
        let backend: FixtureLeaseBackend
        let coordinator: AdmissionCoordinator
        let runner: RecordedUnitRunner
        let clock: FixtureClock
        let roots: ExecutionRoots
        /// What the stand-in says of recorded processes, unless a caller supplied the real inspector.
        let processes = RecordedProcesses()
        let executor: PartitionExecutor
        var supervisor: AuthoritySupervisor { executor.supervisor }
        /// The real owner of the service's own stop, with a count where the service would exit.
        let service: ServiceSupervisor
        /// The real owner of pause, drain and stop, over this bench's supervisor, coordinator and service.
        let drain: DrainController
        private let stops = FixtureCounter()
        /// How many times the service was told to stop itself and agreed.
        var serviceStops: Int { stops.count }
        private let observed: @Sendable () -> WorkerCapabilities?
        private var sequences: [UUID: UInt64] = [:]
        /// How a bench stands for the service: whether it keeps a recovery journal beneath its root, and
        /// whether it is the service started again over what an earlier bench left there.
        struct Lifetime {
            var journaled = false
            var restarted = false
            /// The lease backend still holds an earlier run's reservation.
            var staleLease = false
            var clock = FixtureClock()
            var controller = AdmissionFixture.controller
            var inspector: (any OwnedProcessInspecting)?
            var attemptLimit = RecoveryJournal.attemptLimit
            /// The lease backend queues a request for a taken place instead of rejecting it.
            var queues = false
            /// Stands for a simulator nothing ever booted: the lease backend finds it shut down without
            /// anyone being asked to stop it.
            var idleSimulatorDown = false
        }
        /// `root` must be a canonical, existing, private directory. A restarted bench needs the earlier
        /// bench on the same root to be gone first: the cache and the journal each have one owner.
        init(root: String, script: RecordedUnitRunner.Script = .init(tests: passing),
             capabilities: @escaping @Sendable () -> WorkerCapabilities? = { ArtifactPackageFixture.capabilities },
             roots: ExecutionRoots? = nil, lifetime: Lifetime = Lifetime()) throws {
            self.root = root; observed = capabilities; clock = lifetime.clock
            cache = try ArtifactCache(root: URL(fileURLWithPath: root + "/cache", isDirectory: true), now: { 0 })
            let chosen = roots ?? ExecutionRoots(arena: URL(fileURLWithPath: root + "/arena", isDirectory: true),
                                                 evidence: URL(fileURLWithPath: root + "/evidence", isDirectory: true))
            if roots == nil, !lifetime.restarted { for directory in [chosen.arena, chosen.evidence] { guard mkdir(directory.path, 0o700) == 0 else { throw Invalid.setup } } }
            self.roots = chosen
            let simulator = simulator, idle = lifetime.idleSimulatorDown
            let backend = FixtureLeaseBackend(isDown: { udid in idle || simulator.stopped.contains { $0.uuidString == udid } }, stale: lifetime.staleLease,
                                              queues: lifetime.queues)
            self.backend = backend
            let counted = stops
            let service = ServiceSupervisor(processID: 4242) { counted.add() }
            self.service = service
            // Any ticket or reservation is work the service holds, exactly as the service composes it.
            coordinator = AdmissionCoordinator(source: AdmissionFixture.source, generation: AdmissionFixture.generation, open: { backend },
                                               holdService: { service.setActiveWork($0) })
            runner = RecordedUnitRunner(script)
            let owner = lifetime.restarted ? restartedOwner : localOwner
            var supervisor: AuthoritySupervisor?
            let recorded = processes
            if lifetime.journaled {
                let directory = root + "/journal"
                if !lifetime.restarted { guard mkdir(directory, 0o700) == 0 else { throw Invalid.setup } }
                supervisor = try AuthoritySupervisor(controller: lifetime.controller, clock: clock, localOwner: owner,
                                                     journal: RecoveryJournal(directory: URL(fileURLWithPath: directory, isDirectory: true), attemptLimit: lifetime.attemptLimit),
                                                     processes: lifetime.inspector ?? recorded)
            }
            executor = try PartitionExecutor(cache: cache, admission: coordinator, runner: runner, simulator: simulator, capabilities: capabilities,
                                             clock: clock, controller: lifetime.controller, localOwner: owner, roots: chosen, supervisor: supervisor)
            let taken = executor.supervisor
            runner.reportProcesses { attempt, process in taken.note(process, for: attempt) }
            drain = DrainController(supervisor: taken, admission: coordinator, stopService: { service.stopDrained() })
        }
        /// Copies the journal as it stands now, so a later bench can stand for the service stopped at this moment.
        func keepJournalAsNow() throws {
            let from = root + "/journal", to = root + "/journal-at-stop"
            guard mkdir(to, 0o700) == 0 else { throw Invalid.setup }
            for name in (try FileManager.default.contentsOfDirectory(atPath: from)) where name.hasSuffix(".json") && !name.hasPrefix(".") {
                try FileManager.default.copyItem(atPath: from + "/" + name, toPath: to + "/" + name)
            }
        }
        /// Puts the journal kept by `keepJournalAsNow` in the journal's place. Only once the bench that wrote it is gone.
        static func restoreKeptJournal(root: String) throws {
            ArtifactTree.remove(root + "/journal")
            guard rename(root + "/journal-at-stop", root + "/journal") == 0 else { throw Invalid.setup }
        }
        /// Sends the synthetic package through the real receiver.
        @discardableResult func admit(_ package: ArtifactPackageFixture.Package) throws -> ArtifactAdmission? {
            let observed = observed
            return try ArtifactPackageFixture.send(package, to: ArtifactReceiver(cache: cache, capabilities: observed))
        }
        /// One controller admission request for a binding, with the sequence a controller would keep.
        /// `blockers` are the service's own reasons for refusing new requests now, as its composition gathers them.
        @discardableResult func ask(_ binding: AdmissionBinding, _ action: AdmissionAction? = nil, blockers: [String] = []) -> AdmissionResponse {
            sequences[binding.backendAttemptID, default: 0] += 1
            return coordinator.handle(.init(binding: binding, sequence: sequences[binding.backendAttemptID]!, action: action ?? .acquire(label: "Fixture unit partition")),
                                      requestID: UUID(), origin: .controller, blockers: blockers)
        }
    }

    struct Replay: Codable, Equatable, Sendable {
        let fixture: String
        var label = "recorded invocation, not an Xcode run"
        var executionEnabled = false
        var xcodeInvoked = false
        let report: ExecutionReport
        /// The invocation record the run left, with this Mac's storage roots replaced by their names.
        let invocation: [String: String]
        /// What the attempt's own evidence directory held afterwards.
        let evidence: [String]
        /// The reservation as the service's journal had it afterwards.
        let reservation: AdmissionState?
        let simulatorsStopped: [String]
        let cachePinned: Int
        /// Core's record of the attempt afterwards.
        let attemptOutcome: AttemptOutcome?
        let attemptCleanup: AttemptCleanup?
        /// Names left in the fixture's own scratch directory after it cleaned up. Always empty.
        let leftovers: [String]
    }

    /// Runs one named scenario beneath the caller's existing scratch directory and removes what it made.
    static func run(_ name: String, scratch: URL) throws -> Replay {
        guard names.contains(name) else { throw Invalid.name }
        guard scratch.path.hasPrefix("/"), let resolved = ArtifactTree.canonical(scratch.path), ArtifactTree.isOwnedDirectory(resolved)
        else { throw Invalid.scratch }
        let root = resolved + "/execution-fixture-" + UUID().uuidString
        guard mkdir(root, 0o700) == 0 else { throw Invalid.scratch }
        defer { ArtifactTree.remove(root) }
        var script = RecordedUnitRunner.Script(tests: passing)
        var package = try ArtifactPackageFixture.makePackage()
        var capabilities = ArtifactPackageFixture.capabilities
        switch name {
        case "failed":
            script.tests = [test("testAdmitsOneSimulator()"), test("testKeepsItsTicket()", .failed), test("testRefusesAForeignRelease()")]
            script.exitCode = 1
        case "inconclusive": script.tests = []
        case "held": script.processExited = false
        case "refused":
            // A simulator UI job, admitted here only because this fixture's Worker claims the work kind.
            let partition = ArtifactPackageFixture.partition
            package = try ArtifactPackageFixture.makePackage(partition: .init(identifier: partition.identifier, kind: .simulatorUI,
                bundlePaths: partition.bundlePaths, testIdentifiers: [], isResidual: true))
            let base = capabilities
            capabilities = WorkerCapabilities(architecture: base.architecture, operatingSystemVersion: base.operatingSystemVersion,
                operatingSystemBuild: base.operatingSystemBuild, xcodeVersion: base.xcodeVersion, xcodeBuild: base.xcodeBuild,
                simulators: base.simulators, verifierVersion: base.verifierVersion, protocolVersion: base.protocolVersion,
                availableStorageBytes: base.availableStorageBytes, capacities: base.capacities, allowedWorkKinds: [.simulatorUnit, .simulatorUI])
        default: break
        }
        let observed = capabilities
        let bench = try Bench(root: root, script: script, capabilities: { observed })
        let binding = binding()
        guard try bench.admit(package) != nil, bench.ask(binding).state == .admitted else { throw Invalid.setup }
        _ = try? bench.executor.execute(order(package, binding))
        let directory = bench.roots.evidence.appendingPathComponent(binding.backendAttemptID.uuidString.lowercased())
        var invocation: [String: String] = [:]
        if let bytes = try? Data(contentsOf: directory.appendingPathComponent("invocation.json")),
           let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any] {
            invocation = fields.compactMapValues { $0 as? String }.mapValues { value in
                ["cache", "arena", "evidence"].reduce(value) { $0.replacingOccurrences(of: root + "/" + $1, with: "<" + $1 + ">") }
            }
            if let suites = fields["suites"] as? [String] { invocation["suites"] = String(describing: suites) }
        }
        let evidence = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        let attempt = bench.executor.attempts.attempts.first { $0.assignment.identity == binding.attempt }
        let report = bench.executor.status, pinned = bench.cache.snapshot().pinned.count
        let reservation = bench.coordinator.snapshot().records.first { $0.binding == binding }?.state
        for owned in ["cache", "arena", "evidence"] { ArtifactTree.remove(root + "/" + owned) }
        return Replay(fixture: name, report: report, invocation: invocation, evidence: evidence, reservation: reservation,
                      simulatorsStopped: bench.simulator.stopped.map(\.uuidString), cachePinned: pinned,
                      attemptOutcome: attempt?.outcome, attemptCleanup: attempt?.cleanup,
                      leftovers: ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted())
    }
}

/// A recorded stand-in for the Studio's receipt endpoint. It keeps what it is sent in memory, checks every
/// item against the receipt before it keeps one, and never replaces a receipt it holds. It reads no test
/// result, evaluates no gate and contacts no Studio.
final class RecordedStudio: ItemReceiptTransport, @unchecked Sendable {
    enum Dropped: Error { case connection, order }
    private struct Offer {
        let header: Data
        var whole: [String: Data] = [:], partial: [String: Data] = [:]
        var committed = false
    }
    private let lock = NSLock()
    private var offers: [String: Offer] = [:]
    private var kept: [String] = []
    private var piecesLeft: Int?
    private var opened = 0, pieces = 0
    private var standing = AggregateStanding(gate: .pending, landing: .pending, acceptance: .pending)

    /// The receipts it keeps, oldest first, by reference.
    var receipts: [String] { lock.lock(); defer { lock.unlock() }; return kept }
    var opens: Int { lock.lock(); defer { lock.unlock() }; return opened }
    /// Every piece that arrived, over every receipt.
    var sends: Int { lock.lock(); defer { lock.unlock() }; return pieces }
    func header(_ reference: String) -> Data? { lock.lock(); defer { lock.unlock() }; return offers[reference]?.header }
    /// The items it holds whole for one receipt, by hash.
    func items(_ reference: String) -> [String: Data] { lock.lock(); defer { lock.unlock() }; return offers[reference]?.whole ?? [:] }
    /// Lets that many more pieces through and then fails every call. Nil restores the connection.
    func drop(after count: Int?) { lock.lock(); piecesLeft = count; lock.unlock() }
    /// What it will say about the whole gate for a receipt it keeps. A stand-in's word, not a Studio's.
    func say(_ standing: AggregateStanding) { lock.lock(); self.standing = standing; lock.unlock() }

    func open(reference: String, header: Data) throws -> ReceiptHolding {
        lock.lock(); defer { lock.unlock() }
        guard piecesLeft != 0 else { throw Dropped.connection }
        opened += 1
        if offers[reference] == nil { offers[reference] = Offer(header: header) }
        let offer = offers[reference]!
        return ReceiptHolding(items: Set(offer.whole.keys), committed: offer.committed, standing: offer.committed ? standing : AggregateStanding())
    }

    func send(_ chunk: ReceiptChunk) throws {
        lock.lock(); defer { lock.unlock() }
        guard piecesLeft != 0 else { throw Dropped.connection }
        if let left = piecesLeft { piecesLeft = left - 1 }
        guard var offer = offers[chunk.reference] else { throw Dropped.order }
        // A piece continues the item where it stopped, or starts it again from nothing.
        var bytes = chunk.offset == 0 ? Data() : offer.partial[chunk.item] ?? Data()
        guard bytes.count == chunk.offset else { throw Dropped.order }
        bytes.append(chunk.bytes)
        pieces += 1
        offer.partial[chunk.item] = chunk.last ? nil : bytes
        // Only bytes that hash to the item's own name are held as that item.
        if chunk.last, EvidenceDigest.hex(bytes) == chunk.item { offer.whole[chunk.item] = bytes }
        offers[chunk.reference] = offer
    }

    func commit(reference: String) throws -> ReceiptAnswer {
        lock.lock(); defer { lock.unlock() }
        guard piecesLeft != 0 else { throw Dropped.connection }
        guard var offer = offers[reference] else { throw Dropped.order }
        guard EvidenceReceipt.reference(offer.header) == reference,
              let receipt = try? JSONDecoder().decode(EvidenceReceipt.self, from: offer.header) else { return .refused("receiptUnreadable") }
        guard receipt.items.allSatisfy({ offer.whole[$0.sha256]?.count == $0.bytes }) else { return .refused("evidenceIncomplete") }
        if !offer.committed {
            offer.committed = true
            offers[reference] = offer
            kept.append(reference)
        }
        return .held(standing)
    }
}

/// Replays of one order through the real executor, collector and uploader, with the recorded runner in the
/// adapter's place and the recorded stand-in in the Studio's. They prove no Xcode run, no upload to a real
/// Studio, and no gate, landing or acceptance.
enum ReceiptFixture {
    static let names = ["delivered", "failed", "zero-tests", "interrupted", "repeated"]

    struct Replay: Codable, Equatable, Sendable {
        let fixture: String
        var label = "recorded invocation and a stand-in Studio, not an Xcode run or a real upload"
        var executionEnabled = false
        var xcodeInvoked = false
        var studioContacted = false
        let report: ExecutionReport
        let receipt: EvidenceReceipt
        /// Every upload try, in order.
        let uploads: [UploadReport]
        /// What the stand-in kept afterwards: receipts by reference, and how many items of this one it holds whole.
        let studioReceipts: [String]
        let studioItems: Int
        /// What the attempt's own evidence directory still held after the last try.
        let evidenceKept: [String]
        /// Names left in the fixture's own scratch directory after it cleaned up. Always empty.
        let leftovers: [String]
        var upload: UploadReport { uploads.last ?? UploadReport() }
    }

    /// Runs one named scenario beneath the caller's existing scratch directory and removes what it made.
    static func run(_ name: String, scratch: URL) throws -> Replay {
        guard names.contains(name) else { throw UnitExecutionFixture.Invalid.name }
        guard scratch.path.hasPrefix("/"), let resolved = ArtifactTree.canonical(scratch.path), ArtifactTree.isOwnedDirectory(resolved)
        else { throw UnitExecutionFixture.Invalid.scratch }
        let root = resolved + "/receipt-fixture-" + UUID().uuidString
        guard mkdir(root, 0o700) == 0 else { throw UnitExecutionFixture.Invalid.scratch }
        defer { ArtifactTree.remove(root) }
        var script = RecordedUnitRunner.Script(tests: UnitExecutionFixture.passing)
        switch name {
        case "failed":
            script.tests = [UnitExecutionFixture.test("testAdmitsOneSimulator()"), UnitExecutionFixture.test("testKeepsItsTicket()", .failed),
                            UnitExecutionFixture.test("testRefusesAForeignRelease()")]
            script.exitCode = 1
        case "zero-tests": script.tests = []
        default: break
        }
        let bench = try UnitExecutionFixture.Bench(root: root, script: script)
        let package = try ArtifactPackageFixture.makePackage(), binding = UnitExecutionFixture.binding()
        guard try bench.admit(package) != nil, bench.ask(binding).state == .admitted else { throw UnitExecutionFixture.Invalid.setup }
        let order = UnitExecutionFixture.order(package, binding)
        let result = try bench.executor.execute(order)
        let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: order)
        let studio = RecordedStudio()
        let uploader = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence)
        // The connection drops after two pieces, before the receipt can be kept.
        if name == "interrupted" { studio.drop(after: 2) }
        var uploads = [uploader.upload(receipt)]
        if name == "repeated" { uploads.append(uploader.upload(receipt)) }
        let directory = bench.roots.evidence.appendingPathComponent(binding.backendAttemptID.uuidString.lowercased())
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        let held = uploads[0].reference.map { studio.items($0).count } ?? 0
        for owned in ["cache", "arena", "evidence"] { ArtifactTree.remove(root + "/" + owned) }
        return Replay(fixture: name, report: result.report, receipt: receipt, uploads: uploads, studioReceipts: studio.receipts, studioItems: held,
                      evidenceKept: kept, leftovers: ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted())
    }
}

/// Replays of the ways an attempt loses its authority, through the real executor, supervisor, journal,
/// collector and uploader, with recorded stand-ins for the adapter, the lease backend, this Mac's processes
/// and the Studio. They stop no process, run no test and contact no Studio, and prove none of it on a host.
enum RecoveryFixture {
    static let names = ["disconnect", "late-success", "restart", "restart-running", "quarantined"]

    struct Replay: Codable, Equatable, Sendable {
        let fixture: String
        var label = "recorded recovery with stand-in processes, lease and Studio: nothing was stopped, run or sent"
        var executionEnabled = false
        var xcodeInvoked = false
        var studioContacted = false
        var processSignalled = false
        /// The attempt as its own service lifetime read it. Idle when that lifetime ended before it returned.
        let report: ExecutionReport
        let receipt: EvidenceReceipt?
        /// Every upload try, in order, across the restart when there was one.
        let uploads: [UploadReport]
        /// Recovery as the last service lifetime had it after reconciling.
        let recovery: RecoveryReport
        /// Core's record of the attempt in the last service lifetime.
        let attemptOutcome: AttemptOutcome?
        let attemptEndReason: AttemptEndReason?
        let attemptCleanup: AttemptCleanup?
        let simulatorsStopped: [String]
        /// How many recorded processes the stand-in was asked to stop.
        let stopRequests: Int
        let studioReceipts: [String]
        /// How many times the stand-in Studio was offered anything.
        let studioOpens: Int
        /// Core's answer to the next generation of the same partition, asked afterwards. Nil when it was not asked.
        let nextOrder: String?
        let cachePinned: Int
        let evidenceKept: [String]
        /// Names left in the fixture's own scratch directory after it cleaned up. Always empty.
        let leftovers: [String]
    }

    /// Runs one named scenario beneath the caller's existing scratch directory and removes what it made.
    static func run(_ name: String, scratch: URL) throws -> Replay {
        guard names.contains(name) else { throw UnitExecutionFixture.Invalid.name }
        guard scratch.path.hasPrefix("/"), let resolved = ArtifactTree.canonical(scratch.path), ArtifactTree.isOwnedDirectory(resolved)
        else { throw UnitExecutionFixture.Invalid.scratch }
        let root = resolved + "/recovery-fixture-" + UUID().uuidString
        guard mkdir(root, 0o700) == 0 else { throw UnitExecutionFixture.Invalid.scratch }
        defer { ArtifactTree.remove(root) }
        let studio = RecordedStudio(), clock = FixtureClock(), process = UnitExecutionFixture.recordedProcess
        let package = try ArtifactPackageFixture.makePackage(), binding = UnitExecutionFixture.binding()
        let order = UnitExecutionFixture.order(package, binding)
        let retry = UnitExecutionFixture.binding(2, generation: 2)
        let restarts = name.hasPrefix("restart")
        var result: PartitionResult?, receipt: EvidenceReceipt?, uploads: [UploadReport] = []
        var stopRequests = 0
        // The first service lifetime. It is gone, with everything it held in memory, before a second begins.
        var last: UnitExecutionFixture.Bench? = try { () throws -> UnitExecutionFixture.Bench? in
            let hook = HookBox()
            var script = RecordedUnitRunner.Script(tests: UnitExecutionFixture.passing)
            script.process = process
            script.during = { hook.during?() }
            script.record = { _ in hook.returning?() }
            script.stop = { hook.stop?() ?? true }
            switch name {
            case "restart":
                script.tests = [UnitExecutionFixture.test("testAdmitsOneSimulator()"), UnitExecutionFixture.test("testKeepsItsTicket()", .failed),
                                UnitExecutionFixture.test("testRefusesAForeignRelease()")]
                script.exitCode = 1
            // The service stops while the test process is still there: nothing was stopped or given back.
            case "restart-running": script.processExited = false
            default: break
            }
            let bench = try UnitExecutionFixture.Bench(root: root, script: script, lifetime: .init(journaled: true, clock: clock))
            guard try bench.admit(package) != nil, bench.ask(binding).state == .admitted else { throw UnitExecutionFixture.Invalid.setup }
            bench.processes.set(process, .running)
            switch name {
            case "disconnect", "quarantined":
                // The controller is not heard from for ninety-one seconds.
                hook.during = { clock.advance(seconds: 91) }
                if name == "quarantined" { bench.processes.stops(false) }
                hook.stop = { bench.processes.stopGroup(process) }
            case "late-success":
                // The controller gives the partition to another attempt just before this one returns its pass.
                hook.returning = { bench.supervisor.invalidate(binding.attempt) }
            case "restart-running":
                hook.during = { try? bench.keepJournalAsNow() }
            default: break
            }
            result = try? bench.executor.execute(order)
            if name == "restart" { studio.drop(after: 2) }
            if let result, !(name == "restart-running") {
                let collected = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: order)
                receipt = collected
                uploads.append(ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(collected))
            }
            if name != "restart-running" { bench.executor.reconcile() }
            stopRequests = bench.processes.stopRequests.count
            hook.clear()
            return restarts ? nil : bench
        }()
        if restarts {
            if name == "restart-running" {
                try UnitExecutionFixture.Bench.restoreKeptJournal(root: root)
                result = nil
            }
            studio.drop(after: nil)
            let bench = try UnitExecutionFixture.Bench(root: root, lifetime: .init(journaled: true, restarted: true, staleLease: name == "restart-running", clock: clock))
            bench.processes.set(process, name == "restart-running" ? .running : .gone)
            bench.executor.reconcile()
            stopRequests += bench.processes.stopRequests.count
            uploads += ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).resume()
            last = bench
        }
        guard let bench = last else { throw UnitExecutionFixture.Invalid.setup }
        // What Core says to the next generation of the same partition. A refusal changes nothing.
        var nextOrder: String?
        if name != "disconnect", name != "late-success" {
            switch bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: package.offer.manifestDigest.sha256) {
            case .core(let rejection): nextOrder = rejection.rawValue
            case .journal: nextOrder = "journal"
            case nil: nextOrder = "accepted"
            }
        }
        let directory = bench.roots.evidence.appendingPathComponent(binding.backendAttemptID.uuidString.lowercased())
        let kept = ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
        let attempt = bench.executor.attempts.attempts.first { $0.assignment.identity == binding.attempt }
        let recovery = bench.supervisor.report, pinned = bench.cache.snapshot().pinned.count
        let stopped = bench.simulator.stopped.map(\.uuidString)
        last = nil
        for owned in ["cache", "arena", "evidence", "journal", "journal-at-stop"] { ArtifactTree.remove(root + "/" + owned) }
        return Replay(fixture: name, report: result?.report ?? ExecutionReport(), receipt: receipt, uploads: uploads, recovery: recovery,
                      attemptOutcome: attempt?.outcome, attemptEndReason: attempt?.endReason, attemptCleanup: attempt?.cleanup,
                      simulatorsStopped: stopped, stopRequests: stopRequests, studioReceipts: studio.receipts, studioOpens: studio.opens,
                      nextOrder: nextOrder, cachePinned: pinned, evidenceKept: kept,
                      leftovers: ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted())
    }

    /// What a replay does at three moments of the recorded run, set once the bench it acts on exists.
    private final class HookBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: (during: (@Sendable () -> Void)?, returning: (@Sendable () -> Void)?, stop: (@Sendable () -> Bool)?) = (nil, nil, nil)
        var during: (@Sendable () -> Void)? {
            get { lock.lock(); defer { lock.unlock() }; return stored.during }
            set { lock.lock(); stored.during = newValue; lock.unlock() }
        }
        var returning: (@Sendable () -> Void)? {
            get { lock.lock(); defer { lock.unlock() }; return stored.returning }
            set { lock.lock(); stored.returning = newValue; lock.unlock() }
        }
        var stop: (@Sendable () -> Bool)? {
            get { lock.lock(); defer { lock.unlock() }; return stored.stop }
            set { lock.lock(); stored.stop = newValue; lock.unlock() }
        }
        func clear() { lock.lock(); stored = (nil, nil, nil); lock.unlock() }
    }
}
