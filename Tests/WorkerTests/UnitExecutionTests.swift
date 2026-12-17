import Foundation
import AppKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

private typealias Fixture = UnitExecutionFixture
private typealias Bench = UnitExecutionFixture.Bench
private typealias Script = RecordedUnitRunner.Script
private typealias Package = ArtifactPackageFixture.Package

/// An owned scratch area. Every bench gets its own directory beneath it, so what one attempt left
/// behind is something a test can look at.
private final class Scratch {
    let root: String
    private var benches = 0
    init() throws {
        // Storage roots must be canonical and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-execution-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
    /// The owner records' directory, made once.
    func owner() throws -> URL {
        let path = root + "/owner"
        guard mkdir(path, 0o700) == 0 || errno == EEXIST else { throw CocoaError(.fileWriteUnknown) }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
    func directory() throws -> String {
        benches += 1
        let path = root + "/bench-" + String(benches)
        guard mkdir(path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return path
    }
    func bench(script: Script = .init(tests: Fixture.passing),
               capabilities: @escaping @Sendable () -> WorkerCapabilities? = { ArtifactPackageFixture.capabilities },
               roots: ExecutionRoots? = nil) throws -> Bench {
        try Bench(root: try directory(), script: script, capabilities: capabilities, roots: roots)
    }
}
private func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
/// One reserved attempt for an admitted package, ready to be ordered.
private struct Ready {
    let bench: Bench
    let package: Package
    let binding: AdmissionBinding
    let ticket: UUID?
    var order: PartitionOrder { Fixture.order(package, binding) }
    var name: String { binding.backendAttemptID.uuidString.lowercased() }
    var evidence: String { bench.roots.evidence.path + "/" + name }
    var udid: UUID { UUID(uuidString: binding.resource.localResourceID)! }
}
private func remade(_ base: ResultReceipt, attempt: AttemptIdentity? = nil, owner: QualifiedProcessIdentity? = nil, manifestDigest: ArtifactDigest? = nil,
                    candidateTree: String? = nil, environment: ArtifactEnvironment? = nil, parseState: ResultParseState? = nil,
                    bundlePaths: [String]? = nil, tests: [ResultTest]? = nil) -> ResultReceipt {
    ResultReceipt(attempt: attempt ?? base.attempt, owner: owner ?? base.owner, manifestDigest: manifestDigest ?? base.manifestDigest,
                  candidateTree: candidateTree ?? base.candidateTree, plan: base.plan, configuration: base.configuration,
                  environment: environment ?? base.environment, parseState: parseState ?? base.parseState,
                  bundlePaths: bundlePaths ?? base.bundlePaths, tests: tests ?? base.tests)
}
/// How long a test waits for a real process to do what it is expected to do. A process can go unscheduled for
/// seconds on a heavily loaded Mac, so a wait that should succeed is generous: it ends as soon as the process has
/// done it and runs out only when something is really wrong (B-11, D-09).
private let patience: TimeInterval = 60
/// A bound a test means to run out, which a stand-in must still outlast long enough to say what it started, and
/// the grace a group that ignores the polite signal is left before it is killed (B-11, D-09).
private let leaving: TimeInterval = 5
/// Blocking work with real processes runs off the test pool.
private func offPool<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(with: Result { try body() }) }
    }
}

