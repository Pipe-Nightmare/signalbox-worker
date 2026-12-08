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
        var invocation: @Sendable (inout [String: String]) -> Void = { _ in }
        var record: @Sendable (inout UnitRunRecord) -> Void = { _ in }
    }
    private let lock = NSLock()
    private var script: Script
    private var seen: [UnitRunAuthorization] = []
    private var claimed: [Data] = []
    private var count = 0
    init(_ script: Script) { self.script = script }
    /// Every authorization the owner gave, in order, and every reservation reply.
    var authorizations: [UnitRunAuthorization] { lock.lock(); defer { lock.unlock() }; return seen }
    var claims: [Data] { lock.lock(); defer { lock.unlock() }; return claimed }
    var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    private func note(_ authorization: UnitRunAuthorization) { lock.lock(); seen.append(authorization); lock.unlock() }
    /// What the next run will stand for. A run already under way keeps the script it started with.
    func rescript(_ script: Script) { lock.lock(); self.script = script; lock.unlock() }

    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity,
             roots: ExecutionRoots) throws -> UnitRunRecord {
        lock.lock(); count += 1; let script = script; lock.unlock()
        let first = try owner.currentExecution(for: binding)
        note(first)
        if script.refuses { throw Invalid.refused }
        let name = binding.backendAttemptID.uuidString.lowercased(), manifest = first.manifest
        let arena = roots.arena.appendingPathComponent(name), evidence = roots.evidence.appendingPathComponent(name)
        let raw = evidence.appendingPathComponent("test.xcresult")
        // Each attempt gets directories that did not exist before it.
        for directory in [arena, evidence] { guard mkdir(directory.path, 0o700) == 0 else { throw Invalid.storage } }
        var invocation = ["xctestrun": first.package.appendingPathComponent("payload/" + manifest.xctestrunPath).path,
                          "simulator": binding.resource.localResourceID, "arena": arena.path, "result": raw.path,
                          "configuration": manifest.configuration]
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
        script.during()
        // The adapter asks again while it runs and stops if the answer has changed.
        note(try owner.currentExecution(for: binding))
        let cleanup = (try? owner.finishExecution(for: binding, processExited: script.processExited)) ?? false
        var code = script.exitCode
        // The adapter's own rule: only a failure survives an unfinished process, cleanup or collection.
        if code != 1, !script.processExited || !cleanup || script.parseState != .parsed || script.tests.isEmpty { code = 2 }
        let receipt = ResultReceipt(attempt: binding.attempt, owner: localOwner, manifestDigest: first.manifestDigest,
                                    candidateTree: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
                                    environment: manifest.environment, parseState: script.parseState,
                                    bundlePaths: Set(script.tests.map(\.identity.bundlePath)).sorted(), tests: script.tests)
        var record = UnitRunRecord(resultDirectory: evidence, receipt: receipt, exitCode: code, cleanupConfirmed: cleanup && script.processExited,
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

/// A one-place stand-in for the lease backend in its reply schema. It frees its place only for a simulator
/// the owner asked to stop. Synthetic: the recorded admission transcripts are the evidence for the pinned backend.
final class FixtureLeaseBackend: LeaseBackend, @unchecked Sendable {
    let identity = LeaseBackendIdentity(machine_id: "fixture-host", execution_uid: 501, process_id: 4242)
    private let isDown: @Sendable (String) -> Bool
    private let lock = NSLock()
    private var tokens: [String: String] = [:], udids: [String: String] = [:], holder: String?, sent: [[String: String]] = [], closes = 0
    private var failing = false
    private var replacement: (@Sendable ([String: String]) -> [String: Any]?)?
    init(isDown: @escaping @Sendable (String) -> Bool) { self.isDown = isDown }
    var requests: [[String: String]] { lock.lock(); defer { lock.unlock() }; return sent }
    var closed: Int { lock.lock(); defer { lock.unlock() }; return closes }
    /// Makes every later exchange fail, or answers some requests with a caller's reply instead.
    func fail() { lock.lock(); failing = true; lock.unlock() }
    func answer(_ replacement: (@Sendable ([String: String]) -> [String: Any]?)?) { lock.lock(); self.replacement = replacement; lock.unlock() }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard let request = try JSONSerialization.jsonObject(with: line) as? [String: String], let attempt = request["attempt_id"],
              let operation = request["operation"] else { throw AdmissionFailure.invalid }
        sent.append(request)
        if failing { throw AdmissionFailure.unavailable }
        var reply = replacement?(request) ?? model(operation, attempt, request["udid"])
        reply["schema_version"] = 1; reply["kind"] = "worker_admission"; reply["api_version"] = 1
        if reply["state"] as? String != "rejected", reply["owner"] == nil {
            reply["owner"] = ["machine_id": identity.machine_id, "execution_uid": identity.execution_uid, "boot_session_id": "fixture-boot",
                              "pid": identity.process_id, "process_start": "fixture-start"]
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
    private func model(_ operation: String, _ attempt: String, _ udid: String?) -> [String: Any] {
        if operation == "acquire", let udid {
            if tokens[attempt] == nil { tokens[attempt] = String(format: "00000000-0000-0000-0000-%012x", tokens.count + 1); udids[attempt] = udid }
            if holder == nil { holder = attempt }
        }
        guard let token = tokens[attempt], let known = udids[attempt] else { return ["state": "rejected", "reason": "attempt not found"] }
        switch operation {
        case "acquire", "poll":
            return holder == attempt ? ["state": "granted", "token": token, "udid": known] : ["state": "rejected", "reason": "place taken"]
        case "release":
            guard isDown(known) else { return ["state": "quarantined", "token": token, "udid": known, "blockers": ["owned simulator shutdown not confirmed"]] }
            if holder == attempt { holder = nil }
            return ["state": "released", "token": token, "udid": known]
        default: return ["state": "rejected", "reason": "unsupported in this fixture"]
        }
    }
    func close() { lock.lock(); closes += 1; lock.unlock() }
}

/// A clock a caller moves by hand.
final class FixtureClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock(); private var value: UInt64
    init(_ nanoseconds: UInt64 = 1_000_000_000) { value = nanoseconds }
    func nowNanoseconds() -> UInt64 { lock.lock(); defer { lock.unlock() }; return value }
    func advance(seconds: UInt64) { lock.lock(); value += seconds * 1_000_000_000; lock.unlock() }
}

/// Replays of one order through the real cache, receiver, coordinator and executor, with the recorded runner
/// in the adapter's place. They prove no Xcode run, host, relocation, gate or acceptance.
enum UnitExecutionFixture {
    enum Invalid: Error { case name, scratch, setup }
    static let names = ["passed", "failed", "inconclusive", "held", "refused"]
    static let localOwner = QualifiedProcessIdentity(machine: AdmissionFixture.source.machine, bootGeneration: AdmissionFixture.identifier(0xB007_0000, 1),
                                                     processID: 4242, startNanoseconds: 1)
    static func test(_ name: String, _ outcome: ResultTestOutcome = .passed, bundle: String = "Fixture.app") -> ResultTest {
        .init(identity: .init(bundlePath: bundle, testIdentifier: "FixtureTests/" + name), outcome: outcome)
    }
    static let passing = [test("testAdmitsOneSimulator()"), test("testKeepsItsTicket()"), test("testRefusesAForeignRelease()"),
                          test("testNeedsABootedDevice()", .skipped)]
    static func binding(_ number: Int = 1, generation: UInt64 = 1, partition: String = ArtifactPackageFixture.partition.identifier,
                        controller: ControllerIdentity = AdmissionFixture.controller) -> AdmissionBinding {
        .init(attempt: .init(run: .init(controller: controller, runID: AdmissionFixture.identifier(0xA700_0000, 1)), partitionID: partition, generation: generation),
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
        let clock = FixtureClock()
        let roots: ExecutionRoots
        let executor: PartitionExecutor
        private let observed: @Sendable () -> WorkerCapabilities?
        private var sequences: [UUID: UInt64] = [:]
        /// `root` must be a canonical, existing, private directory.
        init(root: String, script: RecordedUnitRunner.Script = .init(tests: passing),
             capabilities: @escaping @Sendable () -> WorkerCapabilities? = { ArtifactPackageFixture.capabilities },
             roots: ExecutionRoots? = nil) throws {
            self.root = root; observed = capabilities
            cache = try ArtifactCache(root: URL(fileURLWithPath: root + "/cache", isDirectory: true), now: { 0 })
            let chosen = roots ?? ExecutionRoots(arena: URL(fileURLWithPath: root + "/arena", isDirectory: true),
                                                 evidence: URL(fileURLWithPath: root + "/evidence", isDirectory: true))
            if roots == nil { for directory in [chosen.arena, chosen.evidence] { guard mkdir(directory.path, 0o700) == 0 else { throw Invalid.setup } } }
            self.roots = chosen
            let simulator = simulator
            let backend = FixtureLeaseBackend(isDown: { udid in simulator.stopped.contains { $0.uuidString == udid } })
            self.backend = backend
            coordinator = AdmissionCoordinator(source: AdmissionFixture.source, generation: AdmissionFixture.generation, open: { backend })
            runner = RecordedUnitRunner(script)
            executor = try PartitionExecutor(cache: cache, admission: coordinator, runner: runner, simulator: simulator, capabilities: capabilities,
                                             clock: clock, controller: AdmissionFixture.controller, localOwner: localOwner, roots: chosen)
        }
        /// Sends the synthetic package through the real receiver.
        @discardableResult func admit(_ package: ArtifactPackageFixture.Package) throws -> ArtifactAdmission? {
            let observed = observed
            return try ArtifactPackageFixture.send(package, to: ArtifactReceiver(cache: cache, capabilities: observed))
        }
        /// One controller admission request for a binding, with the sequence a controller would keep.
        @discardableResult func ask(_ binding: AdmissionBinding, _ action: AdmissionAction? = nil) -> AdmissionResponse {
            sequences[binding.backendAttemptID, default: 0] += 1
            return coordinator.handle(.init(binding: binding, sequence: sequences[binding.backendAttemptID]!, action: action ?? .acquire(label: "Fixture unit partition")),
                                      requestID: UUID(), origin: .controller)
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
           let fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: String] {
            invocation = fields.mapValues { value in
                ["cache", "arena", "evidence"].reduce(value) { $0.replacingOccurrences(of: root + "/" + $1, with: "<" + $1 + ">") }
            }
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
final class RecordedStudio: ReceiptTransport, @unchecked Sendable {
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