/// Serialized so this suite's file and process work does not crowd the timed checks in the suites beside it.
@Suite(.serialized) struct UnitExecutionTests {
    @Test func recordedInstalledInvocationRequiresItsExactSelectionAndAttempt() {
        // Relocation rehearsal, with host roots and simulator identity replaced. This tests
        // the evidence reader alone. It grants no permission to launch a selected suite.
        let record = Data(#"""
        {"xctestrun": "/arena/local1/Install/PreparedFixture_Unit_iphonesimulator27.2-arm64-x86_64.xctestrun",
         "arena": "/arena/local1", "simulator": "fixture-simulator", "result": "/evidence/local1/test.xcresult",
         "configuration": "Unit", "suites": ["UnitTests/UnitTests"]}
        """#.utf8)
        func matches(_ suites: [String], attempt: String = "local1") -> Bool {
            PartitionExecutor.matchesInvocation(record, arena: URL(fileURLWithPath: "/arena/" + attempt),
                result: URL(fileURLWithPath: "/evidence/local1/test.xcresult"), simulator: "fixture-simulator",
                configuration: "Unit", planPath: "PreparedFixture_Unit_iphonesimulator27.2-arm64-x86_64.xctestrun",
                suites: suites)
        }
        #expect(matches(["UnitTests/UnitTests"]))
        #expect(!matches([]))
        #expect(!matches(["UnitTests/Other"]))
        #expect(!matches(["UnitTests/UnitTests", "UnitTests/UnitTests"]))
        #expect(!matches(["UnitTests/UnitTests"], attempt: "local2"))
    }

    /// claude-config B-121: the one rewrite the adapter may make to the installed configuration is recorded beside the
    /// invocation, and only its exact shape is accepted.
    @Test func anInvocationRecordMayCarryOnlyTheAdaptersRuntimeRewrite() throws {
        let mount = "/private/var/run/com.apple.security.cryptexd/mnt/"
        let tail = "/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS 27.2.simruntime/Contents/Resources/RuntimeRoot/usr/lib/libMainThreadChecker.dylib"
        let from = mount + "com.apple.iPhoneOS.SimulatorRuntime-v24.2.8117.0.88tmec" + tail
        let to = mount + "com.apple.iPhoneOS.SimulatorRuntime-v24.2.8117.0.Voc2Gd" + tail
        func record(_ rewrite: Any?) throws -> Data {
            var object: [String: Any] = ["xctestrun": "/arena/local1/Install/Plan.xctestrun", "arena": "/arena/local1",
                "simulator": "fixture-simulator", "result": "/evidence/local1/test.xcresult", "configuration": "Unit",
                "suites": ["UnitTests/UnitTests"]]
            if let rewrite { object["runtimeRewrite"] = rewrite }
            return try JSONSerialization.data(withJSONObject: object)
        }
        func matches(_ rewrite: Any?) throws -> Bool {
            PartitionExecutor.matchesInvocation(try record(rewrite), arena: URL(fileURLWithPath: "/arena/local1"),
                result: URL(fileURLWithPath: "/evidence/local1/test.xcresult"), simulator: "fixture-simulator",
                configuration: "Unit", planPath: "Plan.xctestrun", suites: ["UnitTests/UnitTests"])
        }
        #expect(try matches(nil))
        #expect(try matches(["from": from, "to": to, "entries": 2]))
        let refused: [Any] = [
            ["from": from, "to": from, "entries": 2], ["from": from, "to": to, "entries": 0], ["from": from, "to": to, "entries": true],
            ["from": from, "to": to, "entries": 1.5], ["from": from, "to": to], ["from": from, "to": to, "entries": 2, "extra": "x"],
            ["from": "/usr/lib/libMainThreadChecker.dylib", "to": to, "entries": 1], ["from": from, "to": "/tmp/x.simruntime/Contents/Resources/RuntimeRoot/usr/lib/libMainThreadChecker.dylib", "entries": 1],
            ["from": from, "to": mount + "a/../b.simruntime/Contents/Resources/RuntimeRoot/usr/lib/libMainThreadChecker.dylib", "entries": 1],
            "rewritten", [from, to],
        ]
        for value in refused { #expect(try !matches(value), "\(value)") }
    }

    private func prepare(_ scratch: Scratch, script: Script = .init(tests: Fixture.passing), package: Package? = nil,
                       binding: AdmissionBinding = Fixture.binding(),
                       capabilities: @escaping @Sendable () -> WorkerCapabilities? = { ArtifactPackageFixture.capabilities }) throws -> Ready {
        let bench = try scratch.bench(script: script, capabilities: capabilities)
        let package = try package ?? ArtifactPackageFixture.makePackage()
        #expect(try bench.admit(package) != nil)
        let response = bench.ask(binding)
        #expect(response.state == .admitted)
        return Ready(bench: bench, package: package, binding: binding, ticket: response.ticket)
    }
    /// Why the receiver would not take a package.
    private func turnedAway(_ bench: Bench, _ package: Package) -> ArtifactRefusalReason? {
        do { _ = try bench.admit(package); return nil } catch { return (error as? ArtifactRefusal)?.reason }
    }
    private func refused(_ bench: Bench, _ order: PartitionOrder) -> ExecutionRefusal? {
        do { _ = try bench.executor.execute(order); return nil } catch { return error as? ExecutionRefusal }
    }
    /// Nothing was started, stopped, released, referenced or written for a refused order.
    private func untouched(_ bench: Bench) -> Bool {
        bench.runner.calls == 0 && !bench.backend.requests.contains { $0["operation"] == "release" } && bench.simulator.stopped.isEmpty
            && bench.cache.snapshot().pinned.isEmpty && names(bench.roots.evidence.path).isEmpty && names(bench.roots.arena.path).isEmpty
            && bench.executor.status.stage == .refused && bench.executor.attempts.attempts.isEmpty
    }
    private func capabilities(xcodeBuild: String = "18C99", kinds: [WorkKind] = [.simulatorUnit]) -> WorkerCapabilities {
        let base = ArtifactPackageFixture.capabilities
        return WorkerCapabilities(architecture: base.architecture, operatingSystemVersion: base.operatingSystemVersion,
            operatingSystemBuild: base.operatingSystemBuild, xcodeVersion: base.xcodeVersion, xcodeBuild: xcodeBuild, simulators: base.simulators,
            verifierVersion: base.verifierVersion, protocolVersion: base.protocolVersion, availableStorageBytes: base.availableStorageBytes,
            capacities: base.capacities, allowedWorkKinds: kinds)
    }
    private func partition(_ kind: WorkKind = .simulatorUnit, tests: [String] = [], excluded: [String] = [], residual: Bool = true) -> ArtifactPartition {
        .init(identifier: ArtifactPackageFixture.partition.identifier, kind: kind, bundlePaths: ArtifactPackageFixture.partition.bundlePaths,
              testIdentifiers: tests, excludedTestIdentifiers: excluded, isResidual: residual)
    }
    /// B-28: in 4g the admission backend failed an exchange while the test was installing. The adapter stopped its
    /// own run and shut the simulator down, but the owner could no longer release the place, so the claim and the
    /// place stayed held and the attempt was never ended. The owner now settles it before it reports the run.
    /// B-29: a backend that stops answering (`timeout`, the real child's 30 s limit) ends the run the same way.
    @Test(arguments: [AdmissionFailure.unavailable, .timeout])
    func anInconclusiveRunWhoseBackendFailedReleasesItsPlaceThroughANewBackendBeforeItReports(_ failure: AdmissionFailure) throws {
        let scratch = try Scratch()
        let hook = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.process = Fixture.recordedProcess
        script.during = { hook.value?() }
        let bench = try Bench(root: try scratch.directory(), script: script, lifetime: .init(journaled: true))
        let package = try ArtifactPackageFixture.makePackage(), binding = Fixture.binding()
        #expect(try bench.admit(package) != nil)
        #expect(bench.ask(binding).state == .admitted)
        hook.value = { bench.backend.failUntilReplaced(failure) }
        let result = try bench.executor.execute(Fixture.order(package, binding))
        #expect(result.report.verdict == .unableToVerify && result.report.cleanupConfirmed == true)
        let entry = try #require(bench.executor.supervisor.journaled.first)
        #expect(entry.claim == .released && entry.cleanup == .confirmed)
        #expect(bench.coordinator.snapshot().reserved == 0 && bench.coordinator.snapshot().records.last?.state == .released)
        #expect(bench.coordinator.snapshot().current)
        // The failed exchange was the release; the new backend reconciled the grant after the simulator was stopped.
        let operations = bench.backend.requests.map { $0["operation"] ?? "" }
        #expect(operations == ["acquire", "poll", "release", "reconcile"])
        let udid = try #require(UUID(uuidString: binding.resource.localResourceID))
        #expect(bench.simulator.stopped.allSatisfy { $0 == udid } && !bench.simulator.stopped.isEmpty)
        #expect(!bench.cache.isPinned(package.offer.manifestDigest))
    }

    // MARK: One admitted order

    @Test func anAdmittedOrderRunsOnceAndReturnsItsExecutedTestsAndRawResultLocation() throws {
        let scratch = try Scratch()
        let hook = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.during = { hook.value?() }
        let ready = try prepare(scratch, script: script)
        let bench = ready.bench, digest = ready.package.offer.manifestDigest
        let stage = Box<ExecutionStage?>(nil), pinned = Box(false), phase = Box<AttemptPhase?>(nil), reservation = Box<AdmissionState?>(nil)
        hook.value = {
            stage.value = bench.executor.status.stage; pinned.value = bench.cache.isPinned(digest)
            phase.value = bench.executor.attempts.attempts.first?.phase
            reservation.value = bench.coordinator.snapshot().records.first?.state
        }
        #expect(bench.executor.status == ExecutionReport() && bench.executor.status.stage.label == "No attempt")
        let result = try bench.executor.execute(ready.order)

        // While it ran: shown as running, the package referenced, Core's attempt running, the simulator still reserved.
        #expect(stage.value == .running && pinned.value && phase.value == .running && reservation.value == .admitted)
        // The tests that ran, each with its own outcome, exactly as the adapter's receipt named them.
        let report = result.report
        #expect(report.stage == .finished && report.verdict == .testsPassed && report.exitCode == 0 && report.doubts.isEmpty)
        #expect(report.tests == Fixture.passing && report.count(.passed) == 3 && report.count(.skipped) == 1 && report.count(.failed) == 0)
        #expect(report.parseState == .parsed && report.bundlePaths == ["Fixture.app"] && report.cleanupConfirmed == true)
        #expect(result.receipt.attempt == ready.binding.attempt && result.receipt.owner == Fixture.localOwner)
        #expect(result.receipt.manifestDigest == digest && result.receipt.tests == Fixture.passing)
        #expect(bench.executor.status == report)
        // The raw result is this attempt's own directory beneath the evidence root, and it is there.
        #expect(result.directory.path == ready.evidence && result.rawResult.path == ready.evidence + "/test.xcresult")
        #expect(ArtifactTree.isOwnedDirectory(result.rawResult.path))
        #expect(names(ready.evidence) == ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"])
        #expect(report.rawResult == ready.name + "/test.xcresult" && report.log == ready.name + "/test.log")
        // What a person or a controller reads carries no path on this Mac.
        let exported = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        #expect(!exported.contains(scratch.root) && !exported.contains("/Users/") && !exported.contains("/Volumes/"))

        // The adapter was called once and read exactly what was admitted, unchanged, at the remote location.
        #expect(bench.runner.calls == 1 && bench.runner.authorizations.count == 2)
        let object = try #require(bench.cache.lookup(digest))
        for authorization in bench.runner.authorizations {
            #expect(authorization.manifest == ready.package.manifest && authorization.manifestDigest == digest)
            #expect(authorization.provenanceDigest == ready.package.offer.provenanceDigest && authorization.package == object.package)
            #expect(authorization.remoteEvidence == ready.package.offer.remoteEvidence)
            #expect(authorization.location == .remote && authorization.envelope == ready.order.envelope)
            #expect(authorization.capabilities == ArtifactPackageFixture.capabilities)
            #expect(authorization.manifest.partition == ArtifactPackageFixture.partition)
            let current = try #require(authorization.authority.snapshot.attempts.first)
            #expect(current.assignment == AttemptAssignment(identity: ready.binding.attempt, owner: Fixture.localOwner) && current.phase == .running)
        }
        // The invocation record is the closed six fields, every path beneath this bench's owned roots.
        let fields = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: ready.evidence + "/invocation.json"))) as? [String: Any])
        #expect(Set(fields.keys) == ["xctestrun", "simulator", "arena", "result", "configuration", "suites"])
        #expect(fields["suites"] as? [String] == ready.package.manifest.partition.testIdentifiers)
        let invocation = fields.compactMapValues { $0 as? String }
        #expect(invocation["xctestrun"] == bench.roots.arena.path + "/" + ready.name + "/Install/Fixture.xctestrun")
        #expect(invocation["arena"] == bench.roots.arena.path + "/" + ready.name && invocation["result"] == ready.evidence + "/test.xcresult")
        #expect(invocation["simulator"] == ready.binding.resource.localResourceID && invocation["configuration"] == "Debug")

        // The reservation answer was the backend's own granted reply with the token it first gave.
        #expect(bench.backend.requests.map { $0["operation"] } == ["acquire", "poll", "release"])
        let claim = try LeaseReply.decode(try #require(bench.runner.claims.first))
        #expect(bench.runner.claims.count == 1 && claim.state == .granted && claim.token == "00000000-0000-0000-0000-000000000001")
        #expect(claim.udid == ready.binding.resource.localResourceID && bench.backend.requests[2]["token"] == claim.token)
        // Afterwards: only the reserved simulator was stopped, the place is free, the package is unreferenced.
        #expect(bench.simulator.stopped == [ready.udid])
        #expect(bench.coordinator.snapshot().records.map(\.state) == [.released] && bench.coordinator.snapshot().reserved == 0)
        #expect(bench.cache.snapshot().pinned.isEmpty && bench.coordinator.snapshot().current)
        // Core holds one finished, successful attempt owned by this process with cleanup confirmed.
        let attempts = bench.executor.attempts
        #expect(attempts.attempts.count == 1 && attempts.attempts[0].phase == .finished && attempts.attempts[0].outcome == .succeeded)
        #expect(attempts.attempts[0].cleanup == .confirmed && attempts.attempts[0].endReason == .reported)
        #expect(attempts.attempts[0].assignment.owner == Fixture.localOwner && attempts.workers.map(\.quarantined) == [false])
        // The owner answers nothing once the attempt is over.
        #expect(throws: ExecutionRefusal.self) { try bench.executor.currentExecution(for: ready.binding) }
        #expect(throws: ExecutionRefusal.self) { try bench.executor.currentAdmission(for: ready.binding) }
        #expect(throws: ExecutionRefusal.self) { try bench.executor.finishExecution(for: ready.binding, processExited: true) }
    }

    // MARK: Orders that never reach the adapter

    @Test func anOrderForAnArtifactThatIsNotTheAdmittedOneIsRefused() throws {
        let scratch = try Scratch()
        // Nothing was ever received.
        let empty = try scratch.bench(), package = try ArtifactPackageFixture.makePackage()
        #expect(empty.ask(Fixture.binding()).state == .admitted)
        #expect(refused(empty, Fixture.order(package, Fixture.binding())) == .artifactNotAdmitted && untouched(empty))
        #expect(empty.executor.status.refusal == "artifactNotAdmitted" && empty.executor.status.refusalLabel == "Artifact not admitted")
        #expect(empty.executor.status.attempt == Fixture.binding().attempt && empty.executor.status.manifestDigest == package.offer.manifestDigest.sha256)

        // The command names another artifact than the declaration it came with.
        let other = try prepare(scratch), second = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0002")
        let renamed = PartitionOrder(command: .init(attempt: other.order.command.attempt, artifactID: second.offer.manifestDigest.sha256),
                                     envelope: other.order.envelope, offer: other.order.offer)
        #expect(refused(other.bench, renamed) == .artifactNotAdmitted && untouched(other.bench))
        // A package that was refused at the door (no relocation evidence) is not in the cache to be run.
        let unproven = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0003", relocationVerified: false)
        #expect(turnedAway(other.bench, unproven) == .eligibility(.relocationUnverified))
        #expect(refused(other.bench, Fixture.order(unproven, other.binding)) == .artifactNotAdmitted && untouched(other.bench))
        // The admitted object with a declaration that has lost its relocation evidence: Core refuses it at the remote location.
        let offer = other.package.offer
        let bare = ArtifactOffer(manifestDigest: offer.manifestDigest, provenanceDigest: offer.provenanceDigest, candidateTree: offer.candidateTree,
                                 plan: offer.plan, configuration: offer.configuration, partition: offer.partition, environment: offer.environment,
                                 remoteEvidence: nil)
        #expect(refused(other.bench, .init(command: other.order.command, envelope: other.order.envelope, offer: bare)) == .eligibility(.relocationUnverified))
        #expect(untouched(other.bench) && other.bench.executor.status.refusalLabel == "Remote eligibility not proven")
        // Another seal than the one it was admitted under.
        let resealed = ArtifactOffer(manifestDigest: offer.manifestDigest, provenanceDigest: ArtifactDigest(content: Data("other seal".utf8)),
                                     candidateTree: offer.candidateTree, plan: offer.plan, configuration: offer.configuration,
                                     partition: offer.partition, environment: offer.environment, remoteEvidence: offer.remoteEvidence)
        #expect(refused(other.bench, .init(command: other.order.command, envelope: other.order.envelope, offer: resealed)) == .workMismatch && untouched(other.bench))

        // The cached manifest no longer hashes to what was admitted.
        let changed = try prepare(scratch)
        let object = try #require(changed.bench.cache.lookup(changed.package.offer.manifestDigest))
        let manifest = object.package.path + "/manifest.json"
        #expect(chmod(object.package.path, 0o700) == 0 && chmod(manifest, 0o600) == 0)
        let altered = String(decoding: changed.package.manifestBytes, as: UTF8.self).replacingOccurrences(of: "fixture-tree-0001", with: "fixture-tree-0009")
        #expect(altered.contains("fixture-tree-0009"))
        try Data(altered.utf8).write(to: URL(fileURLWithPath: manifest))
        #expect(refused(changed.bench, changed.order) == .artifactChanged && untouched(changed.bench))
        #expect(unlink(manifest) == 0 && refused(changed.bench, changed.order) == .artifactChanged && untouched(changed.bench))
        #expect(changed.bench.executor.status.refusalLabel == "Cached artifact changed")
    }

    @Test func anOrderWithoutACurrentReservationIsRefused() throws {
        let scratch = try Scratch()
        // Admitted artifact, nothing reserved.
        let bench = try scratch.bench(), package = try ArtifactPackageFixture.makePackage()
        #expect(try bench.admit(package) != nil)
        #expect(refused(bench, Fixture.order(package, Fixture.binding())) == .notReserved && untouched(bench))
        #expect(bench.executor.status.refusalLabel == "Simulator not reserved" && bench.backend.requests.isEmpty)
        // A reservation for another attempt does not cover this one.
        #expect(bench.ask(Fixture.binding(2, generation: 2)).state == .admitted)
        #expect(refused(bench, Fixture.order(package, Fixture.binding())) == .notReserved && untouched(bench))

        // Still waiting for the simulator.
        let waiting = try scratch.bench()
        #expect(try waiting.admit(package) != nil)
        waiting.backend.answer { request in
            guard request["operation"] == "acquire", let udid = request["udid"] else { return nil }
            let reply: [String: Any] = ["state": "queued", "token": "00000000-0000-0000-0000-0000000000aa", "udid": udid, "order": 1, "position": 1]
            return reply
        }
        #expect(waiting.ask(Fixture.binding()).state == .waiting)
        #expect(refused(waiting, Fixture.order(package, Fixture.binding())) == .notReserved && untouched(waiting))

        // A reservation the backend could not confirm.
        let unknown = try scratch.bench()
        #expect(try unknown.admit(package) != nil)
        unknown.backend.fail()
        #expect(unknown.ask(Fixture.binding()).state == .unknown)
        #expect(refused(unknown, Fixture.order(package, Fixture.binding())) == .notReserved && untouched(unknown))
    }

    @Test func anOrderThatDisagreesWithTheAdmittedWorkIsRefused() throws {
        let scratch = try Scratch()
        let ready = try prepare(scratch)
        let attempt = ready.binding.attempt, manifest = ready.package.manifest, command = ready.order.command
        func envelope(version: Int = 1, run: RunIdentity? = nil, candidate: String? = "", plan: String? = "", configuration: String? = "",
                      partition: String? = "", generation: UInt64? = 0) -> RunEnvelope {
            RunEnvelope(version: version, identity: run ?? attempt.run, repository: .init(key: "fixture-repository"),
                        candidateTree: candidate == "" ? manifest.candidateTree : candidate, plan: plan == "" ? manifest.plan : plan,
                        configuration: configuration == "" ? manifest.configuration : configuration,
                        partitionID: partition == "" ? attempt.partitionID : partition, attemptGeneration: generation == 0 ? attempt.generation : generation)
        }
        #expect(envelope() == ready.order.envelope)
        let otherRun = RunIdentity(controller: AdmissionFixture.controller, runID: AdmissionFixture.identifier(0xA700_0000, 9))
        let wrong = [envelope(version: 2), envelope(run: otherRun), envelope(candidate: "fixture-tree-9999"), envelope(candidate: nil),
                     envelope(plan: "UI"), envelope(plan: nil), envelope(configuration: "Release"), envelope(configuration: nil),
                     envelope(partition: "unit-other"), envelope(partition: nil), envelope(generation: 2), envelope(generation: nil)]
        for candidate in wrong {
            #expect(refused(ready.bench, .init(command: command, envelope: candidate, offer: ready.package.offer)) == .workMismatch, "\(candidate)")
        }
        #expect(untouched(ready.bench) && ready.bench.executor.status.refusalLabel == "Order does not match the artifact")
        // The order is for a partition the admitted manifest does not describe.
        let elsewhere = try prepare(scratch, binding: Fixture.binding(partition: "unit-other"))
        #expect(refused(elsewhere.bench, elsewhere.order) == .workMismatch && untouched(elsewhere.bench))
        // Nothing in the admitted order was refused for itself.
        #expect(try ready.bench.executor.execute(ready.order).report.verdict == .testsPassed)
    }

    @Test func onlyTheWholeUnitSelectionRuns() throws {
        let scratch = try Scratch()
        // A simulator UI package can be admitted by a Worker that claims that work, and still does not run here.
        let both = capabilities(kinds: [.simulatorUnit, .simulatorUI])
        let ui = try prepare(scratch, package: ArtifactPackageFixture.makePackage(partition: partition(.simulatorUI)), capabilities: { both })
        #expect(refused(ui.bench, ui.order) == .simulatorUI && untouched(ui.bench))
        #expect(ui.bench.executor.status.refusalLabel == "Simulator UI tests are not enabled" && ui.bench.executor.status.refusal == "simulatorUI")
        // Pointer UI and physical-device work is refused at the door, so there is nothing to order.
        for (kind, rejection, expected) in [(WorkKind.localPointerUI, ArtifactRejection.remotePointerUI, ExecutionRefusal.pointerUI),
                                            (.attachedPhysicalDevice, .remotePhysicalDevice, .physicalDevice)] {
            let every = capabilities(kinds: WorkKind.allCases)
            let bench = try scratch.bench(capabilities: { every })
            let package = try ArtifactPackageFixture.makePackage(partition: partition(kind))
            #expect(turnedAway(bench, package) == .eligibility(rejection))
            #expect(bench.ask(Fixture.binding()).state == .admitted)
            #expect(refused(bench, Fixture.order(package, Fixture.binding())) == .artifactNotAdmitted && untouched(bench))
            // And one planted straight in the cache, past the receiver, is refused by the executor itself.
            let staging = try bench.cache.openStaging()
            #expect(mkdir(staging.path + "/package", 0o700) == 0)
            try package.manifestBytes.write(to: URL(fileURLWithPath: staging.path + "/package/manifest.json"))
            _ = try bench.cache.publish(staging, record: ArtifactCacheRecord(manifestDigest: package.offer.manifestDigest,
                provenanceDigest: package.offer.provenanceDigest, candidateTree: package.manifest.candidateTree, plan: package.manifest.plan,
                configuration: package.manifest.configuration, partitionID: package.manifest.partition.identifier, bytes: 0, members: 1, entries: 0))
            #expect(refused(bench, Fixture.order(package, Fixture.binding())) == expected && untouched(bench))
            #expect(ExecutionRefusal.labels.contains(expected.label) && bench.executor.status.refusalLabel == expected.label)
        }
        // The original fixture seam cannot opt into a paired selection.
        for carved in [partition(tests: ["FixtureTests/testAdmitsOneSimulator()"], residual: false),
                       partition(excluded: ["FixtureTests/testKeepsItsTicket()"]),
                       partition(tests: ["FixtureTests/testAdmitsOneSimulator()"])] {
            let ready = try prepare(scratch, package: ArtifactPackageFixture.makePackage(partition: carved))
            #expect(refused(ready.bench, ready.order) == .selectionUnsupported && untouched(ready.bench))
            #expect(ready.bench.executor.status.refusalLabel == "Test selection not supported")
        }
    }

    @Test func theToolchainIsJudgedAgainWhenTheOrderArrives() throws {
        let scratch = try Scratch()
        let observed = Box<WorkerCapabilities?>(ArtifactPackageFixture.capabilities)
        let ready = try prepare(scratch, capabilities: { observed.value })
        observed.value = nil
        #expect(refused(ready.bench, ready.order) == .capabilitiesUnknown && untouched(ready.bench))
        #expect(ready.bench.executor.status.refusalLabel == "Capabilities unavailable" && ready.bench.executor.status.refusal == "capabilitiesUnknown")
        observed.value = capabilities(xcodeBuild: "18C100")
        #expect(refused(ready.bench, ready.order) == .eligibility(.xcodeMismatch) && untouched(ready.bench))
        #expect(ready.bench.executor.status.refusalLabel == "Toolchain does not match" && ready.bench.executor.status.refusal == "xcodeMismatch")
        observed.value = capabilities(kinds: [])
        #expect(refused(ready.bench, ready.order) == .eligibility(.workKindNotAllowed) && untouched(ready.bench))
        // The toolchain it was admitted for is back: the same order runs.
        observed.value = ArtifactPackageFixture.capabilities
        #expect(try ready.bench.executor.execute(ready.order).report.verdict == .testsPassed)

        // Capabilities that go missing while it runs stop the adapter's next question.
        let hook = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.during = { hook.value?() }
        let later = Box<WorkerCapabilities?>(ArtifactPackageFixture.capabilities)
        let running = try prepare(scratch, script: script, capabilities: { later.value })
        hook.value = { later.value = nil }
        // The adapter stops its own run, finishes, and reports that it could not verify: not a pass, and nothing left held.
        let stopped = try running.bench.executor.execute(running.order).report
        #expect(stopped.verdict == .unableToVerify && stopped.exitCode == 2 && stopped.cleanupConfirmed == true && stopped.fence == nil)
        #expect(running.bench.runner.authorizations.count == 1 && running.bench.executor.attempts.attempts.map(\.outcome) == [.infrastructureInconclusive])
    }

    @Test func executionRootsMustBeOwnedPrivateAndCanonical() throws {
        let scratch = try Scratch()
        let package = try ArtifactPackageFixture.makePackage()
        func attempt(arena: String, evidence: String) throws -> (Bench, ExecutionRefusal?) {
            let bench = try scratch.bench(roots: .init(arena: URL(fileURLWithPath: arena, isDirectory: true), evidence: URL(fileURLWithPath: evidence, isDirectory: true)))
            #expect(try bench.admit(package) != nil)
            #expect(bench.ask(Fixture.binding()).state == .admitted)
            return (bench, refused(bench, Fixture.order(package, Fixture.binding())))
        }
        let base = try scratch.directory()
        for name in ["arena", "evidence", "shared", "real"] { #expect(mkdir(base + "/" + name, 0o700) == 0) }
        #expect(chmod(base + "/shared", 0o777) == 0 && symlink(base + "/real", base + "/linked") == 0)
        try Data().write(to: URL(fileURLWithPath: base + "/file"))
        for bad in ["/missing", "/shared", "/linked", "/file"] {
            let (first, arena) = try attempt(arena: base + bad, evidence: base + "/evidence")
            #expect(arena == .storage && first.runner.calls == 0 && first.cache.snapshot().pinned.isEmpty, "\(bad)")
            let (second, evidence) = try attempt(arena: base + "/arena", evidence: base + bad)
            #expect(evidence == .storage && second.runner.calls == 0 && second.executor.status.refusalLabel == "Execution storage unavailable", "\(bad)")
        }
        #expect(names(base + "/arena").isEmpty && names(base + "/evidence").isEmpty && names(base + "/real").isEmpty && names(base + "/shared").isEmpty)
        let (good, refusal) = try attempt(arena: base + "/arena", evidence: base + "/evidence")
        #expect(refusal == nil && good.executor.status.verdict == .testsPassed && names(base + "/evidence").count == 1)
    }

    // MARK: Core's authority

    @Test func coresAuthorityDecidesWhichAttemptIsCurrent() throws {
        let scratch = try Scratch()
        // A finished attempt is never run again, and a test result is never retried.
        let done = try prepare(scratch)
        #expect(try done.bench.executor.execute(done.order).report.verdict == .testsPassed)
        let again = Fixture.binding(2)
        #expect(done.bench.ask(again).state == .admitted)
        #expect(refused(done.bench, Fixture.order(done.package, again)) == .authority(.duplicateAssignment))
        #expect(done.bench.executor.status.refusal == "duplicateAssignment" && done.bench.executor.status.refusalLabel == "Attempt is not current")
        #expect(done.bench.runner.calls == 1 && done.bench.cache.snapshot().pinned.isEmpty && done.bench.coordinator.snapshot().reserved == 1)
        #expect(done.bench.ask(again, .release(ticket: try #require(done.bench.coordinator.snapshot().records.last?.ticket))).state == .released)
        let retry = Fixture.binding(3, generation: 2)
        #expect(done.bench.ask(retry).state == .admitted)
        #expect(refused(done.bench, Fixture.order(done.package, retry)) == .authority(.retryNotAllowed) && done.bench.runner.calls == 1)
        #expect(done.bench.executor.attempts.attempts.count == 1)

        // After an inconclusive attempt a higher generation may run; a lower or equal one may not.
        let inconclusive = try prepare(scratch, script: .init(tests: []), binding: Fixture.binding(1, generation: 2))
        #expect(try inconclusive.bench.executor.execute(inconclusive.order).report.verdict == .unableToVerify)
        #expect(inconclusive.bench.executor.attempts.attempts.map(\.outcome) == [.infrastructureInconclusive])
        let lower = Fixture.binding(2, generation: 1)
        #expect(inconclusive.bench.ask(lower).state == .admitted)
        #expect(refused(inconclusive.bench, Fixture.order(inconclusive.package, lower)) == .authority(.generationNotIncreasing))
        #expect(inconclusive.bench.ask(lower, .release(ticket: try #require(inconclusive.bench.coordinator.snapshot().records.last?.ticket))).state == .released)
        let higher = Fixture.binding(3, generation: 3)
        #expect(inconclusive.bench.ask(higher).state == .admitted)
        #expect(try inconclusive.bench.executor.execute(Fixture.order(inconclusive.package, higher)).report.exitCode == 2)
        #expect(inconclusive.bench.runner.calls == 2 && inconclusive.bench.executor.attempts.attempts.map(\.assignment.identity.generation) == [2, 3])

        // An order from a controller this Worker is not paired with.
        let stranger = ControllerIdentity(machine: .init(installationID: AdmissionFixture.identifier(0xC000_0000, 1)), instanceID: AdmissionFixture.identifier(0xC000_0000, 2), epoch: 1)
        let foreign = try prepare(scratch, binding: Fixture.binding(controller: stranger))
        #expect(refused(foreign.bench, foreign.order) == .authority(.wrongController))
        #expect(foreign.bench.runner.calls == 0 && foreign.bench.cache.snapshot().pinned.isEmpty && foreign.bench.coordinator.snapshot().reserved == 1)
        #expect(foreign.bench.executor.renew(foreign.binding.attempt) == .wrongController && foreign.bench.executor.renew(Fixture.binding().attempt) == .unknownAttempt)
    }

    @Test func anAttemptNobodyRenewedExpiresAndARenewedOneStaysCurrent() throws {
        let scratch = try Scratch()
        let hook = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.during = { hook.value?() }
        // Ninety-one seconds without the controller: Core ends the attempt and the adapter's next question is
        // refused. The adapter then stops its own run and finishes, as the real one does (S-09; what happens
        // when the stop cannot be confirmed is in RecoveryTests).
        let expired = try prepare(scratch, script: script)
        hook.value = { expired.bench.clock.advance(seconds: 91) }
        let fenced = try expired.bench.executor.execute(expired.order).report
        let record = try #require(expired.bench.executor.attempts.attempts.first)
        #expect(record.outcome == .infrastructureInconclusive && record.endReason == .authorizationExpired && record.cleanup == .confirmed)
        #expect(expired.bench.executor.attempts.workers.map(\.quarantined) == [false])
        // Its own simulator was stopped and its own reservation released, its evidence stays, and it is not a pass.
        #expect(expired.bench.simulator.stopped == [expired.udid] && expired.bench.coordinator.snapshot().records.map(\.state) == [.released])
        #expect(expired.bench.cache.snapshot().pinned.isEmpty)
        #expect(names(expired.evidence) == ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"])
        #expect(fenced.stage == .finished && fenced.verdict == .unableToVerify && fenced.exitCode == 2 && fenced.doubts == [.authority])
        #expect(fenced.fence == .authorizationExpired && fenced.cleanupConfirmed == true && expired.bench.executor.renew(expired.binding.attempt) == .notActive)

        // The same two minutes with a renewal in the middle: still current, and it finishes.
        let renewed = try prepare(scratch, script: script)
        let answers = Box<[AttemptRejection?]>([])
        hook.value = {
            renewed.bench.clock.advance(seconds: 60)
            answers.value.append(renewed.bench.executor.renew(renewed.binding.attempt))
            renewed.bench.clock.advance(seconds: 60)
        }
        #expect(try renewed.bench.executor.execute(renewed.order).report.verdict == .testsPassed)
        #expect(answers.value == [nil] && renewed.bench.executor.attempts.attempts.map(\.outcome) == [.succeeded])
        // It expired between the adapter's last question and its return: the pass does not stand.
        var late = Script(tests: Fixture.passing)
        let lateHook = Box<(@Sendable () -> Void)?>(nil)
        late.record = { _ in lateHook.value?() }
        let lapsed = try prepare(scratch, script: late)
        lateHook.value = { lapsed.bench.clock.advance(seconds: 91) }
        let report = try lapsed.bench.executor.execute(lapsed.order).report
        #expect(report.verdict == .unableToVerify && report.doubts == [.authority] && report.exitCode == 0)
        #expect(lapsed.bench.executor.attempts.attempts.map(\.outcome) == [.infrastructureInconclusive])
    }

    @Test func unconfirmedCleanupQuarantinesTheWorkerForTheNextOrder() throws {
        let scratch = try Scratch()
        var script = Script(tests: Fixture.passing)
        script.processExited = false
        let held = try prepare(scratch, script: script)
        #expect(try held.bench.executor.execute(held.order).report.cleanupConfirmed == false)
        // The place is still taken, so no second reservation exists to order against.
        let next = Fixture.binding(2, generation: 2)
        #expect(held.bench.ask(next).state == .refused)
        #expect(refused(held.bench, Fixture.order(held.package, next)) == .notReserved && held.bench.runner.calls == 1)
        // Someone stops the simulator and the controller releases the old reservation: the place frees, but
        // Core still holds this Worker's cleanup as unconfirmed, so the next order is refused there.
        _ = held.bench.simulator.shutdown(held.udid, log: URL(fileURLWithPath: held.evidence + "/later-shutdown.log"))
        #expect(held.bench.ask(held.binding, .release(ticket: try #require(held.ticket))).state == .released)
        #expect(held.bench.ask(next).state == .admitted)
        #expect(refused(held.bench, Fixture.order(held.package, next)) == .authority(.workerQuarantined) && held.bench.runner.calls == 1)
        #expect(held.bench.executor.attempts.workers.map(\.quarantined) == [true])
    }

    // MARK: Reading what came back

    @Test func aReturnedResultIsReadAgainstWhatWasAdmittedAndNeverUpgraded() throws {
        struct Case {
            let name: String
            var script: Script
            let verdict: ExecutionVerdict
            let doubts: Set<ExecutionDoubt>
        }
        func script(_ tests: [ResultTest] = Fixture.passing, exit: Int = 0, parse: ResultParseState = .parsed, exited: Bool = true,
                    invocation: (@Sendable (inout [String: Any]) -> Void)? = nil, record: (@Sendable (inout UnitRunRecord) -> Void)? = nil) -> Script {
            var script = Script(tests: tests, exitCode: exit, parseState: parse, processExited: exited)
            if let invocation { script.invocation = invocation }
            if let record { script.record = record }
            return script
        }
        let failing = [Fixture.test("testAdmitsOneSimulator()"), Fixture.test("testKeepsItsTicket()", .failed)]
        let other = ArtifactDigest(content: Data("another manifest".utf8))
        let stranger = QualifiedProcessIdentity(machine: AdmissionFixture.source.machine, bootGeneration: AdmissionFixture.identifier(0xB007_0000, 1), processID: 4243, startNanoseconds: 1)
        let cases = [
            // The verifier's three outcomes.
            Case(name: "passed", script: script(), verdict: .testsPassed, doubts: []),
            Case(name: "failed", script: script(failing, exit: 1), verdict: .testsFailed, doubts: []),
            Case(name: "failed teardown with no failed case", script: script(exit: 1), verdict: .testsFailed, doubts: []),
            Case(name: "failed beside missing collection and a process that never left",
                 script: script([], exit: 1, parse: .unparseable, exited: false), verdict: .testsFailed, doubts: [.collection, .noTests, .bundles, .cleanup]),
            Case(name: "unable to verify", script: script(exit: 2), verdict: .unableToVerify, doubts: []),
            Case(name: "an exit code outside the three", script: script(record: { $0.exitCode = 7 }), verdict: .unableToVerify, doubts: [.exitCode]),
            // A claimed pass that is not one.
            Case(name: "no test ran", script: script(record: { $0.receipt = remade($0.receipt, tests: []) }),
                 verdict: .unableToVerify, doubts: [.noTests]),
            Case(name: "every test in the bundle skipped", script: script(Fixture.passing.map { .init(identity: $0.identity, outcome: .skipped) }),
                 verdict: .unableToVerify, doubts: [.allSkipped]),
            Case(name: "the expected bundle is missing", script: script(record: { $0.receipt = remade($0.receipt, bundlePaths: []) }),
                 verdict: .unableToVerify, doubts: [.bundles]),
            Case(name: "a bundle nobody admitted", script: script(Fixture.passing + [Fixture.test("testElsewhere()", bundle: "Other.app")]),
                 verdict: .unableToVerify, doubts: [.bundles]),
            Case(name: "collection incomplete", script: script(record: { $0.receipt = remade($0.receipt, parseState: .missing) }),
                 verdict: .unableToVerify, doubts: [.collection]),
            Case(name: "the same test twice", script: script(Fixture.passing + [Fixture.passing[0]]), verdict: .unableToVerify, doubts: [.collection]),
            Case(name: "a failed test beside exit 0", script: script(failing), verdict: .unableToVerify, doubts: [.contradiction]),
            Case(name: "cleanup reported unconfirmed", script: script(record: { $0.cleanupConfirmed = false }), verdict: .unableToVerify, doubts: [.cleanup]),
            Case(name: "cleanup claimed for a process that never left",
                 script: script(exited: false, record: { $0.cleanupConfirmed = true; $0.exitCode = 0 }), verdict: .unableToVerify, doubts: [.cleanup]),
            // A result that is not this attempt's: neither its pass nor its failure counts.
            Case(name: "another attempt's failure", script: script(failing, exit: 1, record: {
                let attempt = $0.receipt.attempt
                $0.receipt = remade($0.receipt, attempt: .init(run: attempt.run, partitionID: attempt.partitionID, generation: 9))
            }), verdict: .unableToVerify, doubts: [.attempt]),
            Case(name: "another process's receipt", script: script(record: { $0.receipt = remade($0.receipt, owner: stranger) }),
                 verdict: .unableToVerify, doubts: [.owner]),
            Case(name: "a receipt for another manifest", script: script(record: { $0.receipt = remade($0.receipt, manifestDigest: other) }),
                 verdict: .unableToVerify, doubts: [.manifest]),
            Case(name: "a result for another manifest", script: script(record: { $0.manifestDigest = other }), verdict: .unableToVerify, doubts: [.manifest]),
            Case(name: "a result for another seal", script: script(failing, exit: 1, record: { $0.provenanceDigest = other }), verdict: .unableToVerify, doubts: [.manifest]),
            Case(name: "another candidate", script: script(record: { $0.receipt = remade($0.receipt, candidateTree: "fixture-tree-9999") }),
                 verdict: .unableToVerify, doubts: [.work]),
            Case(name: "another environment", script: script(record: {
                let base = $0.receipt.environment
                $0.receipt = remade($0.receipt, environment: ArtifactEnvironment(sdk: base.sdk, architecture: base.architecture, xcodeVersion: base.xcodeVersion,
                    xcodeBuild: "18C100", runtimeIdentifier: base.runtimeIdentifier, runtimeBuild: base.runtimeBuild, modelIdentifier: base.modelIdentifier,
                    verifierVersion: base.verifierVersion))
            }), verdict: .unableToVerify, doubts: [.work]),
            Case(name: "another selection", script: script(record: { $0.isolation = ["Other.app"] }), verdict: .unableToVerify, doubts: [.selection]),
            Case(name: "a selection named twice", script: script(record: { $0.isolation = ["Fixture.app", "Fixture.app"] }), verdict: .unableToVerify, doubts: [.selection]),
            Case(name: "a result directory elsewhere", script: script(record: { $0.resultDirectory = $0.resultDirectory.deletingLastPathComponent() }),
                 verdict: .unableToVerify, doubts: [.location]),
            Case(name: "an invocation with something extra", script: script(invocation: { $0["extra"] = "-only-testing:Other" }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "an invocation outside the owned roots", script: script(failing, exit: 1, invocation: { $0["arena"] = "/private/tmp/elsewhere" }),
                 verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "an invocation of another package", script: script(invocation: {
                $0["xctestrun"] = ($0["xctestrun"] as? String ?? "") + ".other"
            }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "old cache location", script: script(invocation: {
                $0["xctestrun"] = "/cache/objects/package/payload/Fixture.xctestrun"
            }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "wrong suites", script: script(invocation: { $0["suites"] = ["Other/Tests"] }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "missing suites", script: script(invocation: { $0["suites"] = nil }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "malformed suites", script: script(invocation: { $0["suites"] = "[]" }), verdict: .unableToVerify, doubts: [.invocation]),
            Case(name: "no invocation record", script: script(record: { unlink($0.resultDirectory.path + "/invocation.json") }), verdict: .unableToVerify, doubts: [.invocation]),
            // Evidence that is not where the result says.
            Case(name: "no raw result", script: script(record: { ArtifactTree.remove($0.resultDirectory.path + "/test.xcresult") }), verdict: .unableToVerify, doubts: [.rawResult]),
            Case(name: "no log", script: script(failing, exit: 1, record: { unlink($0.resultDirectory.path + "/test.log") }), verdict: .testsFailed, doubts: [.log]),
        ]
        let scratch = try Scratch()
        for example in cases {
            let ready = try prepare(scratch, script: example.script)
            let result = try ready.bench.executor.execute(ready.order)
            #expect(result.report.verdict == example.verdict, "\(example.name)")
            #expect(Set(result.report.doubts) == example.doubts && result.report.doubts.count == example.doubts.count, "\(example.name): \(result.report.doubts)")
            // Core hears the same outcome, and a pass only when this Worker's own reading is a pass.
            let outcome: AttemptOutcome = example.verdict == .testsPassed ? .succeeded : example.verdict == .testsFailed ? .testFailed : .infrastructureInconclusive
            #expect(ready.bench.executor.attempts.attempts.map(\.outcome) == [outcome], "\(example.name)")
            let cleaned = !example.doubts.contains(.cleanup)
            #expect(result.report.cleanupConfirmed == cleaned && ready.bench.executor.attempts.attempts.map(\.cleanup) == [cleaned ? .confirmed : .unconfirmed], "\(example.name)")
            #expect(result.report.stage == .finished && ready.bench.runner.calls == 1 && result.report.tests == result.receipt.tests, "\(example.name)")
        }
    }

    // MARK: A process that never left, and an adapter that refused

    @Test func aRunWhoseProcessNeverLeftStopsNothingReleasesNothingAndKeepsItsEvidence() throws {
        let scratch = try Scratch()
        var script = Script(tests: Fixture.passing)
        script.processExited = false
        let held = try prepare(scratch, script: script)
        let result = try held.bench.executor.execute(held.order)
        #expect(result.report.verdict == .unableToVerify && result.report.exitCode == 2 && result.report.doubts == [.cleanup])
        #expect(result.report.cleanupConfirmed == false && result.report.tests == Fixture.passing)
        // The simulator it may still be using is left alone, the place stays reserved and the package stays referenced.
        #expect(held.bench.simulator.stopped.isEmpty && held.bench.backend.requests.map { $0["operation"] } == ["acquire", "poll"])
        #expect(held.bench.coordinator.snapshot().records.map(\.state) == [.admitted] && held.bench.coordinator.snapshot().reserved == 1)
        #expect(held.bench.cache.isPinned(held.package.offer.manifestDigest))
        // Every record it left is still there, and no shutdown was logged because none was asked for.
        #expect(names(held.evidence) == ["invocation.json", "selection.json", "test.log", "test.xcresult"])
        #expect(names(held.bench.roots.arena.path) == [held.name])
        let attempt = try #require(held.bench.executor.attempts.attempts.first)
        #expect(attempt.outcome == .infrastructureInconclusive && attempt.cleanup == .unconfirmed)
        #expect(held.bench.executor.attempts.workers.map(\.quarantined) == [true])

        // A simulator the backend will not confirm as down stays held even though its stop was asked for.
        let unconfirmed = try prepare(scratch)
        unconfirmed.bench.backend.answer { request in
            guard request["operation"] == "release", let token = request["token"] else { return nil }
            let reply: [String: Any] = ["state": "quarantined", "token": token, "udid": Fixture.binding().resource.localResourceID,
                                        "blockers": ["owned simulator shutdown not confirmed"]]
            return reply
        }
        let second = try unconfirmed.bench.executor.execute(unconfirmed.order)
        #expect(second.report.verdict == .unableToVerify && second.report.cleanupConfirmed == false && second.report.doubts == [.cleanup])
        #expect(unconfirmed.bench.simulator.stopped == [unconfirmed.udid])
        #expect(unconfirmed.bench.coordinator.snapshot().records.map(\.state) == [.quarantined] && unconfirmed.bench.coordinator.snapshot().reserved == 1)
        #expect(unconfirmed.bench.coordinator.snapshot().records.first?.diagnostics == ["owned simulator shutdown not confirmed"])
    }

    @Test func anAdapterThatRefusesIsReportedAsRefusedAndNothingIsAssumedFree() throws {
        let scratch = try Scratch()
        var script = Script(tests: Fixture.passing)
        script.refuses = true
        let ready = try prepare(scratch, script: script)
        #expect(refused(ready.bench, ready.order) == .adapter)
        let status = ready.bench.executor.status
        #expect(status.stage == .refused && status.refusal == "adapter" && status.verdict == nil && status.tests.isEmpty)
        #expect(status.cleanupConfirmed == false && status.rawResult == nil)
        #expect(ready.bench.runner.calls == 1 && ready.bench.simulator.stopped.isEmpty && names(ready.bench.roots.evidence.path).isEmpty)
        #expect(ready.bench.coordinator.snapshot().records.map(\.state) == [.admitted] && ready.bench.backend.requests.map { $0["operation"] } == ["acquire"])
        let attempt = try #require(ready.bench.executor.attempts.attempts.first)
        #expect(attempt.outcome == .infrastructureInconclusive && attempt.cleanup == .unconfirmed && attempt.phase == .finished)

        // A reservation the backend no longer grants gives the adapter no claim, so it starts nothing.
        let changed = try prepare(scratch)
        changed.bench.backend.answer { request in
            guard request["operation"] == "poll" else { return nil }
            let reply: [String: Any] = ["state": "granted", "token": "00000000-0000-0000-0000-0000000000ff", "udid": Fixture.binding().resource.localResourceID]
            return reply
        }
        #expect(refused(changed.bench, changed.order) == .adapter && changed.bench.runner.claims.isEmpty)
        #expect(names(changed.evidence) == ["invocation.json", "selection.json"] && changed.bench.simulator.stopped.isEmpty)
        #expect(changed.bench.coordinator.snapshot().records.map(\.state) == [.admitted])
    }

    @Test func oneAttemptAtATimeAndTheOwnerAnswersOnlyForTheOneRunning() throws {
        let scratch = try Scratch()
        let hook = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.during = { hook.value?() }
        let ready = try prepare(scratch, script: script)
        let bench = ready.bench, order = ready.order
        let second = Box<ExecutionRefusal?>(nil), shown = Box<ExecutionReport?>(nil), strangers = Box(0), mine = Box(false)
        let other = Fixture.binding(2)
        hook.value = {
            do { _ = try bench.executor.execute(order) } catch { second.value = error as? ExecutionRefusal }
            shown.value = bench.executor.status
            let questions: [() throws -> Void] = [{ _ = try bench.executor.currentExecution(for: other) }, { _ = try bench.executor.currentAdmission(for: other) },
                                                  { _ = try bench.executor.finishExecution(for: other, processExited: true) }]
            for question in questions { do { try question() } catch { strangers.value += 1 } }
            // A process the adapter cannot vouch for: the owner stops and releases nothing, and says so.
            mine.value = (try? bench.executor.finishExecution(for: ready.binding, processExited: false)) == false
        }
        let result = try bench.executor.execute(order)
        // The second order was refused without disturbing what is shown for the first, or starting anything.
        #expect(second.value == .busy && shown.value?.stage == .running && shown.value?.refusal == nil)
        #expect(ExecutionRefusal.busy.label == "Another attempt is running" && strangers.value == 3 && mine.value)
        #expect(bench.runner.calls == 1 && result.report.verdict == .testsPassed && bench.simulator.stopped == [ready.udid])
        #expect(bench.executor.attempts.attempts.count == 1 && bench.cache.snapshot().pinned.isEmpty)
    }

    // MARK: The coordinator's view for the execution owner

    @Test func claimAndFinishLeaveTheControllersSequenceAloneAndAFailedExchangeFences() throws {
        let down = Box(false), titles = Box<[String?]>([])
        func make() -> (AdmissionCoordinator, FixtureLeaseBackend) {
            let backend = FixtureLeaseBackend(isDown: { _ in down.value })
            return (AdmissionCoordinator(source: AdmissionFixture.source, generation: AdmissionFixture.generation, open: { backend },
                                         holdService: { titles.value.append($0); return true }), backend)
        }
        func request(_ binding: AdmissionBinding, _ sequence: UInt64, _ action: AdmissionAction) -> AdmissionRequest { .init(binding: binding, sequence: sequence, action: action) }
        let binding = Fixture.binding()
        let (coordinator, backend) = make()
        // Nothing is claimed for a reservation that does not exist yet.
        #expect(throws: AdmissionFailure.unavailable) { try coordinator.claim(for: binding) }
        #expect(coordinator.finish(binding) == .unknown && backend.requests.isEmpty)
        let ticket = try #require(coordinator.handle(request(binding, 1, .acquire(label: "Unit")), requestID: UUID(), origin: .controller).ticket)
        // The claim is the backend's own current line, original token included, asked again now.
        let claim = try LeaseReply.decode(try coordinator.claim(for: binding))
        #expect(claim.state == .granted && claim.token == "00000000-0000-0000-0000-000000000001" && claim.udid == binding.resource.localResourceID)
        #expect(claim.owner?.pid == backend.identity.process_id && backend.requests.map { $0["operation"] } == ["acquire", "poll"])
        // The private token is not the visible ticket and is in no record.
        let exported = String(decoding: try JSONEncoder().encode(coordinator.snapshot()), as: UTF8.self)
        #expect(ticket.uuidString.lowercased() != claim.token && !exported.contains(claim.token!))
        // Same identity, different attempt or resource: not this reservation.
        let impostor = AdmissionBinding(attempt: Fixture.binding(generation: 2).attempt, backendAttemptID: binding.backendAttemptID, resource: binding.resource)
        #expect(throws: AdmissionFailure.unavailable) { try coordinator.claim(for: impostor) }
        #expect(coordinator.finish(impostor) == .unknown && backend.requests.count == 2)
        // The controller's own next request is still its second: the claim used none of its sequence.
        #expect(coordinator.handle(request(binding, 2, .poll(ticket: ticket)), requestID: UUID(), origin: .controller).state == .admitted)

        // A reply that is no longer this reservation is no claim, and it changes nothing held.
        for wrong in [["token": "00000000-0000-0000-0000-0000000000ff"], ["udid": AdmissionFixture.identifier(0x51D0_0000, 9).uuidString], ["pid": "99"], ["state": "queued"]] {
            backend.answer { asked in
                guard asked["operation"] == "poll" else { return nil }
                var reply: [String: Any] = ["state": wrong["state"] ?? "granted", "token": wrong["token"] ?? "00000000-0000-0000-0000-000000000001",
                                            "udid": wrong["udid"] ?? binding.resource.localResourceID]
                if wrong["state"] == "queued" { reply["order"] = 1; reply["position"] = 1 }
                if wrong["pid"] != nil {
                    reply["owner"] = ["machine_id": "fixture-host", "execution_uid": 501, "boot_session_id": "fixture-boot", "pid": 99, "process_start": "fixture-start"] as [String: Any]
                }
                return reply
            }
            #expect(throws: AdmissionFailure.ownership) { try coordinator.claim(for: binding) }
            #expect(coordinator.snapshot().current && coordinator.snapshot().reserved == 1)
        }
        backend.answer(nil)

        // Giving it back before the simulator is confirmed down stays held and says why.
        #expect(coordinator.finish(binding) == .quarantined && coordinator.snapshot().reserved == 1)
        #expect(coordinator.snapshot().records.first?.diagnostics == ["owned simulator shutdown not confirmed"])
        #expect(throws: AdmissionFailure.unavailable) { try coordinator.claim(for: binding) }
        // A release answered for another token is not this reservation's release.
        backend.answer { asked in
            guard asked["operation"] == "release" else { return nil }
            let reply: [String: Any] = ["state": "released", "token": "00000000-0000-0000-0000-0000000000ff", "udid": binding.resource.localResourceID]
            return reply
        }
        #expect(coordinator.finish(binding) == .unknown && coordinator.snapshot().records.map(\.state) == [.quarantined])
        backend.answer(nil)
        down.value = true
        #expect(coordinator.finish(binding) == .released && coordinator.snapshot().reserved == 0 && titles.value.last == .some(nil))
        #expect(coordinator.finish(binding) == .unknown && backend.requests.filter { $0["operation"] == "release" }.count == 3)
        // The controller's sequence is where it left it: its third request is in order, and finds the reservation finished.
        let late = coordinator.handle(request(binding, 3, .release(ticket: ticket)), requestID: UUID(), origin: .controller)
        #expect(late.state == .refused && late.diagnostics == ["Reservation already finished"])

        // A failed exchange closes the backend for this service lifetime; what it holds stays held.
        for operation in ["claim", "finish"] {
            let (coordinator, backend) = make()
            #expect(coordinator.handle(request(binding, 1, .acquire(label: "Unit")), requestID: UUID(), origin: .controller).state == .admitted)
            backend.fail()
            if operation == "claim" { #expect(throws: AdmissionFailure.invalid) { try coordinator.claim(for: binding) } }
            else { #expect(coordinator.finish(binding) == .unknown) }
            #expect(!coordinator.snapshot().current && coordinator.snapshot().reserved == 1 && backend.closed == 1)
            #expect(coordinator.snapshot().records.first?.diagnostics == ["Admission backend exchange failed: unavailable"])
            let sent = backend.requests.count
            #expect(throws: AdmissionFailure.unavailable) { try coordinator.claim(for: binding) }
            #expect(coordinator.finish(binding) == .unknown && backend.requests.count == sent)
        }
        // A waiting reservation has nothing to claim or give back.
        let (waiting, queue) = make()
        queue.answer { asked in
            guard asked["operation"] == "acquire", let udid = asked["udid"] else { return nil }
            let reply: [String: Any] = ["state": "queued", "token": "00000000-0000-0000-0000-0000000000aa", "udid": udid, "order": 1, "position": 1]
            return reply
        }
        #expect(waiting.handle(request(binding, 1, .acquire(label: "Unit")), requestID: UUID(), origin: .controller).state == .waiting)
        #expect(throws: AdmissionFailure.unavailable) { try waiting.claim(for: binding) }
        #expect(waiting.finish(binding) == .unknown && queue.requests.count == 1)
        // The stand-in backend knows the four operations and nothing else.
        #expect(try LeaseReply.decode(try queue.exchange(Data(#"{"attempt_id":"x","operation":"poll"}"#.utf8))).state == .rejected)
        #expect(throws: AdmissionFailure.invalid) { try queue.exchange(Data("[]".utf8)) }
    }

    // MARK: The owned process runner

    @Test func theProcessRunnerStopsItsOwnGroupAndKeepsTheLog() async throws {
        let scratch = try Scratch()
        let root = scratch.root
        // The only command production code can make is the fixed stop of one named simulator.
        let udid = UUID()
        #expect(OwnedCommand.simulatorShutdown(udid) == .standIn("/usr/bin/xcrun", ["simctl", "shutdown", udid.uuidString]))

        // A command that ends by itself: its own status, both streams kept in a private log.
        let quick = try await offPool { try OwnedProcessRunner(grace: patience).run(.standIn("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"]), log: URL(fileURLWithPath: root + "/quick.log"), timeout: patience) }
        #expect(quick == OwnedProcessOutcome(exitStatus: 3, stopped: false, groupGone: true, truncated: false))
        let kept = String(decoding: try Data(contentsOf: URL(fileURLWithPath: root + "/quick.log")), as: UTF8.self)
        #expect(kept.contains("out") && kept.contains("err"))
        var info = stat()
        #expect(lstat(root + "/quick.log", &info) == 0 && info.st_mode & 0o777 == 0o600)
        // An existing log is never overwritten or appended to.
        #expect(throws: OwnedProcessFailure.evidence) { try OwnedProcessRunner().run(.standIn("/bin/sh", ["-c", "echo again"]), log: URL(fileURLWithPath: root + "/quick.log"), timeout: 20) }
        #expect(String(decoding: try Data(contentsOf: URL(fileURLWithPath: root + "/quick.log")), as: UTF8.self) == kept)
        // Something that cannot start leaves its empty log behind and says so.
        #expect(throws: OwnedProcessFailure.launch) { try OwnedProcessRunner().run(.standIn(root + "/no-such-tool", []), log: URL(fileURLWithPath: root + "/launch.log"), timeout: 20) }
        #expect(try Data(contentsOf: URL(fileURLWithPath: root + "/launch.log")).isEmpty)

        // Past its bound the whole group is stopped, the child it started included, and the log is kept.
        let started = Date()
        let stopped = try await offPool {
            try OwnedProcessRunner(grace: leaving).run(.standIn("/bin/sh", ["-c", "sleep 30 & echo child $!; wait"]), log: URL(fileURLWithPath: root + "/stopped.log"), timeout: leaving)
        }
        #expect(stopped.stopped && stopped.exitStatus == nil && stopped.groupGone && !stopped.truncated)
        // Sooner than the stand-in's own child would have ended by itself.
        #expect(Date().timeIntervalSince(started) < 30)
        let log = String(decoding: try Data(contentsOf: URL(fileURLWithPath: root + "/stopped.log")), as: UTF8.self)
        let child = try #require(Int32(log.replacingOccurrences(of: "child ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)))
        var childGone = false
        let until = Date().addingTimeInterval(patience)
        while !childGone, Date() < until { childGone = kill(child, 0) != 0 && errno == ESRCH; if !childGone { try await Task.sleep(nanoseconds: 10_000_000) } }
        #expect(child > 1 && childGone)
        // A group that ignores the polite signal is killed after the grace period.
        let stubborn = try await offPool {
            try OwnedProcessRunner(grace: leaving).run(.standIn("/bin/sh", ["-c", "trap '' TERM; echo ready; sleep 30"]), log: URL(fileURLWithPath: root + "/stubborn.log"), timeout: leaving)
        }
        #expect(stubborn.stopped && stubborn.exitStatus == nil && stubborn.groupGone)
        #expect(String(decoding: try Data(contentsOf: URL(fileURLWithPath: root + "/stubborn.log")), as: UTF8.self) == "ready\n")

        // Output is bounded and the cut is reported.
        let loud = try await offPool { try OwnedProcessRunner(grace: patience).run(.standIn("/usr/bin/head", ["-c", "1200000", "/dev/zero"]), log: URL(fileURLWithPath: root + "/loud.log"), timeout: patience) }
        #expect(loud.exitStatus == 0 && loud.truncated && loud.groupGone && !loud.stopped)
        #expect(try Data(contentsOf: URL(fileURLWithPath: root + "/loud.log")).count == OwnedProcessRunner.outputLimit)

        // The production stop, asked for a simulator that does not exist: it touches nothing, writes its
        // own log, and refuses to write over one.
        let stopper = SimulatorShutdown(timeout: patience)
        _ = try await offPool { stopper.shutdown(udid, log: URL(fileURLWithPath: root + "/shutdown.log")) }
        #expect(FileManager.default.fileExists(atPath: root + "/shutdown.log"))
        #expect(!stopper.shutdown(udid, log: URL(fileURLWithPath: root + "/shutdown.log")))
    }

    // MARK: What a person sees

    @Test @MainActor func runningAndResultLabelsCoverEveryLocaleAndFixturesRenderAndExport() async throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let rows = ["Unit partition attempt", "Tests executed", "Passed", "Failed", "Skipped", "Failed tests", "Exit code", "Checks not met",
                    "Raw result", "Test log", "Cleanup confirmed", "Cleanup not confirmed", "Attempt generation",
                    "Fixture — recorded invocation, no Xcode run"]
        let labels = rows + ExecutionStage.allCases.map(\.label) + ExecutionVerdict.allCases.map(\.label) + ExecutionRefusal.labels
        #expect(Set(labels).count == 37 && labels.count == 37)
        // Every refusal reads as one of the translated labels, its own or the artifact receiver's.
        let refusals: [ExecutionRefusal] = [.busy, .artifactNotAdmitted, .artifactChanged, .simulatorUI, .pointerUI, .physicalDevice, .selectionUnsupported,
                                            .workMismatch, .notReserved, .storage, .authority(.notActive), .authority(.admissionStopped), .journal, .adapter, .adapterUnavailable]
        #expect(refusals.map(\.label) == ExecutionRefusal.labels)
        #expect(ArtifactRefusalReason.labels.contains(ExecutionRefusal.capabilitiesUnknown.label) && ArtifactRefusalReason.labels.contains(ExecutionRefusal.eligibility(.xcodeMismatch).label))
        #expect(ExecutionRefusal.authority(.workerBusy).code == "workerBusy" && ExecutionRefusal.eligibility(.runtimeMismatch).code == "runtimeMismatch" && ExecutionRefusal.storage.code == "storage")
        #expect(ExecutionDoubt.allCases.filter(\.foreign) == [.attempt, .owner, .manifest, .work, .selection, .location, .invocation])
        for language in WorkerStrings.languages {
            for label in labels + ["Partition", "Candidate", "Plan", "Manifest hash", "Execution disabled", "Pinned artifacts"] + AdmissionState.allCases.map(\.label) {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label, "\(language): \(label)") }
            }
        }
        // Every fixture renders and every language renders, one of each at a time: other suites share
        // the main thread and some of their checks are timed.
        #expect(Fixture.names == ["passed", "failed", "inconclusive", "held", "refused"] && Fixture.names.count == WorkerStrings.languages.count)
        var replays: [String: Fixture.Replay] = [:]
        for (index, (name, language)) in zip(Fixture.names, WorkerStrings.languages).enumerated() {
            let replay = try Fixture.run(name, scratch: root)
            replays[name] = replay
            let image = try #require(NSBitmapImageRep(data: NativeExecutionCapture.png(replay: replay, language: language, dark: index % 2 == 1)))
            #expect(image.pixelsWide == 880 && image.pixelsHigh > 300)
            // A replay says what it is and carries no path on this Mac, and no backend token.
            let exported = String(decoding: try JSONEncoder().encode(replay), as: UTF8.self)
            #expect(!exported.contains(scratch.root) && !exported.contains("/Users/") && !exported.contains("/Volumes/") && !exported.contains("00000000-0000-0000-0000-000000000001"))
            #expect(replay.label == "recorded invocation, not an Xcode run" && !replay.executionEnabled && !replay.xcodeInvoked && replay.leftovers.isEmpty)
            await Task.yield()
        }
        let passed = try #require(replays["passed"]), failed = try #require(replays["failed"]), inconclusive = try #require(replays["inconclusive"])
        let held = try #require(replays["held"]), refused = try #require(replays["refused"])
        #expect(passed.report.verdict == .testsPassed && passed.report.count(.passed) == 3 && passed.reservation == .released && passed.cachePinned == 0)
        #expect(passed.simulatorsStopped == [Fixture.binding().resource.localResourceID] && passed.attemptOutcome == .succeeded && passed.attemptCleanup == .confirmed)
        #expect(passed.evidence == ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"])
        #expect(passed.invocation["xctestrun"]?.hasPrefix("<arena>/") == true && passed.invocation["xctestrun"]?.hasSuffix("/Install/Fixture.xctestrun") == true)
        #expect(passed.invocation["arena"]?.hasPrefix("<arena>/") == true && passed.invocation["result"]?.hasPrefix("<evidence>/") == true && passed.invocation.count == 6 && passed.invocation["suites"] == "[]")
        #expect(failed.report.verdict == .testsFailed && failed.report.count(.failed) == 1 && failed.report.exitCode == 1 && failed.attemptOutcome == .testFailed)
        #expect(failed.reservation == .released && failed.attemptCleanup == .confirmed)
        #expect(inconclusive.report.verdict == .unableToVerify && inconclusive.report.doubts.contains(.noTests) && inconclusive.report.exitCode == 2)
        #expect(inconclusive.attemptOutcome == .infrastructureInconclusive && inconclusive.reservation == .released)
        #expect(held.report.verdict == .unableToVerify && held.report.cleanupConfirmed == false && held.reservation == .admitted)
        #expect(held.simulatorsStopped.isEmpty && held.cachePinned == 1 && held.attemptCleanup == .unconfirmed)
        #expect(held.evidence == ["invocation.json", "selection.json", "test.log", "test.xcresult"])
        #expect(refused.report.stage == .refused && refused.report.refusal == "simulatorUI" && refused.report.verdict == nil && refused.invocation.isEmpty)
        #expect(refused.evidence.isEmpty && refused.attemptOutcome == nil && refused.simulatorsStopped.isEmpty && refused.reservation == .admitted)

        // The view on its own: nothing yet, a refusal, and more failures than it lists.
        let idle = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: ExecutionReport()).frame(width: 440))))
        var many = failed.report
        many.tests = (0..<12).map { Fixture.test("testNumber\($0)()", .failed) }
        many.doubts = [.cleanup, .log]; many.cleanupConfirmed = false
        let long = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: many, language: "ja").frame(width: 440))))
        let short = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: failed.report, language: "ja").frame(width: 440))))
        #expect(idle.pixelsHigh > 40 && long.pixelsHigh > short.pixelsHigh && AttemptDetailView.shownFailures == 8)
        #expect(Set(ExecutionVerdict.allCases.map(AttemptDetailView.symbol)).count == 3)

        let options = try WorkerOptions.parse(["--execution-fixture", "passed", "--execution-scratch", scratch.root])
        #expect(options.executionFixture == "passed" && options.executionScratch == scratch.root)
        for arguments in [["--execution-fixture", "live", "--execution-scratch", scratch.root], ["--execution-fixture", "passed"],
                          ["--execution-scratch", scratch.root], ["--execution-fixture", "passed", "--execution-scratch", "relative"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(arguments) }
        }
        try WorkerOptions.parse(["--execution-fixture", "held", "--execution-scratch", scratch.root, "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--execution-fixture", "failed", "--execution-scratch", scratch.root, "--language", "de", "--appearance", "dark", "--capture", "/dev/null"]).export()
        #expect(throws: (any Error).self) {
            try WorkerOptions.parse(["--execution-fixture", "passed", "--execution-scratch", scratch.root + "/missing", "--capture", "/dev/null"]).export()
        }
        #expect(throws: Fixture.Invalid.self) { try Fixture.run("live", scratch: root) }
        #expect(names(scratch.root).isEmpty)
    }
}

/// Exercise the same menu and encoded helper replies on ad hoc CI hosts.
/// The team-signed listener and client have a separate local test.
private final class ReplayTransport: ServiceTransport {
    let local: ServiceSupervisor
    init(_ local: ServiceSupervisor) { self.local = local }
    func snapshot() async throws -> ServiceSessionSnapshot {
        let bytes: Data = await withCheckedContinuation { result in local.snapshot { result.resume(returning: $0) } }
        return try JSONDecoder().decode(ServiceSessionSnapshot.self, from: bytes)
    }
    func localControl(_ action: String, expected: UUID?) async throws -> DrainStatus {
        let bytes: Data = await withCheckedContinuation { result in
            local.localControl(action: action, session: expected?.uuidString ?? "") { result.resume(returning: $0) }
        }
        return try JSONDecoder().decode(DrainStatus.self, from: bytes)
    }
    func close() {}
    func stopIfIdle() async throws -> Bool { false }
}

extension UnitExecutionTests {
    @MainActor func exerciseLocalStops() async throws {
        for action in [WorkerControl.stopAfterCurrentWork, .stopCurrentWork] {
            let scratch = try Scratch()
            try await pairedOrder(action == .stopCurrentWork ? .invalidated : .rejected, scratch: scratch, stopping: action)
            let storage = WorkerStorage.scratch(URL(fileURLWithPath: scratch.root))
            let restarted = try LocalControlFixture(storage, restarting: true)
            let file = try #require(storage.journal).appendingPathComponent(RecoveryJournal.fileName)
            func readRecord() throws -> RecoveryRecord {
                try JSONDecoder().decode(RecoveryRecord.self, from: Data(contentsOf: file))
            }
            let prior = try readRecord()
            let attempt = try #require(prior.attempts.last)
            let menu = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled),
                                         transport: ReplayTransport(restarted.local))
            await menu.refresh()
            menu.disconnect()
            await menu.refresh()
            #expect(try readRecord() == prior)
            #expect(attempt.cleanup == .confirmed && attempt.claim == .released)
            let evidence = try #require(storage.evidence).appendingPathComponent(attempt.binding.backendAttemptID.uuidString.lowercased())
            #expect(FileManager.default.fileExists(atPath: evidence.appendingPathComponent("invocation.json").path))
            print("MENU_RESTART", action, "mode", menu.session?.mode as Any, "work", menu.lastWork as Any,
                  "outcome", attempt.outcome as Any, "fence", attempt.fence as Any, "uploads", prior.receipts.map(\.stage))
            if action == .stopAfterCurrentWork {
                #expect(prior.admission == .draining && attempt.outcome == .testFailed && attempt.fence == nil)
                #expect(prior.receipts.last?.stage == .interrupted)
                #expect(!restarted.owner.canAdmit && menu.session?.mode == .draining && menu.controls == [.resume])
                #expect(restarted.owner.localControl("pause") == nil)
                await menu.request(.resume)
                #expect(menu.session?.mode == .accepting && restarted.owner.canAdmit)
                #expect(try readRecord().admission == nil)
            } else {
                #expect(prior.admission == nil && attempt.outcome == .infrastructureInconclusive && attempt.fence == .operatorStopped)
                #expect(prior.receipts.last?.stage == .withheld)
                #expect(restarted.owner.canAdmit && menu.session?.mode == .accepting)
                #expect(menu.lastWork?.verdict == .unableToVerify && !menu.controls.contains(.stopCurrentWork))
            }
        }
    }

    private enum Replay { case ordered, disabled, unavailable, invalidated, failed, changed, rejected, disconnected, empty }

    @MainActor func exercisePausedDelivery() async throws {
        for mode in [Replay.failed, .changed, .unavailable] {
            try await pairedOrder(mode, scratch: Scratch(), pausing: true)
        }
    }

    @MainActor func exerciseReceipts() async throws {
        for mode in [Replay.failed, .changed, .rejected, .disconnected, .empty, .invalidated] {
            try await pairedOrder(mode, scratch: Scratch())
        }
    }

    @Test @MainActor func revokingThePermissionFencesOnlyTheWorkItLaunchedAndAFailureStandsAfterIt() async throws {
        try await pairedOrder(.invalidated, scratch: Scratch(), revoking: true)
        try await pairedOrder(.failed, scratch: Scratch())
    }

    @Test func pairedSelectionAcceptsOnlyBoundedTargetAndClass() {
        #expect(PartitionExecutor.validSuite("App-1.Smoke/_Suite2"))
        for invalid in ["", "Target", "/Class", "Target/", "-arg/Class", "Target/Class/test", "Target/1",
                        "T/É", "T/*", "T/Name()", "T/" + String(repeating: "s", count: 257)] {
            #expect(!PartitionExecutor.validSuite(invalid))
        }
    }

    @Test @MainActor func pairedControlOrdersOneAdmittedCarve() async throws {
        for mode in [Replay.disabled, .unavailable, .ordered, .invalidated] {
            let scratch = try Scratch()
            try await pairedOrder(mode, scratch: scratch)
            if mode == .ordered {
                let storage = WorkerStorage.scratch(URL(fileURLWithPath: scratch.root))
                let permissions = UnitPermissionStore(directory: try scratch.owner(), installation: Fixture.localOwner.machine.installationID,
                                                      now: { Date(timeIntervalSince1970: 1_800_000_000) }, enrolled: { true })
                let restarted = try ServiceAuthority(storage: storage, owner: Fixture.restartedOwner, permissions: permissions)
                let authority = try #require(restarted.supervisor)
                let key = try #require(authority.journaled.first?.orderID)
                let second = Fixture.binding(3, partition: "unit-a", controller: PairingFixture.peer.identity, run: 3)
                #expect(authority.begin(second.attempt, binding: second, manifestDigest: String(repeating: "a", count: 64),
                                        orderID: key) == .journal)
                #expect(authority.journaled.count == 1)
                // The permission it ran under is still spent after the restart.
                #expect(restarted.permission("status").state == .consumed)
                #expect(try permissions.current()?.consumedBy == authority.journaled.first?.orderID)
            }
        }
    }

    @MainActor private func pairedOrder(_ mode: Replay, scratch: Scratch, pausing: Bool = false, stopping: WorkerControl? = nil,
                                        revoking: Bool = false) async throws {
        let storage = WorkerStorage.scratch(URL(fileURLWithPath: scratch.root))
        let cache = try ArtifactCache(root: #require(storage.cache))
        let peer = PairingFixture.peer
        let worker = WorkerIdentity(machine: Fixture.localOwner.machine, instanceID: UUID())
        let session = ProductSession(controller: peer.identity, presentationID: UUID(), worker: worker.machine)
        let binding = Fixture.binding(partition: "unit-a", controller: peer.identity)
        let carve = ArtifactPartition(identifier: "unit-a", kind: .simulatorUnit, bundlePaths: ["Fixture.app"],
                                      testIdentifiers: ["FixtureTests/Suite"], excludedTestIdentifiers: [], isResidual: false)
        let package = try ArtifactPackageFixture.makePackage(partition: carve)
        let envelope = Fixture.order(package, binding).envelope
        let digest = package.offer.manifestDigest
        // The owner's permission is installed through the service's own setup path, never handed to it.
        let now = Box(Date(timeIntervalSince1970: 1_800_000_000))
        let permissions = try UnitPermissionStore(directory: scratch.owner(), installation: worker.machine.installationID,
                                                  now: { now.value }, enrolled: { true })
        func grant(_ change: (inout [String: Any], inout [String: Any]) -> Void = { _, _ in }) throws -> Data {
            try Self.permissionRequest(envelope: envelope, digest: digest, installation: worker.machine.installationID,
                                       notAfter: now.value.addingTimeInterval(3600), change: change)
        }
        let simulator = RecordedSimulator()
        let backend = FixtureLeaseBackend(isDown: { _ in true }, queues: true)
        let admission = AdmissionService(coordinator: .init(source: AdmissionFixture.source, open: { backend }))
        let child = try PairedChildReplay(binding, package: package, storage: storage)
        let stopped = FixtureCounter()
        let entered = Box(false), resume = DispatchSemaphore(value: 0)
        let recorded = RecordedUnitRunner(.init(tests: Fixture.passing, during: {
            entered.value = true
            _ = resume.wait(timeout: .now() + 10)
        }, stop: { stopped.add(); return true }))
        let runner: any UnitRunning
        switch mode {
        case .unavailable: runner = UnitExecutorChild(open: { throw UnitAdapterFailure.unavailable(.notPrepared) })
        case .invalidated: runner = recorded
        case .failed, .changed, .rejected, .disconnected:
            var failure = RecordedUnitRunner.Script(tests: [Fixture.test("Suite/testFails()", .failed)], exitCode: 1)
            if pausing || stopping != nil {
                failure.during = {
                    entered.value = true
                    _ = resume.wait(timeout: .now() + 10)
                }
            }
            recorded.rescript(failure)
            runner = recorded
        case .empty:
            recorded.rescript(.init())
            runner = recorded
        default: runner = child.runner
        }
        let service = try ServiceAuthority(storage: storage, owner: Fixture.localOwner, clock: FixtureClock(),
            permissions: permissions, runner: runner, simulator: simulator)
        if mode != .disabled {
            let permitted = try service.permission("permit", payload: grant())
            #expect(permitted.outcome == .permitted && permitted.state == .ready && permitted.refusal == nil)
        }
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let pending = try store.propose(peer: peer, binding: Data(repeating: 7, count: 64))
        try store.approve(token: pending.token)
        let dialer = ControllerFixtureDialer()
        dialer.controlBytes = Data() // supply the complete stream, without the default heartbeat
        let connection = ControllerConnection(store: store, dialer: dialer, worker: worker)
        defer { connection.close() }
        let pairing = PairingService(store: store, dialer: dialer, worker: worker, identity: PairingFixture.identity())
        let exits = FixtureCounter()
        let local = ServiceSupervisor { exits.add() }
        let menu = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: ReplayTransport(local))
        ServiceAuthority.connect(pairing, authority: service, admission: admission, local: local,
                                 capabilities: { ArtifactPackageFixture.capabilities })
        admission.blockers = { service.drain?.blockers() ?? [] }
        admission.send = { try await connection.sendAdmission($0) }
        try await connection.reconnect(.init(host: "fixture.invalid", port: 4433))
        let lane = try connection.productLane(cache: cache)
        defer { lane.cancel() }
        func send(_ minor: UInt16, _ operation: ControlOperation, id: UUID = UUID()) async throws {
            dialer.first().feed(try ControlFrameCodec.encode(.init(version: .init(minor: minor), requestID: id,
                                                                  operation: operation)))
            try await pairing.onControl(connection.receiveControl(), lane)
        }

        #expect(service.localControl("pause") == nil)
        try await send(3, .presentController(peer.identity), id: session.presentationID)
        let drain = try #require(service.drain)
        func settled(uploads: Int) async throws {
            for _ in 0..<500 where drain.settlementCounts.collections == 0 || drain.settlementCounts.uploads < uploads {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(service.drain === drain)
            #expect(drain.settlementCounts.collections == 1)
            #expect(drain.settlementCounts.uploads == uploads)
            print("LOCAL_CONTROL", mode, "collected", drain.settlementCounts.collections,
                  "upload outcomes", drain.settlementCounts.uploads)
        }
        func framed(_ data: Data) -> Data { withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data }
        var bytes = try framed(JSONEncoder().encode(package.header))
        for member in package.header.members { bytes.append(try #require(package.bytes(member.path))) }
        dialer.last().feed(framed(bytes))
        let offer = try ProductOffer(session: session, manifest: package.manifest, evidence: #require(package.offer.remoteEvidence),
            byteCount: UInt64(bytes.count), packageDigest: ArtifactDigest(content: bytes))
        try await send(4, .productOffer(offer))
        #expect(service.work == ServiceWork(partition: carve.identifier, title: nil, stage: .transfer))
        let delivery = try #require(lane.delivery)
        _ = try await delivery.value
        #expect(service.work == nil)
        guard case .productAcknowledgement(let ack) = dialer.first().frames().last?.operation else {
            Issue.record("Missing product acknowledgement"); return
        }
        let object = try #require(cache.lookup(digest))
        let other = Fixture.binding(2, run: 2)
        let held = admission.coordinator.handle(.init(binding: other, sequence: 1, action: .acquire(label: "local")),
                                               requestID: UUID(), origin: .local)
        try #require(held.state == .admitted)
        func request(_ sequence: UInt64, _ action: AdmissionAction) async throws {
            try await send(2, .admissionRequest(.init(binding: binding, sequence: sequence, action: action)))
        }
        let suppliedTitle = "Suite — 原文 [A]"
        try await request(1, .acquire(label: suppliedTitle))
        let waiting = try #require(admission.snapshot().records.last)
        try #require(waiting.state == .waiting)
        let ticket = try #require(waiting.ticket)
        let key = UUID()
        func order(_ candidate: String? = nil, _ target: AdmissionBinding? = nil) -> UnitOrder {
            .init(binding: target ?? binding, acknowledgement: ack, candidateTree: candidate ?? package.manifest.candidateTree,
                  plan: package.manifest.plan, configuration: package.manifest.configuration, partition: carve)
        }
        let operation = ControlOperation.unitOrder(order())
        // Every binding the permission makes is checked against the order itself, on this installation, at this time.
        let granted = try UnitPermission.decode(grant(), record: false)
        #expect(granted.refusal(for: order(), on: worker.machine, at: now.value) == nil)
        #expect(granted.refusal(for: order(), on: peer.identity.machine, at: now.value) == .wrongWorker)
        #expect(granted.refusal(for: order(), on: worker.machine, at: granted.notAfter) == .expired)
        #expect(granted.refusal(for: order("changed"), on: worker.machine, at: now.value) == .wrongTree)
        #expect(granted.refusal(for: order(nil, Fixture.binding(generation: 2, partition: "unit-a", controller: peer.identity)),
                                on: worker.machine, at: now.value) == .wrongAttempt)
        for (change, refusal) in [
            ({ (_: inout [String: Any], record: inout [String: Any]) in record["kind"] = WorkKind.simulatorUI.rawValue }, UnitPermission.Refusal.wrongKind),
            ({ (envelope: inout [String: Any], _: inout [String: Any]) in envelope["repository"] = ["key": ""] }, .wrongRepository),
            ({ (_: inout [String: Any], record: inout [String: Any]) in record["manifestDigest"] = String(repeating: "b", count: 64) }, .wrongProduct),
            ({ (_: inout [String: Any], record: inout [String: Any]) in record["consumedBy"] = UUID().uuidString }, .consumed)
        ] as [((inout [String: Any], inout [String: Any]) -> Void, UnitPermission.Refusal)] {
            let other = try UnitPermission.decode(grant(change), record: true)
            #expect(other.refusal(for: order(), on: worker.machine, at: now.value) == refusal)
        }
        let ui = UnitOrder(binding: binding, acknowledgement: ack, candidateTree: package.manifest.candidateTree,
            plan: package.manifest.plan, configuration: package.manifest.configuration,
            partition: .init(identifier: carve.identifier, kind: .simulatorUI, bundlePaths: carve.bundlePaths,
                             testIdentifiers: carve.testIdentifiers, excludedTestIdentifiers: [], isResidual: false))
        await #expect(throws: FrameRejection.malformed) { try await send(5, .unitOrder(ui)) }
        let missing = ProductOffer(session: session, manifest: package.manifest,
            evidence: .init(manifestDigest: digest, relocationVerified: false, simulatorUIVerified: false),
            byteCount: offer.byteCount, packageDigest: offer.packageDigest)
        await #expect(throws: FrameRejection.malformed) { try await send(4, .productOffer(missing)) }
        if mode == .disabled {
            await #expect(throws: UnitPermission.Refusal.missing) { try await send(5, operation, id: key) }
        } else {
            // Permitted, but no reservation is admitted yet: nothing is spent.
            await #expect(throws: PairingFailure.wrongOperation) { try await send(5, operation, id: key) }
            #expect(service.permission("status").state == .ready)
        }
        try await request(2, .poll(ticket: ticket))
        try await send(3, .renewAttempt(binding.attempt, sequence: 1))
        #expect(admission.snapshot().records.last?.ticket == ticket)
        #expect(admission.coordinator.finish(other) == .released)
        try await request(3, .poll(ticket: ticket))
        #expect(admission.snapshot().records.last?.state == .admitted)
        #expect(admission.snapshot().records.last?.ticket == ticket)
        if mode == .ordered {
            // This time the reservation supplied its title before the transfer.
            let transfer = UUID()
            service.receiving(carve.identifier, request: transfer)
            service.received(UUID())
            #expect(service.work == ServiceWork(partition: carve.identifier, title: suppliedTitle, stage: .transfer))
            service.received(transfer)
        }
        if mode == .disabled {
            // No permission installed: the order, valid in every other way, launches nothing.
            await #expect(throws: UnitPermission.Refusal.missing) { try await send(5, operation, id: key) }
            #expect(service.execution == nil && service.supervisor?.journaled.isEmpty == true)
            #expect(service.permission("status") == PermissionReport(state: .none))
            print("PAIRED_ORDER no permission: refused missing, no execution")
            return
        }
        let prior = try ProductTransfer(request: ControlFrameCodec.encode(.init(version: .init(minor: 4),
            requestID: UUID(), operation: .productOffer(offer))), session: session)
        let otherAck = try prior.acknowledgement(for: digest, source: .cacheHit)
        let wrong = UnitOrder(binding: binding, acknowledgement: otherAck, candidateTree: package.manifest.candidateTree,
                              plan: package.manifest.plan, configuration: package.manifest.configuration, partition: carve)
        await #expect(throws: UnitOrderRejection.wrongAcknowledgement) { try await send(5, .unitOrder(wrong), id: key) }
        let stale = Fixture.binding(3, partition: "unit-a", controller: peer.identity)
        await #expect(throws: UnitOrderRejection.staleBinding) { try await send(5, .unitOrder(order(nil, stale)), id: key) }
        // A permission naming the changed candidate still cannot carry an order the product does not match.
        #expect(service.permission("permit", payload: try grant { envelope, _ in envelope["candidateTree"] = "changed" }).outcome == .permitted)
        await #expect(throws: ArtifactRejection.candidateMismatch) { try await send(5, .unitOrder(order("changed")), id: key) }
        #expect(service.permission("permit", payload: try grant()).state == .ready)
        #expect(service.execution == nil && simulator.stopped.isEmpty)
        print("PAIRED_ORDER changed candidate refused, no execution")
        if mode == .ordered {
            // Negative controls: each installed through the owner's path, each a valid order otherwise.
            let controls: [(String, Data, UnitPermission.Refusal)] = [
                ("wrong-tree", try grant { envelope, _ in envelope["candidateTree"] = "another-tree" }, .wrongTree),
                ("wrong-product", try grant { _, record in record["manifestDigest"] = String(repeating: "c", count: 64) }, .wrongProduct),
                ("superseded", try grant { envelope, _ in envelope["attemptGeneration"] = binding.attempt.generation + 1 }, .wrongAttempt)
            ]
            for (name, bytes, refusal) in controls {
                #expect(service.permission("permit", payload: bytes).outcome == .permitted)
                await #expect(throws: refusal) { try await send(5, operation, id: key) }
                print("PAIRED_ORDER", name, "permission refused", refusal.rawValue, "no execution")
            }
            #expect(service.permission("permit", payload: try grant()).outcome == .permitted)
            now.value = now.value.addingTimeInterval(3601)
            #expect(service.permission("status").state == .expired)
            await #expect(throws: UnitPermission.Refusal.expired) { try await send(5, operation, id: key) }
            print("PAIRED_ORDER expired permission refused, no execution")
            #expect(service.permission("revoke").outcome == .revoked)
            await #expect(throws: UnitPermission.Refusal.missing) { try await send(5, operation, id: key) }
            print("PAIRED_ORDER revoked permission refused missing, no execution")
            now.value = now.value.addingTimeInterval(-3601)
            #expect(service.execution == nil && service.supervisor?.journaled.isEmpty == true && simulator.stopped.isEmpty)
            let accepted = service.permission("permit", payload: try grant())
            #expect(accepted.outcome == .permitted && accepted.state == .ready)
        }
        try await send(5, operation, id: key)
        #expect(service.permission("status").state == .consumed)
        // Spent on this launch: the same permission cannot start another.
        await #expect(throws: UnitPermission.Refusal.consumed) { try await send(5, operation, id: UUID()) }
        let task = try #require(service.execution)
        if mode == .unavailable {
            await #expect(throws: ExecutionRefusal.adapterUnavailable) { try await task.value }
            try await settled(uploads: 0)
            #expect(service.work?.verdict == .unableToVerify)
            // The service's status keeps why, not only that the attempt gave no result (B-20).
            #expect(service.work?.refusal == "adapterUnavailable" && service.work?.adapterRefusal == nil)
            // No test ran: the Worker gave the reservation back itself and told the controller so, with the
            // refusal's category, instead of leaving it to renew an attempt that will never send evidence (B-24).
            #expect(simulator.stopped == [UUID(uuidString: binding.resource.localResourceID)!])
            #expect(admission.snapshot().records.last?.state == .released)
            var told: AttemptRefusalReport?
            for _ in 0..<500 {
                for frame in dialer.first().frames() { if case .attemptRefused(let report) = frame.operation { told = report } }
                if told != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(told == AttemptRefusalReport(orderID: key, attempt: binding.attempt, refusal: "adapterUnavailable",
                                                 cleanupConfirmed: true))
            return
        }
        if pausing {
            defer { resume.signal() }
            for _ in 0..<500 where !entered.value { try await Task.sleep(for: .milliseconds(10)) }
            try #require(entered.value)
            #expect(service.work == ServiceWork(partition: carve.identifier, title: suppliedTitle, stage: .testing))
            let paused = try #require(service.localControl("pause"))
            #expect(paused.activeAttempt == binding.attempt && paused.recorded && !service.canAdmit)
            try await send(3, .renewAttempt(binding.attempt, sequence: 1))
            #expect(service.localControl("status")?.phase == .paused)
        }
        if let stopping {
            defer { resume.signal() }
            for _ in 0..<500 where !entered.value { try await Task.sleep(for: .milliseconds(10)) }
            try #require(entered.value)
            await menu.refresh()
            try #require(menu.session?.activeAttempt == binding.attempt)
            await menu.request(stopping)
            #expect(menu.session?.recorded == true && exits.count == 0)
            if stopping == .stopAfterCurrentWork {
                #expect(menu.session?.mode == .draining && menu.session?.activeAttempt == binding.attempt)
                try await send(3, .renewAttempt(binding.attempt, sequence: 1))
            } else {
                #expect(menu.session?.mode == .accepting && menu.session?.activeAttempt == nil)
            }
        } else if revoking {
            defer { resume.signal() }
            for _ in 0..<500 where !entered.value { try await Task.sleep(for: .milliseconds(10)) }
            try #require(entered.value)
            // A new permission waits for the running attempt; revoking the one it runs under does not.
            #expect(service.permission("permit", payload: try grant()).refusal == .busy)
            let revoked = service.permission("revoke")
            #expect(revoked.outcome == .revoked && revoked.stopped == true && revoked.state == .none)
            #expect(service.permission("revoke") == PermissionReport(state: .none, outcome: .revoked))
            print("PAIRED_ORDER revoked while running: stopped", revoked.stopped as Any)
        } else if mode == .invalidated {
            defer { resume.signal() }
            for _ in 0..<500 where !entered.value { try await Task.sleep(for: .milliseconds(10)) }
            try #require(entered.value)
            try await request(4, .release(ticket: ticket))
            #expect(admission.snapshot().records.last?.state == .admitted)
            await #expect(throws: UnitPermission.Refusal.consumed) { try await send(5, operation, id: key) }
            try await send(3, .invalidateAttempt(binding.attempt))
        }
        let result = try await task.value
        #expect(service.work == ServiceWork(partition: carve.identifier, title: suppliedTitle,
                                            stage: .result, verdict: result.report.verdict))
        let entry = try #require(service.supervisor?.journaled.first)
        #expect(entry.orderID == key && entry.binding == binding && entry.claim == .released)
        #expect(service.supervisor?.journaled.count == 1)
        #expect(simulator.stopped == [UUID(uuidString: binding.resource.localResourceID)!])
        let invocation = try Data(contentsOf: result.directory.appendingPathComponent("invocation.json"))
        if mode == .invalidated {
            #expect(result.report.fence == (stopping == nil && !revoking ? .superseded : .operatorStopped) && result.report.verdict == .unableToVerify)
            #expect(recorded.calls == 1 && stopped.count == 1)
            try await ReceiptTests.awaitStage(.withheld, try #require(service.supervisor))
            #expect(exits.count == 0)
        } else if mode == .empty {
            #expect(result.report.verdict == .unableToVerify)
            try await ReceiptTests.awaitStage(.refused, try #require(service.supervisor))
            // A test ran and left nothing this Worker can offer as evidence: the controller is told the attempt
            // ended inconclusive, with cleanup confirmed, instead of renewing it until its deadline (B-28).
            var told: AttemptRefusalReport?
            for _ in 0..<500 {
                for frame in dialer.first().frames() { if case .attemptRefused(let report) = frame.operation { told = report } }
                if told != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            let ended = try #require(told)
            #expect(ended.orderID == key && ended.attempt == binding.attempt && ended.refusal == "inconclusive")
            #expect(ended.cleanupConfirmed && ended.adapterRefusal == nil)
            #expect(ended.detail?.contains("verdict unableToVerify") == true && ended.detail?.contains("/") == false)
            #expect(!dialer.first().frames().contains { $0.operation.kind == .evidenceOffer })
        } else if mode != .ordered {
            #expect(result.report.verdict == .testsFailed)
            if stopping == nil, !pausing {
                // Revoking after the test failed fences nothing and stops nothing again; the failure stands.
                let late = service.permission("revoke")
                #expect(late.outcome == .revoked && late.stopped == nil && late.state == .none)
                #expect(service.localControl("status")?.activeAttempt == nil && simulator.stopped.count == 1)
            }
            try await ReceiptTests.inspectFailure(service, lane: lane, connection: connection,
                dialer: dialer, store: store, worker: worker, order: order(), key: key, result: result,
                change: mode == .changed, reject: mode == .rejected, disconnect: mode == .disconnected)
            try await settled(uploads: mode == .rejected ? 1 : 2)
            if stopping == .stopAfterCurrentWork {
                for _ in 0..<500 where drain.status.phase != .stopped { try await Task.sleep(for: .milliseconds(10)) }
                #expect(exits.count == 1 && drain.settle().phase == .stopped)
            }
            if pausing {
                #expect(service.localControl("status")?.phase == .paused)
                #expect(service.localControl("resume")?.phase == .accepting)
            }
            #expect(recorded.calls == 1)
            return
        } else {
            try child.verify(binding, envelope: envelope, package: package, object: object)
            #expect(entry.processes == [Fixture.recordedProcess])
            #expect(result.report.verdict == .testsPassed)
            #expect(try String(contentsOf: result.directory.appendingPathComponent("test.log"), encoding: .utf8)
                    == "recorded unit invocation\n")
            print("PAIRED_ORDER", digest.sha256, String(decoding: invocation, as: UTF8.self))
            let authority = try #require(service.supervisor)
            for _ in 0..<1000 where !dialer.first().frames().contains(where: { $0.operation.kind == .evidenceOffer }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(dialer.first().frames().last?.operation.kind == .evidenceOffer)
            await #expect(throws: UnitPermission.Refusal.consumed) { try await send(5, operation, id: key) }
            lane.cancel()
            try await ReceiptTests.awaitStage(.interrupted, authority)
            return
        }
        await #expect(throws: revoking ? UnitPermission.Refusal.missing : .consumed) { try await send(5, operation, id: key) }
    }

    /// The owner's request for exactly one order, as Control S-109 prepares it, with `change` applied to its
    /// envelope and to the record.
    static func permissionRequest(envelope: RunEnvelope, digest: ArtifactDigest, installation: UUID, notAfter: Date,
                                  change: (inout [String: Any], inout [String: Any]) -> Void = { _, _ in }) throws -> Data {
        let permission = UnitPermission(api: UnitPermission.api, grant: UUID(), installation: installation, kind: .simulatorUnit,
                                        manifestDigest: digest.sha256, envelope: envelope, notAfter: notAfter)
        var record = try #require(JSONSerialization.jsonObject(with: permission.encoded()) as? [String: Any])
        var envelope = try #require(record["envelope"] as? [String: Any])
        change(&envelope, &record)
        record["envelope"] = envelope
        return try JSONSerialization.data(withJSONObject: record)
    }
}
