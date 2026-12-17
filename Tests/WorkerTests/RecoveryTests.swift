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
        root = base + "/signalbox-recovery-tests-" + UUID().uuidString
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
/// Replaces a file with a new one of the same name, so it keeps a single name.
private func rewrite(_ path: String, _ bytes: Data) throws {
    unlink(path)
    try bytes.write(to: URL(fileURLWithPath: path))
}
private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
/// Blocking work with real processes runs off the test pool.
private func offPool<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.global().async { continuation.resume(with: Result { try body() }) }
    }
}
/// How long a test waits for a real process to do what it is expected to do. A process can go unscheduled for
/// seconds on a heavily loaded Mac, so a wait that should succeed is generous: it ends as soon as the process has
/// done it and runs out only when something is really wrong (B-11, D-09).
private let patience: TimeInterval = 60
/// How long a stopped group is given to leave before the next step. It is also how long a group that ignores
/// the polite signal is left before it is killed, so it is a few seconds rather than `patience` (B-11, D-09).
private let leaving: TimeInterval = 5
private func settles(within seconds: TimeInterval = patience, _ condition: () -> Bool) -> Bool {
    let until = Date().addingTimeInterval(seconds)
    while !condition(), Date() < until { usleep(10_000) }
    return condition()
}
private var failing: Script {
    var script = Script(tests: [Fixture.test("testAdmitsOneSimulator()"), Fixture.test("testKeepsItsTicket()", .failed), Fixture.test("testRefusesAForeignRelease()")])
    script.exitCode = 1
    return script
}
private let digest = String(repeating: "a", count: 64)
private let newer = ControllerIdentity(machine: AdmissionFixture.controller.machine, instanceID: AdmissionFixture.identifier(0xC0DE_0000, 2), epoch: 2)

/// A harmless real process that leads its own group, with one child in that group. It stands for the test
/// process an attempt's runner started, or for somebody else's work that must be left alone.
private final class StandIn: @unchecked Sendable {
    enum Invalid: Error { case group, child }
    private let process: Process
    let record: OwnedProcessRecord
    let child: OwnedProcessRecord?
    init(ignoringTerm: Bool = false) throws {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", (ignoringTerm ? "trap '' TERM; " : "") + "/bin/sleep 300 & echo $!; wait"]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = FileHandle.nullDevice
        try process.run()
        let pid = process.processIdentifier
        let until = Date().addingTimeInterval(patience)
        while getpgid(pid) != pid || OwnedProcessInspector.record(of: pid) == nil, process.isRunning, Date() < until { usleep(5_000) }
        let line = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        // Signalled only while it has not been collected: once it has, its number can already be another test's
        // process leading its own group (B-11).
        guard getpgid(pid) == pid, getpgid(getpid()) != pid, let found = OwnedProcessInspector.record(of: pid) else {
            if process.isRunning { kill(pid, SIGKILL) }
            throw Invalid.group
        }
        guard let other = Int32(line).flatMap({ getpgid($0) == pid ? OwnedProcessInspector.record(of: $0) : nil }) else {
            if process.isRunning { kill(-pid, SIGKILL) }
            throw Invalid.child
        }
        self.process = process; record = found; child = other
    }
    var alive: Bool { process.isRunning && OwnedProcessInspector().state(record) == .running }
    var childAlive: Bool { child.map { OwnedProcessInspector().state($0) == .running } ?? false }
    /// Ends whatever of it is still its own. Never a number that has moved on.
    func end() {
        if OwnedProcessInspector().state(record) == .running { kill(-record.processID, SIGKILL) }
        if let child, OwnedProcessInspector().state(child) == .running { kill(child.processID, SIGKILL) }
    }
    deinit { end() }
}

/// One reserved attempt for an admitted package, ready to be ordered.
private struct Ready {
    let bench: Bench
    let package: Package
    let binding: AdmissionBinding
    var order: PartitionOrder { Fixture.order(package, binding) }
    var evidence: String { bench.roots.evidence.path + "/" + binding.backendAttemptID.uuidString.lowercased() }
    var udid: UUID { UUID(uuidString: binding.resource.localResourceID)! }
}
private func prepare(_ root: String, script: Script = .init(tests: Fixture.passing), lifetime: Bench.Lifetime = .init(journaled: true),
                     package: Package? = nil, binding: AdmissionBinding = Fixture.binding()) throws -> Ready {
    let bench = try Bench(root: root, script: script, lifetime: lifetime)
    let package = try package ?? ArtifactPackageFixture.makePackage()
    #expect(try bench.admit(package) != nil)
    #expect(bench.ask(binding).state == .admitted)
    return Ready(bench: bench, package: package, binding: binding)
}
private func refused(_ bench: Bench, _ order: PartitionOrder) -> ExecutionRefusal? {
    do { _ = try bench.executor.execute(order); return nil } catch { return error as? ExecutionRefusal }
}
/// The owner of attempt authority on its own, over a journal directory a test made.
private func supervisor(_ directory: String, owner: QualifiedProcessIdentity = Fixture.localOwner, controller: ControllerIdentity = AdmissionFixture.controller,
                        clock: FixtureClock = FixtureClock(), processes: any OwnedProcessInspecting = RecordedProcesses(),
                        limit: Int = RecoveryJournal.attemptLimit) throws -> AuthoritySupervisor {
    try AuthoritySupervisor(controller: controller, clock: clock, localOwner: owner,
                            journal: RecoveryJournal(directory: URL(fileURLWithPath: directory, isDirectory: true), attemptLimit: limit), processes: processes)
}
/// Core's own reading of one receipt for a required partition whose current attempt is the binding's.
private func gate(_ package: Package, _ binding: AdmissionBinding, _ receipt: EvidenceReceipt, authority: AttemptSnapshot,
                  expected: [ResultTest] = Fixture.passing) -> ResultCompleteness {
    let manifest = package.manifest
    return ResultCompletenessPolicy.evaluate(.init(run: binding.attempt.run, candidateTree: manifest.candidateTree, plan: manifest.plan,
        required: [.init(manifest: manifest, manifestDigest: package.offer.manifestDigest, currentAttempt: binding.attempt, expectedTests: expected.map(\.identity))],
        authority: authority, receipts: [receipt.result]))
}
/// Does something just before the first offer of a receipt reaches the Studio.
private final class NoticingTransport: ItemReceiptTransport, @unchecked Sendable {
    private let studio: RecordedStudio
    private let before: @Sendable () -> Void
    init(_ studio: RecordedStudio, before: @escaping @Sendable () -> Void) { self.studio = studio; self.before = before }
    func open(reference: String, header: Data) throws -> ReceiptHolding { before(); return try studio.open(reference: reference, header: header) }
    func send(_ chunk: ReceiptChunk) throws { try studio.send(chunk) }
    func commit(reference: String) throws -> ReceiptAnswer { try studio.commit(reference: reference) }
}

private struct RecoveryTranscript: Decodable {
    struct Exchange: Decodable, Sendable {
        let request: JSONValue
        let response: JSONValue
    }
    let backend: ReplayLeaseBackend.Transcript.Backend
    let confirmed: [Exchange]
    let neighbour: [Exchange]
}

/// Match every byte of meaning against the private backend recording, including the nested prior owner.
private final class LifetimeBackend: LeaseBackend, @unchecked Sendable {
    let identity: LeaseBackendIdentity
    private let lock = NSLock()
    private var exchanges: ArraySlice<RecoveryTranscript.Exchange>
    init(_ pid: Int32, _ exchanges: ArraySlice<RecoveryTranscript.Exchange>) {
        identity = .init(machine_id: "fixture-physical-host", execution_uid: 501, process_id: pid)
        self.exchanges = exchanges
    }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard let next = exchanges.first, try JSONDecoder().decode(JSONValue.self, from: line) == next.request
        else { throw AdmissionFailure.invalid }
        exchanges.removeFirst()
        return try JSONEncoder().encode(next.response)
    }
    var remaining: Int { lock.lock(); defer { lock.unlock() }; return exchanges.count }
    func close() {}
}

/// Serialized: this suite starts real processes and restarts stand-in service lifetimes over one directory.
@Suite(.serialized) struct RecoveryTests {
    @Test @MainActor func anEarlierGrantNeedsBothProcessCleanupAndTheBackendsOwnConfirmation() async throws {
        let scratch = try Scratch()
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let replay = try JSONDecoder().decode(RecoveryTranscript.self, from: Data(contentsOf: repo.appendingPathComponent("Resources/Fixtures/recovery.json")))
        try #require(replay.backend == .init(revision: AuthoritativeLeaseObserver.sourceRevision, sha256: AuthoritativeLeaseObserver.sourceHash, api_version: 1))
        let steps = try AdmissionFixture.transcript("cancelled").exchanges
        let old = AdmissionFixture.binding(steps[0].step), next = AdmissionFixture.binding(steps[1].step)
        for (queued, exchanges) in [(false, replay.confirmed), (true, replay.neighbour)] {
            let storage = WorkerStorage.scratch(URL(fileURLWithPath: try scratch.directory()))
            let directory = try #require(storage.journal).path
            let first = LifetimeBackend(4242, exchanges.prefix(1))
            let admission = AdmissionCoordinator(source: AdmissionFixture.source, open: { first })
            let answer = admission.handle(.init(binding: old, sequence: 1, action: .acquire(label: steps[1].step.label)),
                                          requestID: UUID(), origin: .controller)
            try #require(answer.state == .admitted)
            let grant = try #require(admission.priorGrant(for: old))
            #expect(admission.priorGrant(for: next) == nil)
            do {
                let previous = try supervisor(directory)
                try #require(previous.begin(old.attempt, binding: old, manifestDigest: "fixture", grant: grant) == nil)
                previous.note(Fixture.recordedProcess, for: old.attempt)
            }
            let journal = directory + "/recovery.json"
            let text = try String(contentsOfFile: journal, encoding: .utf8)
            #expect(!text.contains("00000000-0000-0000-0000-000070ce0001"))
            let processes = RecordedProcesses()
            processes.stops(false)
            processes.set(Fixture.recordedProcess, .running)
            let service = try ServiceAuthority(storage: storage, owner: Fixture.restartedOwner, processes: processes)
            let restarted = try #require(service.supervisor)
            #expect(!service.canAdmit)
            let second = LifetimeBackend(4243, exchanges.dropFirst())
            let current = AdmissionCoordinator(source: AdmissionFixture.source, open: { second })
            let effects = RecoveryEffects(recover: { current.reconcile($0) })
            await service.recover(cache: nil, admission: current)
            #expect(!service.canAdmit && second.remaining == 5)
            processes.set(Fixture.recordedProcess, .gone)
            #expect(restarted.reconcile(effects).quarantined && second.remaining == 4)
            func ask(_ sequence: UInt64) -> AdmissionResponse {
                current.handle(.init(binding: next, sequence: sequence, action: .acquire(label: steps[0].step.label)),
                               requestID: UUID(), origin: .local)
            }
            #expect(ask(1).state == .blocked)
            // The backend removed the grant but the reply was lost before the journal could record it.
            let lost = restarted.reconcile(.init(recover: { prior in
                #expect(current.reconcile(prior))
                return false
            }))
            #expect(lost.quarantined)
            await service.recover(cache: nil, admission: current)
            let settled = restarted.report
            #expect(service.canAdmit)
            #expect(!settled.quarantined && settled.attempts.map(\.claim) == [.released])
            #expect(restarted.reconcile(effects) == settled)
            let following = ask(2)
            #expect(following.state == (queued ? .waiting : .admitted))
            #expect(following.position == (queued ? 2 : nil))
            #expect(second.remaining == 0)
            print("Recovered earlier reservation after blocked shutdown and retry. Next:", following.state, following.position as Any)
        }
    }

    /// B-21: S-12's seventh attempt ended when the adapter refused before any test process started. The
    /// attempt was started, recorded no process and kept its simulator claim; reconciling never treated it as
    /// over, so neither a restart nor the owner's departure gave the simulator back.
    @Test @MainActor func aStartedAttemptThatRecordedNoProcessIsRecoveredOnceItsOwnerIsGone() async throws {
        let scratch = try Scratch()
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let replay = try JSONDecoder().decode(RecoveryTranscript.self, from: Data(contentsOf: repo.appendingPathComponent("Resources/Fixtures/recovery.json")))
        let exchanges = replay.confirmed
        // The backend's own acquire and its own `reconciled` answer to the prior owner's claim.
        try #require(exchanges.count == 6)
        let steps = try AdmissionFixture.transcript("cancelled").exchanges
        let old = AdmissionFixture.binding(steps[0].step), label = steps[1].step.label
        let storage = WorkerStorage.scratch(URL(fileURLWithPath: try scratch.directory()))
        let directory = try #require(storage.journal).path
        let first = LifetimeBackend(4242, exchanges.prefix(1))
        let admission = AdmissionCoordinator(source: AdmissionFixture.source, open: { first })
        let answer = admission.handle(.init(binding: old, sequence: 1, action: .acquire(label: label)),
                                      requestID: UUID(), origin: .controller)
        try #require(answer.state == .admitted)
        let grant = try #require(admission.priorGrant(for: old))
        do {
            let previous = try supervisor(directory)
            try #require(previous.begin(old.attempt, binding: old, manifestDigest: "fixture", grant: grant) == nil)
            // What PartitionExecutor.run does after a refusal: no result, cleanup unconfirmed, the claim still held.
            #expect(previous.complete(old.attempt, .infrastructureInconclusive) == nil)
            previous.cleanup(old.attempt, confirmed: false, released: false)
            // While its owner is this very service nothing is decided: the adapter it asked may still be there.
            let live = previous.reconcile(.init(release: { _ in Issue.record("Released under a live owner"); return true }))
            #expect(live.quarantined && live.attempts.map(\.claim) == [.held] && live.attempts.map(\.recordedProcesses) == [0])
        }
        let processes = RecordedProcesses()
        let owner = OwnedProcessRecord(processID: Fixture.localOwner.processID, startMicroseconds: Fixture.localOwner.startNanoseconds / 1000)
        processes.set(owner, .running)
        let service = try ServiceAuthority(storage: storage, owner: Fixture.restartedOwner, processes: processes)
        let restarted = try #require(service.supervisor)
        let restored = try #require(restarted.journaled.first)
        #expect(restored.started && restored.processes.isEmpty && restored.claim == .stranded && restored.cleanup == .unconfirmed)
        let second = LifetimeBackend(4243, exchanges[3...3])
        let current = AdmissionCoordinator(source: AdmissionFixture.source, open: { second })
        // The earlier service's process is still running on this boot: still nothing is given back.
        await service.recover(cache: nil, admission: current)
        #expect(!service.canAdmit && second.remaining == 1 && restarted.report.attempts.map(\.claim) == [.stranded])
        // Once it is gone, the normal recovery path asks the backend to reconcile and confirms cleanup.
        processes.set(owner, .gone)
        await service.recover(cache: nil, admission: current)
        let settled = restarted.report, journaled = try #require(restarted.journaled.first)
        #expect(second.remaining == 0)
        #expect(journaled.claim == .released && journaled.cleanup == .confirmed && settled.attempts.isEmpty)
        #expect(!settled.quarantined && service.canAdmit && processes.stopRequests.isEmpty)
        // A process number reused by another process is the earlier owner gone, too; one the kernel cannot read is not.
        for (state, gone) in [(OwnedProcessState.replaced, true), (.unknown, false)] {
            let other = try Scratch()
            let place = WorkerStorage.scratch(URL(fileURLWithPath: try other.directory()))
            let journal = try #require(place.journal).path
            let earlier = LifetimeBackend(4242, exchanges.prefix(1))
            let coordinator = AdmissionCoordinator(source: AdmissionFixture.source, open: { earlier })
            try #require(coordinator.handle(.init(binding: old, sequence: 1, action: .acquire(label: label)),
                                            requestID: UUID(), origin: .controller).state == .admitted)
            do {
                let previous = try supervisor(journal)
                try #require(previous.begin(old.attempt, binding: old, manifestDigest: "fixture", grant: try #require(coordinator.priorGrant(for: old))) == nil)
                _ = previous.complete(old.attempt, .infrastructureInconclusive)
                previous.cleanup(old.attempt, confirmed: false, released: false)
            }
            let seen = RecordedProcesses()
            seen.set(owner, state)
            let later = try ServiceAuthority(storage: place, owner: Fixture.restartedOwner, processes: seen)
            let backend = LifetimeBackend(4243, exchanges[3...3])
            await later.recover(cache: nil, admission: AdmissionCoordinator(source: AdmissionFixture.source, open: { backend }))
            #expect(later.canAdmit == gone && backend.remaining == (gone ? 0 : 1), "\(state)")
        }
    }

    /// B-28: 4g's run was stopped mid-install when the admission backend failed an exchange. The coordinator closed
    /// that backend for the rest of the service's life, so the claim, the place and Control's attempt stayed held
    /// until a restart. A new backend now settles it in the same life, only on its own `reconciled` answer.
    @Test func aGrantStrandedByAFailedBackendIsReleasedByANewOneThatProvesItGone() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let replay = try JSONDecoder().decode(RecoveryTranscript.self, from: Data(contentsOf: repo.appendingPathComponent("Resources/Fixtures/recovery.json")))
        let exchanges = replay.confirmed
        try #require(exchanges.count == 6)
        let steps = try AdmissionFixture.transcript("cancelled").exchanges
        let old = AdmissionFixture.binding(steps[0].step), label = steps[1].step.label
        for answers in [true, false] {
            let first = LifetimeBackend(4242, exchanges.prefix(1))
            // The new backend either gives the recorded `reconciled` answer or one that does not match.
            let second = LifetimeBackend(4243, answers ? exchanges[3...3] : exchanges[1...1])
            let opened = FixtureCounter()
            let admission = AdmissionCoordinator(source: AdmissionFixture.source, open: {
                opened.add()
                return opened.count == 1 ? first : second
            })
            try #require(admission.handle(.init(binding: old, sequence: 1, action: .acquire(label: label)),
                                          requestID: UUID(), origin: .controller).state == .admitted)
            let grant = try #require(admission.priorGrant(for: old))
            // Not fenced: nothing to recover and no new backend is started.
            #expect(!admission.recoverAfterFence(grant) && opened.count == 1)
            // The poll's exchange fails: the backend is closed and the run's reason is kept beside the reservation.
            #expect(throws: AdmissionFailure.invalid) { _ = try admission.claim(for: old) }
            #expect(admission.snapshot().records.last?.diagnostics == ["Admission backend exchange failed: invalid"])
            #expect(throws: AdmissionFailure.unavailable) { _ = try admission.claim(for: old) }
            #expect(admission.finish(old) != .released)
            #expect(admission.recoverAfterFence(grant) == answers && opened.count == 2 && second.remaining == 0)
            if answers {
                #expect(admission.snapshot().records.last?.state == .released)
                // No longer fenced, so it never starts another backend for the same grant.
                #expect(!admission.recoverAfterFence(grant) && opened.count == 2)
            } else {
                // Still fenced: the claim waits for a restart, as before.
                #expect(admission.snapshot().records.last?.state != .released)
                #expect(throws: AdmissionFailure.unavailable) { _ = try admission.claim(for: old) }
            }
        }
    }

    @Test func aMissingOrMismatchedJournalCannotAttestCleanup() throws {
        let scratch = try Scratch()
        let binding = Fixture.binding()
        let owner = LeaseOwner(machine_id: "fixture", execution_uid: 501, boot_session_id: "boot", pid: 4242, process_start: "start")
        for mismatch in [false, true] {
            let directory = try scratch.directory()
            let grant = PriorGrant(binding: mismatch ? Fixture.binding(2) : binding, owner: owner, token: UUID().uuidString)
            do {
                let first = try supervisor(directory)
                try #require(first.begin(binding.attempt, binding: binding, manifestDigest: "fixture", grant: grant) == nil)
                first.note(Fixture.recordedProcess, for: binding.attempt)
            }
            let restarted = try supervisor(directory, owner: Fixture.restartedOwner)
            if !mismatch { try FileManager.default.removeItem(atPath: directory + "/recovery.json") }
            let report = restarted.reconcile(.init(recover: { _ in Issue.record("Unexpected recovery"); return true }))
            #expect(report.journal == .unreadable && report.quarantined)
        }
    }

    // MARK: Expiry

    @Test func anExpiredAttemptStopsOnlyItsOwnProcessGroupAndLeavesItsEvidenceAsItWas() async throws {
        let scratch = try Scratch()
        let owned = try StandIn(), bystander = try StandIn()
        defer { owned.end(); bystander.end() }
        let during = Box<(@Sendable () -> Void)?>(nil), stop = Box<(@Sendable () -> Bool)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.process = owned.record
        script.during = { during.value?() }
        script.stop = { stop.value?() ?? false }
        let clock = FixtureClock()
        let ready = try prepare(try scratch.directory(), script: script, lifetime: .init(journaled: true, clock: clock, inspector: OwnedProcessInspector(grace: leaving)))
        let bench = ready.bench, evidence = ready.evidence, order = ready.order, record = owned.record
        let before = Box<[String: String]>([:]), atStop = Box<[Bool]>([])
        // The controller is not heard from for ninety-one seconds while the tests run.
        during.value = { before.value = tree(evidence); clock.advance(seconds: 91) }
        // What the adapter does next: stop its own group, and only then let the owner stop the simulator and release.
        stop.value = {
            let untouched = bench.simulator.stopped.isEmpty && !bench.backend.requests.contains { $0["operation"] == "release" }
            let stopped = OwnedProcessInspector(grace: leaving).stopGroup(record)
            atStop.value = [untouched, stopped, tree(evidence) == before.value]
            return stopped
        }
        let report = try await offPool { try bench.executor.execute(order).report }
        during.value = nil; stop.value = nil

        // The attempt's own group is gone, leader and child, and nothing else on this Mac was touched.
        #expect(atStop.value == [true, true, true])
        #expect(OwnedProcessInspector().state(owned.record) == .gone && !owned.alive && settles { !owned.childAlive })
        #expect(bystander.alive && bystander.childAlive)
        // The evidence the run left is byte for byte what it was before the stop; only the stop's own log was added.
        var after = tree(evidence)
        #expect(after.removeValue(forKey: "simulator-shutdown.log") != nil && after == before.value && before.value.count == 4)
        // Not a pass, and said to be fenced.
        #expect(report.stage == .finished && report.verdict == .unableToVerify && report.exitCode == 2 && report.doubts == [.authority])
        #expect(report.fence == .authorizationExpired && report.cleanupConfirmed == true)
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(core.outcome == .infrastructureInconclusive && core.endReason == .authorizationExpired && core.cleanup == .confirmed)
        #expect(bench.executor.attempts.workers.map(\.quarantined) == [false])
        // Only its own simulator and its own reservation, once each, after the stop.
        #expect(bench.simulator.stopped == [ready.udid] && bench.coordinator.snapshot().records.map(\.state) == [.released])
        #expect(bench.backend.requests.filter { $0["operation"] == "release" }.count == 1 && bench.cache.snapshot().pinned.isEmpty)
        let journaled = try #require(bench.supervisor.journaled.first)
        #expect(journaled.finished && journaled.fence == .authorizationExpired && journaled.cleanup == .confirmed && journaled.claim == .released)
        #expect(journaled.processes == [owned.record] && journaled.outcome == .infrastructureInconclusive)
        let recovery = bench.executor.reconcile()
        #expect(!recovery.quarantined && recovery.journal == .current && recovery.attempts.map(\.fence) == [.authorizationExpired])
        #expect(recovery.attempts.map(\.recordedProcesses) == [1] && recovery.attempts.map(\.claim) == [.released])
    }

    @Test func aSleepPastTheAuthorizationExpiresItAndAClockThatGoesBackFencesIt() throws {
        let binding = Fixture.binding(), attempt = binding.attempt
        func fresh(_ clock: FixtureClock) throws -> AuthoritySupervisor {
            try AuthoritySupervisor(controller: AdmissionFixture.controller, clock: clock, localOwner: Fixture.localOwner, processes: RecordedProcesses())
        }
        // Renewed inside every window, it stays current however long it runs.
        let clock = FixtureClock(), renewed = try fresh(clock)
        #expect(renewed.journalState == .none && renewed.begin(attempt, binding: binding, manifestDigest: digest) == nil)
        clock.advance(seconds: 89)
        #expect(renewed.renew(attempt) == nil)
        clock.advance(seconds: 89)
        #expect(renewed.renew(attempt) == nil && renewed.fence(of: attempt) == nil && renewed.standing(of: attempt) == .unknown)
        // This Mac sleeps for an hour. The first look afterwards ends the attempt, and nothing revives it.
        clock.advance(seconds: 3600)
        renewed.tick()
        let expired = try #require(renewed.snapshot.attempts.first)
        #expect(expired.endReason == .authorizationExpired && expired.outcome == .infrastructureInconclusive && !expired.isActive)
        #expect(renewed.fence(of: attempt) == .authorizationExpired && renewed.standing(of: attempt) == .fenced(.authorizationExpired))
        #expect(renewed.renew(attempt) == .notActive && renewed.complete(attempt, .succeeded) == .notActive)
        #expect(renewed.report.quarantined && renewed.report.attempts.map(\.fence) == [.authorizationExpired] && renewed.report.journal == .none)
        renewed.cleanup(attempt, confirmed: true, released: true)
        #expect(!renewed.report.quarantined && renewed.snapshot.workers.map(\.quarantined) == [false])

        // At exactly ninety seconds it has expired: a renewal that late is refused.
        let edge = FixtureClock(), exact = try fresh(edge)
        #expect(exact.begin(attempt, binding: binding, manifestDigest: digest) == nil)
        edge.advance(seconds: 90)
        #expect(exact.renew(attempt) == .notActive && exact.fence(of: attempt) == .authorizationExpired)

        // A clock that goes back cannot say how much authorization is left, so the running attempt has none.
        let wrong = FixtureClock(1_000_000_000_000), turned = try fresh(wrong)
        #expect(turned.begin(attempt, binding: binding, manifestDigest: digest) == nil)
        let known = turned.snapshot.atNanoseconds
        wrong.rewind(seconds: 5)
        #expect(turned.renew(attempt) == .notActive && turned.fence(of: attempt) == .clockUnreliable)
        #expect(turned.snapshot.attempts.first?.endReason == .invalidated && turned.snapshot.atNanoseconds == known)
        #expect(turned.standing(of: attempt) == .fenced(.clockUnreliable) && turned.complete(attempt, .succeeded) == .notActive)
        turned.cleanup(attempt, confirmed: true, released: true)
        // Time goes on from where it was: the next attempt is taken, renewed, and has its own ninety seconds.
        let next = Fixture.binding(2, generation: 2)
        #expect(turned.begin(next.attempt, binding: next, manifestDigest: digest) == nil)
        wrong.advance(seconds: 60)
        #expect(turned.renew(next.attempt) == nil && turned.fence(of: next.attempt) == nil)
        #expect(turned.snapshot.atNanoseconds == known + 60_000_000_000)
        wrong.advance(seconds: 90)
        #expect(turned.renew(next.attempt) == .notActive && turned.fence(of: next.attempt) == .authorizationExpired)

        // The clock the service uses keeps counting while this Mac sleeps, so it is never behind the one that stops.
        let awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW), first = SleepCountingClock().nowNanoseconds(), second = SleepCountingClock().nowNanoseconds()
        #expect(first >= awake && second >= first)
    }

    // MARK: Replaced, or a restarted Studio

    @Test func aResultFromAnAttemptThatLostItsAuthorityIsNeverAPassAndIsNeverOffered() throws {
        let scratch = try Scratch()
        // The controller gives the partition to another attempt just before this one returns its pass.
        let returning = Box<(@Sendable () -> Void)?>(nil)
        var script = Script(tests: Fixture.passing)
        script.record = { _ in returning.value?() }
        let replaced = try prepare(try scratch.directory(), script: script)
        let bench = replaced.bench, attempt = replaced.binding.attempt
        returning.value = { bench.supervisor.invalidate(attempt) }
        let result = try bench.executor.execute(replaced.order)
        returning.value = nil
        let report = result.report
        #expect(report.stage == .finished && report.verdict == .unableToVerify && report.doubts == [.authority] && report.fence == .superseded)
        #expect(report.tests == Fixture.passing && report.cleanupConfirmed == true)
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(core.outcome == .infrastructureInconclusive && core.endReason == .invalidated && core.cleanup == .confirmed)
        #expect(bench.executor.attempts.workers.map(\.quarantined) == [false])
        // The same success again, and the same order again, change nothing.
        #expect(bench.supervisor.complete(attempt, .succeeded) == .notActive && bench.supervisor.renew(attempt) == .notActive)
        #expect(bench.supervisor.invalidate(attempt) == .notActive)
        #expect(bench.supervisor.begin(attempt, binding: replaced.binding, manifestDigest: digest) == .core(.duplicateAssignment))
        #expect(refused(bench, replaced.order) != nil && bench.runner.calls == 1 && bench.executor.attempts.attempts == [core])
        // Its receipt is never offered: the Studio is not opened, and the evidence stays where it is.
        let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: replaced.order)
        let studio = RecordedStudio()
        let uploader = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor)
        let kept = tree(replaced.evidence)
        let withheld = uploader.upload(receipt)
        #expect(withheld.stage == .withheld && withheld.refusal == "superseded" && withheld.itemsSent == 0 && withheld.attempt == attempt)
        #expect(withheld.reference == EvidenceReceipt.reference(try receipt.header()) && withheld.standing == AggregateStanding())
        #expect(uploader.upload(receipt) == withheld && uploader.resume().isEmpty && uploader.outbox == [withheld])
        #expect(studio.opens == 0 && studio.sends == 0 && studio.receipts.isEmpty && tree(replaced.evidence) == kept && !kept.isEmpty)
        #expect(bench.supervisor.standing(of: attempt) == .fenced(.superseded))
        let recovery = bench.supervisor.report
        #expect(recovery.receiptsWithheld == 1 && recovery.receiptsKept == 0 && !recovery.quarantined && recovery.attempts.map(\.fence) == [.superseded])
        // Core's own gate reads the receipt as one nobody authorised.
        let judged = gate(replaced.package, replaced.binding, receipt, authority: bench.executor.attempts)
        #expect(judged.verdict == .unableToVerify && judged.diagnostics.map(\.issue) == [.unauthorizedAttempt])
        // A receipt for an attempt this Worker never finished has nothing to vouch for it either.
        let stranger = try AuthoritySupervisor(controller: AdmissionFixture.controller, clock: FixtureClock(), localOwner: Fixture.localOwner, processes: RecordedProcesses())
        let unknown = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: stranger).upload(receipt)
        #expect(unknown.stage == .withheld && unknown.refusal == "attemptUnknown" && studio.opens == 0)
        #expect(stranger.begin(attempt, binding: replaced.binding, manifestDigest: digest) == nil && stranger.standing(of: attempt) == .unknown)

        // The Studio comes back as a newer instance of itself while the tests run.
        let during = Box<(@Sendable () -> Void)?>(nil)
        var running = Script(tests: Fixture.passing)
        running.during = { during.value?() }
        let restarted = try prepare(try scratch.directory(), script: running)
        let second = restarted.bench
        during.value = { second.supervisor.controllerPresented(newer) }
        let fenced = try second.executor.execute(restarted.order)
        during.value = nil
        #expect(fenced.report.fence == .controllerChanged && fenced.report.verdict == .unableToVerify && fenced.report.exitCode == 2)
        #expect(fenced.report.doubts == [.authority] && fenced.report.cleanupConfirmed == true && second.simulator.stopped == [restarted.udid])
        let ended = try #require(second.executor.attempts.attempts.first)
        #expect(ended.endReason == .controllerChanged && ended.outcome == .infrastructureInconclusive && ended.cleanup == .confirmed)
        #expect(second.executor.attempts.controller == newer && second.executor.attempts.workers.map(\.quarantined) == [false])
        let late = try ResultCollector(evidenceRoot: second.roots.evidence).collect(fenced, order: restarted.order)
        let other = RecordedStudio()
        let held = ReceiptUploader(transport: other, evidenceRoot: second.roots.evidence, ledger: second.supervisor).upload(late)
        #expect(held.stage == .withheld && held.refusal == "controllerChanged" && other.opens == 0)
        #expect(gate(restarted.package, restarted.binding, late, authority: second.executor.attempts).verdict == .unableToVerify)
        // An older instance, or another Mac claiming to be the Studio, changes nothing; the same one again is not a change.
        let settled = second.executor.attempts.attempts
        #expect(second.supervisor.controllerPresented(AdmissionFixture.controller) == .invalidControllerChange)
        #expect(second.supervisor.controllerPresented(.init(machine: AdmissionFixture.source.machine, instanceID: newer.instanceID, epoch: 9)) == .invalidControllerChange)
        #expect(second.supervisor.controllerPresented(newer) == nil && second.executor.attempts.controller == newer && second.executor.attempts.attempts == settled)

        // A result reported while the attempt was current stays that attempt's result after the Studio restarts.
        let done = try prepare(try scratch.directory())
        let passed = try done.bench.executor.execute(done.order)
        let good = try ResultCollector(evidenceRoot: done.bench.roots.evidence).collect(passed, order: done.order)
        #expect(gate(done.package, done.binding, good, authority: done.bench.executor.attempts).verdict == .passed)
        #expect(done.bench.supervisor.controllerPresented(newer) == nil)
        let third = RecordedStudio()
        let delivered = ReceiptUploader(transport: third, evidenceRoot: done.bench.roots.evidence, ledger: done.bench.supervisor).upload(good)
        #expect(delivered.stage == .held && third.receipts.count == 1 && done.bench.supervisor.standing(of: done.binding.attempt) == .completed)
        #expect(done.bench.executor.attempts.attempts.first?.endReason == .reported && passed.report.fence == nil)
        #expect(done.bench.supervisor.report.attempts.isEmpty && done.bench.supervisor.report.receiptsKept == 1)
    }

    // MARK: Cleanup nobody could confirm

    @Test func aTestProcessThatWillNotLeaveKeepsThePlaceUnavailableUntilItIsConfirmedGone() throws {
        let scratch = try Scratch(), process = Fixture.recordedProcess
        let retry = Fixture.binding(2, generation: 2)
        /// An attempt whose authorization expired and whose test process would not stop.
        func stuck(_ root: String, clock: FixtureClock) throws -> (Ready, PartitionResult) {
            let during = Box<(@Sendable () -> Void)?>(nil), stop = Box<(@Sendable () -> Bool)?>(nil)
            var script = Script(tests: Fixture.passing)
            script.process = process
            script.during = { during.value?() }
            script.stop = { stop.value?() ?? false }
            let ready = try prepare(root, script: script, lifetime: .init(journaled: true, clock: clock))
            let bench = ready.bench
            bench.processes.set(process, .running); bench.processes.stops(false)
            let midRun = Box(-1)
            // Reconciling while an attempt runs touches nothing.
            during.value = { midRun.value = bench.executor.reconcile().attempts.count; clock.advance(seconds: 91) }
            stop.value = { bench.processes.stopGroup(process) }
            let result = try bench.executor.execute(ready.order)
            during.value = nil; stop.value = nil
            #expect(midRun.value == 0)
            return (ready, result)
        }
        let clock = FixtureClock(), root = try scratch.directory()
        do {
            let (ready, result) = try stuck(root, clock: clock)
            let bench = ready.bench, report = result.report
            #expect(report.verdict == .unableToVerify && report.exitCode == 2 && report.fence == .authorizationExpired && report.cleanupConfirmed == false)
            #expect(report.doubts.contains(.cleanup) && report.doubts.contains(.authority))
            // Nothing stopped, nothing released, the package still referenced, and no new work.
            #expect(bench.simulator.stopped.isEmpty && !bench.backend.requests.contains { $0["operation"] == "release" })
            #expect(bench.coordinator.snapshot().records.map(\.state) == [.admitted] && bench.cache.snapshot().pinned.count == 1)
            #expect(bench.executor.attempts.workers.map(\.quarantined) == [true])
            let journaled = try #require(bench.supervisor.journaled.first)
            #expect(journaled.finished && journaled.fence == .authorizationExpired && journaled.cleanup == .unconfirmed && journaled.claim == .held)
            #expect(journaled.processes == [process])
            let found = bench.executor.reconcile()
            #expect(found.quarantined && found.attempts.map(\.processes) == [[.running]] && found.attempts.map(\.claim) == [.held])
            #expect(found.attempts.map(\.cleanup) == [.unconfirmed] && bench.processes.stopRequests == [process, process])
            #expect(bench.simulator.stopped.isEmpty && bench.cache.snapshot().pinned.count == 1)
            #expect(bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == .core(.workerQuarantined))
            #expect(refused(bench, Fixture.order(ready.package, retry)) != nil && bench.runner.calls == 1)
            // The journal is private, holds no path on this Mac and no backend token, and leaves no temporary file.
            let text = String(decoding: try Data(contentsOf: URL(fileURLWithPath: root + "/journal/recovery.json")), as: UTF8.self)
            #expect(text.contains("authorizationExpired") && !text.contains(scratch.root) && !text.contains("/Users/") && !text.contains("token"))
            #expect(!text.contains("00000000-0000-0000-0000-000000000001") && names(root + "/journal") == ["recovery.json", "recovery.lock"])
        }
        // The service is stopped and started again. The place is still unavailable, and stays so: the
        // stand-in backend cannot confirm cleanup of the earlier grant.
        let again = try Bench(root: root, lifetime: .init(journaled: true, restarted: true, staleLease: true, clock: clock))
        again.processes.set(process, .running); again.processes.stops(false)
        let restored = try #require(again.supervisor.journaled.first)
        #expect(restored.fence == .authorizationExpired && restored.claim == .stranded && restored.cleanup == .unconfirmed)
        #expect(again.executor.attempts.attempts.map(\.outcome) == [.infrastructureInconclusive] && again.executor.attempts.attempts.map(\.isActive) == [false])
        var after = again.executor.reconcile()
        #expect(after.quarantined && after.journal == .current && after.attempts.map(\.processes) == [[.running]] && after.attempts.map(\.claim) == [.stranded])
        #expect(again.processes.stopRequests == [process] && again.simulator.stopped.isEmpty && again.backend.requests.isEmpty)
        #expect(again.cache.snapshot().pinned.count == 1 && again.runner.calls == 0)
        #expect(again.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == .core(.workerQuarantined))
        again.processes.set(process, .gone)
        after = again.executor.reconcile()
        #expect(after.quarantined && after.attempts.map(\.processes) == [[.gone]] && after.attempts.map(\.claim) == [.stranded])
        #expect(after.attempts.map(\.cleanup) == [.unconfirmed] && again.backend.requests.isEmpty && again.simulator.stopped.isEmpty)

        // In the lifetime that holds the reservation, the place comes back once the process is confirmed gone.
        let (ready, _) = try stuck(try scratch.directory(), clock: FixtureClock())
        let bench = ready.bench
        bench.processes.stops(true)
        let freed = bench.executor.reconcile()
        #expect(!freed.quarantined && freed.attempts.map(\.processes) == [[.gone]] && freed.attempts.map(\.claim) == [.released])
        #expect(freed.attempts.map(\.cleanup) == [.confirmed] && freed.attempts.map(\.fence) == [.authorizationExpired])
        #expect(bench.simulator.stopped == [ready.udid] && bench.coordinator.snapshot().records.map(\.state) == [.released])
        #expect(bench.cache.snapshot().pinned.isEmpty && names(ready.evidence).contains("simulator-shutdown.log"))
        #expect(bench.executor.attempts.workers.map(\.quarantined) == [false] && bench.executor.attempts.attempts.first?.cleanup == .confirmed)
        #expect(bench.executor.reconcile() == freed && bench.simulator.stopped.count == 1)
        #expect(bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == nil)

        // A release the backend would not confirm is asked again, and the first stop's log is never overwritten.
        var gone = Script(tests: Fixture.passing)
        gone.process = process
        let unsure = try prepare(try scratch.directory(), script: gone)
        let udid = unsure.binding.resource.localResourceID
        unsure.bench.backend.answer { request -> [String: Any]? in
            guard request["operation"] == "release" else { return nil }
            return ["state": "quarantined", "token": request["token"] ?? "", "udid": udid, "blockers": ["owned simulator shutdown not confirmed"]]
        }
        let doubted = try unsure.bench.executor.execute(unsure.order).report
        #expect(doubted.verdict == .unableToVerify && doubted.cleanupConfirmed == false && doubted.fence == nil && doubted.doubts == [.cleanup])
        #expect(unsure.bench.supervisor.journaled.first?.claim == .held && unsure.bench.executor.attempts.workers.map(\.quarantined) == [true])
        let waiting = unsure.bench.executor.reconcile()
        #expect(waiting.quarantined && waiting.attempts.map(\.claim) == [.held] && waiting.attempts.map(\.fence) == [nil])
        unsure.bench.backend.answer(nil)
        let settled = unsure.bench.executor.reconcile()
        #expect(!settled.quarantined && settled.attempts.isEmpty && unsure.bench.supervisor.journaled.first?.claim == .released)
        #expect(unsure.bench.supervisor.journaled.first?.cleanup == .confirmed && unsure.bench.cache.snapshot().pinned.isEmpty)
        #expect(names(unsure.evidence).filter { $0.hasPrefix("simulator-shutdown") } == ["simulator-shutdown-recovery.log", "simulator-shutdown.log"])
    }

    @Test func onlyTheRecordedProcessLeadingItsOwnGroupIsEverSignalled() async throws {
        let owned = try StandIn(), bystander = try StandIn(), stubborn = try StandIn(ignoringTerm: true), orphaned = try StandIn()
        defer { for one in [owned, bystander, stubborn, orphaned] { one.end() } }
        let inspector = OwnedProcessInspector(grace: leaving)
        let child = try #require(owned.child)
        #expect(inspector.state(owned.record) == .running && inspector.state(child) == .running && getpgid(child.processID) == owned.record.processID)
        // The same number with another start is another process: a stranger.
        let reused = OwnedProcessRecord(processID: bystander.record.processID, startMicroseconds: bystander.record.startMicroseconds + 1)
        #expect(inspector.state(reused) == .replaced && !inspector.stopGroup(reused))
        // A process that does not lead its own group is never signalled through it.
        #expect(!inspector.stopGroup(child))
        // The kernel and launchd are never anything this service started.
        for number in [Int32(1), 0, -1] {
            let record = OwnedProcessRecord(processID: number, startMicroseconds: 1)
            #expect(inspector.state(record) == .unknown && !inspector.stopGroup(record))
        }
        // Another user's process is a stranger whatever was recorded.
        var foreign: OwnedProcessRecord?
        for number in Int32(2)...Int32(4000) where foreign == nil {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
            if proc_pidinfo(number, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid != getuid() {
                foreign = .init(processID: number, startMicroseconds: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
            }
        }
        if let foreign { #expect(inspector.state(foreign) == .replaced && !inspector.stopGroup(foreign)) }
        // This process, and the group it runs in.
        let me = try #require(OwnedProcessInspector.record(of: getpid()))
        #expect(inspector.state(me) == .running && !inspector.stopGroup(me))
        if let leader = OwnedProcessInspector.record(of: getpgid(0)) { #expect(!inspector.stopGroup(leader)) }
        // Through all of that, nothing was stopped.
        #expect(owned.alive && owned.childAlive && bystander.alive && bystander.childAlive && stubborn.alive && orphaned.alive)

        // The recorded leader of its own group is stopped with everything in the group, and nothing beside it.
        let stopped = try await offPool { inspector.stopGroup(owned.record) }
        #expect(stopped && inspector.state(owned.record) == .gone && settles { !owned.childAlive })
        #expect(inspector.stopGroup(owned.record))
        // A group that ignores the polite request is killed.
        let killed = try await offPool { inspector.stopGroup(stubborn.record) }
        #expect(killed && inspector.state(stubborn.record) == .gone && settles { !stubborn.childAlive })
        // A leader that is gone while its group is not: nothing is signalled, and it is not reported as stopped.
        kill(orphaned.record.processID, SIGKILL)
        #expect(settles { inspector.state(orphaned.record) == .gone })
        #expect(!inspector.stopGroup(orphaned.record) && orphaned.childAlive)
        let scratch = try Scratch(), binding = Fixture.binding()
        let recovery = try supervisor(scratch.directory(), processes: inspector)
        try #require(recovery.begin(binding.attempt, binding: binding, manifestDigest: "fixture") == nil)
        try #require(recovery.note(orphaned.record, for: binding))
        try #require(recovery.complete(binding.attempt, .infrastructureInconclusive) == nil)
        recovery.cleanup(binding.attempt, confirmed: false, released: false)
        let report = recovery.reconcile(.init(release: { _ in Issue.record("A descendant still holds the group"); return true }))
        #expect(report.quarantined && report.attempts.first?.processes == [.unknown] && orphaned.childAlive)
        #expect(bystander.alive && bystander.childAlive)
    }

    // MARK: A service restart

    @Test func aRestartMidRunFencesTheAttemptAndStopsOnlyWhatIsStillTheRecordedProcess() async throws {
        let scratch = try Scratch(), root = try scratch.directory(), clock = FixtureClock(), studio = RecordedStudio()
        let owned = try StandIn(), bystander = try StandIn()
        defer { owned.end(); bystander.end() }
        let package = try ArtifactPackageFixture.makePackage(), binding = Fixture.binding(), attempt = binding.attempt
        let order = Fixture.order(package, binding)
        var late: EvidenceReceipt?
        do {
            let during = Box<(@Sendable () -> Void)?>(nil)
            var script = Script(tests: Fixture.passing)
            script.process = owned.record
            script.during = { during.value?() }
            let ready = try prepare(root, script: script, lifetime: .init(journaled: true, clock: clock), package: package)
            let bench = ready.bench
            // The service is stopped here, mid-run. What the journal says at this moment is all the next lifetime has.
            during.value = { try? bench.keepJournalAsNow() }
            let result = try bench.executor.execute(order)
            during.value = nil
            #expect(result.report.verdict == .testsPassed)
            // What the run the stopped service started might still go on to report.
            late = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: order)
        }
        try Bench.restoreKeptJournal(root: root)
        let real = OwnedProcessInspector(grace: leaving)
        let bench = try Bench(root: root, lifetime: .init(journaled: true, restarted: true, staleLease: true, clock: clock, inspector: real))
        // Starting again ends the attempt. It runs nothing and stops nothing by itself.
        let restored = try #require(bench.supervisor.journaled.first)
        #expect(restored.finished && restored.outcome == .infrastructureInconclusive && restored.fence == .serviceRestarted && restored.claim == .stranded)
        #expect(restored.processes == [owned.record] && restored.owner == Fixture.localOwner)
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(!core.isActive && core.outcome == .infrastructureInconclusive && core.endReason == .invalidated && core.cleanup == .unconfirmed)
        #expect(bench.executor.attempts.workers.map(\.quarantined) == [true] && bench.executor.status == ExecutionReport())
        #expect(owned.alive && owned.childAlive && bench.runner.calls == 0)
        // Reconciling stops the recorded group, because it is provably still the recorded process, and nothing else.
        let found = try await offPool { bench.executor.reconcile() }
        #expect(found.attempts.map(\.processes) == [[.gone]] && found.attempts.map(\.fence) == [.serviceRestarted] && found.attempts.map(\.claim) == [.stranded])
        #expect(found.quarantined && found.attempts.map(\.cleanup) == [.unconfirmed])
        #expect(real.state(owned.record) == .gone && settles { !owned.childAlive } && bystander.alive && bystander.childAlive)
        // The earlier run's reservation is not this run's to release; its package is referenced again.
        #expect(bench.backend.requests.isEmpty && bench.simulator.stopped.isEmpty && bench.cache.snapshot().pinned.count == 1)
        // No new order is taken, by Core or by the lease backend.
        let retry = Fixture.binding(2, generation: 2)
        #expect(bench.supervisor.begin(retry.attempt, binding: retry, manifestDigest: digest) == .core(.workerQuarantined))
        #expect(bench.ask(retry).state != .admitted && refused(bench, Fixture.order(package, retry)) == .notReserved && bench.runner.calls == 0)
        // A result from the earlier run arriving now is not a result.
        #expect(bench.supervisor.complete(attempt, .succeeded) == .notActive && bench.supervisor.renew(attempt) == .notActive)
        let arrived = try #require(late)
        let withheld = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(arrived)
        #expect(withheld.stage == .withheld && withheld.refusal == "serviceRestarted" && studio.opens == 0)
        #expect(gate(package, binding, arrived, authority: bench.executor.attempts).diagnostics.map(\.issue) == [.unauthorizedAttempt])

        // A recorded number that now belongs to someone else is a stranger: never signalled, and never called gone.
        let other = try scratch.directory()
        let reused = OwnedProcessRecord(processID: bystander.record.processID, startMicroseconds: bystander.record.startMicroseconds + 1)
        do {
            let first = try supervisor(other, clock: clock)
            #expect(first.begin(attempt, binding: binding, manifestDigest: digest) == nil)
            first.note(reused, for: attempt)
        }
        let second = try supervisor(other, owner: Fixture.restartedOwner, clock: clock, processes: real)
        let seen = second.reconcile()
        #expect(seen.attempts.map(\.processes) == [[.replaced]] && seen.quarantined && seen.attempts.map(\.cleanup) == [.unconfirmed])
        #expect(bystander.alive && bystander.childAlive)

        // After this Mac itself restarted, a recorded number means nothing: it is not looked up and nothing is signalled.
        let booted = try scratch.directory(), recorded = RecordedProcesses()
        recorded.set(Fixture.recordedProcess, .running)
        do {
            let first = try supervisor(booted, clock: clock)
            #expect(first.begin(attempt, binding: binding, manifestDigest: digest) == nil)
            first.note(Fixture.recordedProcess, for: attempt)
        }
        let rebooted = QualifiedProcessIdentity(machine: Fixture.localOwner.machine, bootGeneration: AdmissionFixture.identifier(0xB007_0000, 2),
                                                processID: 99, startNanoseconds: 5)
        let third = try supervisor(booted, owner: rebooted, clock: clock, processes: recorded)
        let woke = third.reconcile()
        #expect(woke.attempts.map(\.processes) == [[.gone]] && recorded.stopRequests.isEmpty && woke.attempts.map(\.claim) == [.stranded] && woke.quarantined)
    }

    @Test func aFailureInterruptedByARestartIsDeliveredAfterItAndNothingIsRunAgain() throws {
        let scratch = try Scratch(), root = try scratch.directory(), clock = FixtureClock(), studio = RecordedStudio()
        let package = try ArtifactPackageFixture.makePackage(), binding = Fixture.binding()
        let order = Fixture.order(package, binding)
        var collected: EvidenceReceipt?, finished: PartitionResult?
        do {
            let ready = try prepare(root, script: failing, lifetime: .init(journaled: true, clock: clock), package: package)
            let bench = ready.bench
            let result = try bench.executor.execute(order)
            #expect(result.report.verdict == .testsFailed && result.report.fence == nil && result.report.cleanupConfirmed == true)
            let receipt = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(result, order: order)
            // The service is stopped while the receipt is on its way: the journal as it stood when the offer went out.
            let transport = NoticingTransport(studio) { try? bench.keepJournalAsNow() }
            studio.drop(after: 2)
            let first = ReceiptUploader(transport: transport, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(receipt)
            #expect(first.stage == .interrupted && studio.receipts.isEmpty && studio.sends == 2)
            collected = receipt; finished = result
        }
        try Bench.restoreKeptJournal(root: root)
        let receipt = try #require(collected), header = try receipt.header(), reference = EvidenceReceipt.reference(header)
        studio.drop(after: nil)
        let bench = try Bench(root: root, lifetime: .init(journaled: true, restarted: true, clock: clock))
        // The failure is still the attempt's own reported result, in the earlier run's name, with its cleanup confirmed.
        let core = try #require(bench.executor.attempts.attempts.first)
        #expect(core.outcome == .testFailed && core.endReason == .reported && core.cleanup == .confirmed && core.assignment.owner == Fixture.localOwner)
        #expect(bench.supervisor.journalState == .current && !bench.supervisor.report.quarantined && bench.supervisor.standing(of: binding.attempt) == .completed)
        // An upload under way when the service stopped is not known to have arrived.
        #expect(bench.supervisor.keptReceipts.map(\.stage) == [.interrupted] && bench.supervisor.keptReceipts.map(\.reference) == [reference])
        let uploader = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor)
        #expect(uploader.outbox.map(\.stage) == [.interrupted])
        // It is sent from its own kept bytes, and the Studio ends up with exactly the receipt that was collected.
        let resumed = uploader.resume()
        #expect(resumed.map(\.stage) == [.held] && studio.receipts == [reference] && studio.header(reference) == header)
        #expect(Set(studio.items(reference).keys) == Set(receipt.items.map(\.sha256)))
        let kept = try JSONDecoder().decode(EvidenceReceipt.self, from: try #require(studio.header(reference)))
        #expect(kept == receipt && kept.observation == .testsFailed && kept.failed == [Fixture.test("testKeepsItsTicket()").identity])
        #expect(bench.runner.calls == 0 && bench.simulator.stopped.isEmpty && bench.executor.status == ExecutionReport())
        #expect(uploader.resume().isEmpty && studio.receipts.count == 1 && bench.supervisor.report.receiptsKept == 1)
        #expect(gate(package, binding, receipt, authority: bench.executor.attempts, expected: failing.tests).verdict == .failed)
        // A later generation of the same partition is refused after the restart, and nothing runs.
        let retry = Fixture.binding(2, generation: 2)
        #expect(bench.ask(retry).state == .admitted)
        #expect(refused(bench, Fixture.order(package, retry)) == .authority(.retryNotAllowed) && bench.runner.calls == 0)
        #expect(bench.cache.snapshot().pinned.isEmpty && bench.executor.attempts.attempts == [core])
        // A second, different receipt for the attempt is still refused, by this uploader and by a new one.
        let directory = bench.roots.evidence.path + "/" + binding.backendAttemptID.uuidString.lowercased()
        try rewrite(directory + "/simulator-shutdown.log", Data("rewritten after the attempt was reported\n".utf8))
        let later = try ResultCollector(evidenceRoot: bench.roots.evidence).collect(try #require(finished), order: order)
        #expect(EvidenceReceipt.reference(try later.header()) != reference)
        let other = uploader.upload(later)
        #expect(other.stage == .refused && other.refusal == "attemptAlreadyReported" && studio.receipts == [reference])
        let again = ReceiptUploader(transport: studio, evidenceRoot: bench.roots.evidence, ledger: bench.supervisor).upload(later)
        #expect(again.refusal == "attemptAlreadyReported" && bench.supervisor.keptReceipts.map(\.reference) == [reference])
    }

    // MARK: A journal that cannot be trusted

    @Test func aJournalThatCannotBeTrustedRefusesNewWorkAndSaysWhy() throws {
        let scratch = try Scratch()
        let binding = Fixture.binding(), attempt = binding.attempt
        let another = Fixture.binding(9, partition: "another-partition")
        func url(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

        // A journal is one private file beside its lock, replaced whole, and has one owner at a time.
        let fresh = try scratch.directory()
        do {
            let first = try supervisor(fresh)
            #expect(first.journalState == .current && names(fresh) == ["recovery.json", "recovery.lock"])
            #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: url(fresh)) }
            #expect(first.begin(attempt, binding: binding, manifestDigest: digest) == nil)
            first.note(Fixture.recordedProcess, for: attempt); first.note(Fixture.recordedProcess, for: attempt)
            #expect(first.journaled.first?.processes == [Fixture.recordedProcess])
            #expect(first.complete(attempt, .succeeded) == nil)
            first.cleanup(attempt, confirmed: true, released: true)
            // A process named after the attempt ended is not the attempt's.
            first.note(.init(processID: 77, startMicroseconds: 1), for: attempt)
            #expect(first.journaled.first?.processes.count == 1 && first.fence(of: attempt) == nil)
            var info = stat()
            #expect(lstat(fresh + "/recovery.json", &info) == 0 && info.st_mode & 0o777 == 0o600 && info.st_nlink == 1)
            #expect(names(fresh) == ["recovery.json", "recovery.lock"])
        }
        let valid = try #require(FileManager.default.contents(atPath: fresh + "/recovery.json"))
        do {
            let again = try supervisor(fresh, owner: Fixture.restartedOwner)
            #expect(again.journalState == .current && again.snapshot.attempts.map(\.outcome) == [.succeeded])
            #expect(again.snapshot.attempts.map(\.endReason) == [.reported] && again.standing(of: attempt) == .completed)
            #expect(!again.report.quarantined && again.report.journal == .current && again.report.attempts.isEmpty)
            #expect(FileManager.default.contents(atPath: fresh + "/recovery.json") == valid)
        }

        /// A journal directory holding these bytes, as some earlier run might have left it.
        func left(_ bytes: Data, mode: Int = 0o600) throws -> String {
            let directory = try scratch.directory()
            #expect(FileManager.default.createFile(atPath: directory + "/recovery.json", contents: bytes, attributes: [.posixPermissions: mode]))
            return directory
        }
        /// What a service finds there, and what it says to a new order.
        func opened(_ directory: String, controller: ControllerIdentity = AdmissionFixture.controller) throws -> [String] {
            let found = try supervisor(directory, owner: Fixture.restartedOwner, controller: controller)
            let answer = found.begin(another.attempt, binding: another, manifestDigest: digest)
            return [found.journalState.rawValue, answer == .journal ? "journal" : answer == nil ? "taken" : "core",
                    found.report.quarantined ? "quarantined" : "available", String(found.snapshot.attempts.count)]
        }
        let untrusted = ["unreadable", "journal", "quarantined", "0"]
        // The helper's own files are accepted when they are a journal.
        #expect(try opened(try left(valid)) == ["current", "taken", "available", "2"])
        // Not a journal at all, and left exactly as it was found.
        let garbage = try left(Data("not a journal".utf8))
        #expect(try opened(garbage) == untrusted && FileManager.default.contents(atPath: garbage + "/recovery.json") == Data("not a journal".utf8))
        // A journal from a version this one does not know.
        var record = try JSONDecoder().decode(RecoveryRecord.self, from: valid)
        record.version = 2
        #expect(try opened(try left(try JSONEncoder().encode(record))) == untrusted)
        // Readable by others, a link, a second name, or not a file.
        #expect(try opened(try left(valid, mode: 0o644)) == untrusted)
        let linked = try scratch.directory()
        #expect(symlink(fresh + "/recovery.json", linked + "/recovery.json") == 0)
        #expect(try opened(linked) == untrusted)
        let twice = try left(valid)
        #expect(link(twice + "/recovery.json", twice + "/second-name") == 0)
        #expect(try opened(twice) == untrusted)
        let folder = try scratch.directory()
        #expect(mkdir(folder + "/recovery.json", 0o700) == 0)
        #expect(try opened(folder) == untrusted)
        // A history Core would never have allowed: a second attempt taken while the first was still uncleaned.
        record.version = 1
        let second = Fixture.binding(2, generation: 2)
        record.attempts = [.init(identity: attempt, owner: Fixture.localOwner, binding: binding, manifestDigest: digest, started: true, finished: true,
                                 outcome: .infrastructureInconclusive, fence: .authorizationExpired),
                           .init(identity: second.attempt, owner: Fixture.localOwner, binding: second, manifestDigest: digest, started: true)]
        #expect(try opened(try left(try JSONEncoder().encode(record))) == untrusted)
        // An attempt that belonged to another Mac.
        let elsewhere = QualifiedProcessIdentity(machine: AdmissionFixture.controller.machine, bootGeneration: Fixture.localOwner.bootGeneration, processID: 7, startNanoseconds: 1)
        record.attempts = [.init(identity: attempt, owner: elsewhere, binding: binding, manifestDigest: digest, started: true)]
        #expect(try opened(try left(try JSONEncoder().encode(record))) == untrusted)
        // Another controller's journal, or one written for a later instance of this controller than the one presented.
        let foreign = ControllerIdentity(machine: AdmissionFixture.source.machine, instanceID: newer.instanceID, epoch: 1)
        #expect(try opened(try left(valid), controller: foreign) == untrusted)
        let later = try left(valid)
        // A newer instance of the same controller is the same controller, and what it finds is kept under its name.
        #expect(try opened(later, controller: newer) == ["current", "core", "available", "1"])
        #expect(try opened(later) == ["unreadable", "journal", "quarantined", "0"])
        #expect(JournalState.unreadable.label == "Recovery record unreadable — new work refused")

        // A change that cannot be written is a change that is not made.
        let locked = try scratch.directory()
        let stuck = try supervisor(locked)
        #expect(chmod(locked, 0o500) == 0)
        #expect(stuck.begin(attempt, binding: binding, manifestDigest: digest) == .journal && stuck.journalState == .unwritable)
        #expect(stuck.snapshot.attempts.isEmpty && stuck.report.quarantined && stuck.report.journal.label == "Recovery record not written — new work refused")
        #expect(chmod(locked, 0o700) == 0)
        #expect(stuck.begin(attempt, binding: binding, manifestDigest: digest) == .journal && stuck.snapshot.attempts.isEmpty)
        // Through the executor the order is refused before anything is started, stopped, released or referenced.
        let ready = try prepare(try scratch.directory())
        #expect(chmod(ready.bench.root + "/journal", 0o500) == 0)
        #expect(refused(ready.bench, ready.order) == .journal && ready.bench.runner.calls == 0 && ready.bench.cache.snapshot().pinned.isEmpty)
        #expect(chmod(ready.bench.root + "/journal", 0o700) == 0)
        let status = ready.bench.executor.status
        #expect(status.stage == .refused && status.refusal == "journal" && status.refusalLabel == "Recovery record unavailable")
        #expect(ready.bench.coordinator.snapshot().records.map(\.state) == [.admitted] && ready.bench.simulator.stopped.isEmpty)
        #expect(ready.bench.executor.attempts.attempts.isEmpty && names(ready.bench.roots.evidence.path).isEmpty)

        // The journal holds a bounded number of attempts. A full one still records the end of what it holds.
        let small = try scratch.directory()
        let bounded = try supervisor(small, limit: 1)
        #expect(bounded.begin(attempt, binding: binding, manifestDigest: digest) == nil)
        #expect(bounded.begin(another.attempt, binding: another, manifestDigest: digest) == .core(.workerBusy))
        #expect(bounded.complete(attempt, .succeeded) == nil)
        bounded.cleanup(attempt, confirmed: true, released: true)
        #expect(bounded.begin(another.attempt, binding: another, manifestDigest: digest) == .journal && bounded.journalState == .current)
        #expect(bounded.snapshot.attempts.count == 1 && bounded.journaled.map(\.cleanup) == [.confirmed])

        // The directory itself must be this user's, private and canonical.
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: url(scratch.root + "/missing")) }
        let open = try scratch.directory()
        #expect(chmod(open, 0o755) == 0)
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: url(open)) }
        #expect(throws: JournalFailure.storage) { try RecoveryJournal(directory: url(scratch.root + "/../" + URL(fileURLWithPath: scratch.root).lastPathComponent)) }

        // A kept receipt is its own bytes under their own hash, or it is nothing.
        let receipts = try scratch.directory()
        let bytes = Data("{\"kept\":true}".utf8), reference = EvidenceReceipt.reference(bytes)
        do {
            let journal = try RecoveryJournal(directory: url(receipts))
            try journal.keep(reference: reference, header: bytes)
            try journal.keep(reference: reference, header: bytes)
            #expect(journal.header(reference) == bytes && names(receipts) == ["receipt-" + reference + ".json", "recovery.lock"])
            #expect(throws: JournalFailure.storage) { try journal.keep(reference: String(repeating: "g", count: 64), header: bytes) }
            #expect(throws: JournalFailure.storage) { try journal.keep(reference: digest, header: bytes) }
            #expect(journal.header("../recovery") == nil && journal.header(digest) == nil)
        }
        // One whose bytes changed while the service was stopped is not offered to the Studio.
        let studio = RecordedStudio()
        do {
            let keeper = try supervisor(receipts)
            keeper.keep(UploadReport(stage: .interrupted, reference: reference, attempt: attempt), header: bytes)
            #expect(keeper.keptHeader(reference) == bytes && keeper.report.receiptsKept == 1)
        }
        try rewrite(receipts + "/receipt-" + reference + ".json", Data("{\"kept\":false}".utf8))
        #expect(chmod(receipts + "/receipt-" + reference + ".json", 0o600) == 0)
        let reopened = try supervisor(receipts, owner: Fixture.restartedOwner)
        #expect(reopened.keptHeader(reference) == nil && reopened.keptReceipts.map(\.stage) == [.interrupted])
        let lost = ReceiptUploader(transport: studio, evidenceRoot: url(scratch.root), ledger: reopened).resume()
        #expect(lost.map(\.stage) == [.refused] && lost.map(\.refusal) == ["receiptLost"] && studio.opens == 0)
        #expect(reopened.keptReceipts.map(\.stage) == [.refused])

        // Without a journal the outbox lives as long as its owner, and says so.
        let memory = try AuthoritySupervisor(controller: AdmissionFixture.controller, clock: FixtureClock(), localOwner: Fixture.localOwner, processes: RecordedProcesses())
        memory.keep(UploadReport(stage: .interrupted, reference: reference, attempt: attempt), header: bytes)
        memory.keep(UploadReport(stage: .held, reference: reference, attempt: attempt), header: nil)
        memory.keep(UploadReport(stage: .held), header: bytes)
        #expect(memory.keptHeader(reference) == bytes && memory.keptReceipts.map(\.stage) == [.held] && memory.report.journal == .none)
        #expect(memory.reconcile() == memory.report && JournalState.none.label == "Recovery record not kept")
    }

    // MARK: What a person reads

    @Test @MainActor func recoveryLabelsCoverEveryLocaleAndFixturesRenderAndExport() async throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let heading = "Fixture — recorded recovery, no process stopped and no Studio contacted"
        let rows = ["Recovery", "Attempt fenced", "Its result cannot count toward a gate", "Capacity quarantined — cleanup not confirmed", "Capacity available",
                    "No fenced attempts", "No owned process recorded", heading, UploadStage.withheld.label, ExecutionRefusal.journal.label]
        let labels = rows + FenceReason.allCases.map(\.label) + ClaimStanding.allCases.map(\.label) + OwnedProcessState.allCases.map(\.label)
            + JournalState.allCases.map(\.label)
        #expect(Set(labels).count == 27 && labels.count == 27)
        let counts = ["%lld receipts kept for the Studio", "%lld receipts withheld"]
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label, "\(language): \(label)") }
            }
            for key in counts {
                let one = AttemptDetailView.count(key, 1, language), two = AttemptDetailView.count(key, 2, language)
                #expect(one.contains("1") && two.contains("2") && !one.contains("%") && !two.contains("%") && !one.contains("lld"), "\(language): \(key)")
                if language != "en" { #expect(two != AttemptDetailView.count(key, 2, "en"), "\(language): \(key)") }
                if language != "ja" { #expect(one.replacingOccurrences(of: "1", with: "") != two.replacingOccurrences(of: "2", with: ""), "\(language): \(key)") }
            }
        }
        #expect(AttemptDetailView.count("%lld receipts withheld", 1, "en") == "1 receipt withheld" && AttemptDetailView.count("%lld receipts withheld", 0, "en") == "0 receipts withheld")
        #expect(AttemptDetailView.count("%lld receipts kept for the Studio", 2, "de") == "2 Belege für das Studio aufbewahrt")
        #expect(Set(OwnedProcessState.allCases.map(RecoveryView.symbol)).count == 4 && Set(ClaimStanding.allCases.map(RecoveryView.symbol)).count == 3)
        #expect(AttemptDetailView.symbol(UploadStage.withheld) == "hand.raised.slash")

        // Every replay renders and every language renders, one of each at a time.
        #expect(RecoveryFixture.names == ["disconnect", "late-success", "restart", "restart-running", "quarantined"] && RecoveryFixture.names.count == WorkerStrings.languages.count)
        var replays: [String: RecoveryFixture.Replay] = [:]
        for (index, (name, language)) in zip(RecoveryFixture.names, WorkerStrings.languages).enumerated() {
            let replay = try RecoveryFixture.run(name, scratch: root)
            replays[name] = replay
            let image = try #require(NSBitmapImageRep(data: NativeRecoveryCapture.png(replay: replay, language: language, dark: index % 2 == 1)))
            #expect(image.pixelsWide == 880 && image.pixelsHigh > 400)
            // A replay says what it is and carries no path on this Mac, and no backend token.
            let exported = String(decoding: try JSONEncoder().encode(replay), as: UTF8.self)
            #expect(!exported.contains(scratch.root) && !exported.contains("/Users/") && !exported.contains("/Volumes/") && !exported.contains("00000000-0000-0000-0000-000000000001"))
            #expect(replay.label == "recorded recovery with stand-in processes, lease and Studio: nothing was stopped, run or sent")
            #expect(!replay.executionEnabled && !replay.xcodeInvoked && !replay.studioContacted && !replay.processSignalled && replay.leftovers.isEmpty)
            await Task.yield()
        }
        let disconnect = try #require(replays["disconnect"]), lateSuccess = try #require(replays["late-success"]), restart = try #require(replays["restart"])
        let running = try #require(replays["restart-running"]), quarantined = try #require(replays["quarantined"])
        let kept = ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"]
        // The controller went quiet: the owned group stopped, the place given back, the result withheld.
        #expect(disconnect.report.fence == .authorizationExpired && disconnect.report.verdict == .unableToVerify && disconnect.report.cleanupConfirmed == true)
        #expect(disconnect.attemptEndReason == .authorizationExpired && disconnect.attemptCleanup == .confirmed && disconnect.stopRequests == 1)
        #expect(!disconnect.recovery.quarantined && disconnect.recovery.attempts.map(\.claim) == [.released] && disconnect.simulatorsStopped.count == 1)
        #expect(disconnect.uploads.map(\.stage) == [.withheld] && disconnect.studioOpens == 0 && disconnect.nextOrder == nil && disconnect.evidenceKept == kept)
        // A pass that arrived after the attempt was replaced.
        #expect(lateSuccess.report.fence == .superseded && lateSuccess.report.doubts == [.authority] && lateSuccess.report.verdict == .unableToVerify)
        #expect(lateSuccess.attemptOutcome == .infrastructureInconclusive && lateSuccess.attemptEndReason == .invalidated && lateSuccess.stopRequests == 0)
        #expect(lateSuccess.uploads.map(\.stage) == [.withheld] && lateSuccess.uploads.map(\.refusal) == ["superseded"] && lateSuccess.studioOpens == 0)
        #expect(lateSuccess.studioReceipts.isEmpty && lateSuccess.recovery.receiptsWithheld == 1 && lateSuccess.cachePinned == 0)
        // A failure whose upload a restart interrupted: delivered afterwards, and never retried.
        #expect(restart.report.verdict == .testsFailed && restart.report.fence == nil && restart.uploads.map(\.stage) == [.interrupted, .held])
        #expect(restart.studioReceipts.count == 1 && restart.nextOrder == "retryNotAllowed" && restart.recovery.attempts.isEmpty && !restart.recovery.quarantined)
        #expect(restart.attemptOutcome == .testFailed && restart.attemptEndReason == .reported && restart.attemptCleanup == .confirmed)
        #expect(restart.recovery.receiptsKept == 1 && restart.evidenceKept == kept && restart.receipt?.observation == .testsFailed)
        // The service restarted while the tests ran: fenced, its recorded process stopped, the place still unavailable.
        #expect(running.report == ExecutionReport() && running.receipt == nil && running.uploads.isEmpty && running.studioOpens == 0)
        #expect(running.recovery.quarantined && running.recovery.attempts.map(\.fence) == [.serviceRestarted] && running.recovery.attempts.map(\.claim) == [.stranded])
        #expect(running.recovery.attempts.map(\.processes) == [[.gone]] && running.recovery.attempts.map(\.cleanup) == [.unconfirmed] && running.stopRequests == 1)
        #expect(running.nextOrder == "workerQuarantined" && running.cachePinned == 1 && running.simulatorsStopped.isEmpty && running.attemptEndReason == .invalidated)
        // A test process that would not leave: nothing released, nothing new taken.
        #expect(quarantined.report.fence == .authorizationExpired && quarantined.report.cleanupConfirmed == false && quarantined.stopRequests == 2)
        #expect(quarantined.recovery.quarantined && quarantined.recovery.attempts.map(\.claim) == [.held] && quarantined.recovery.attempts.map(\.processes) == [[.running]])
        #expect(quarantined.nextOrder == "workerQuarantined" && quarantined.cachePinned == 1 && quarantined.simulatorsStopped.isEmpty)
        #expect(quarantined.uploads.map(\.stage) == [.withheld] && quarantined.studioOpens == 0)

        // What is said, in order, without drawing it.
        let lines = RecoveryView.lines(quarantined.recovery, language: "en").map(\.text)
        #expect(lines.first == "Capacity quarantined — cleanup not confirmed" && lines.contains("Attempt fenced: Authorization expired"))
        #expect(lines.contains("Owned process still running") && lines.contains("Simulator place still held") && lines.contains("Cleanup not confirmed"))
        #expect(lines.contains("Recovery record current") && lines.suffix(2) == ["0 receipts kept for the Studio", "1 receipt withheld"])
        let quiet = RecoveryView.lines(RecoveryReport(), language: "en").map(\.text)
        #expect(quiet == ["Capacity available", "Recovery record not kept", "No fenced attempts", "0 receipts kept for the Studio", "0 receipts withheld"])
        let unrecorded = RecoveryReport(journal: .current, quarantined: true, attempts: [.init(identity: Fixture.binding().attempt, outcome: .infrastructureInconclusive,
            fence: .serviceRestarted, cleanup: .confirmed, claim: .stranded, recordedProcesses: 0, processes: [])])
        let said = RecoveryView.lines(unrecorded, language: "en").map(\.text)
        #expect(said.contains("No owned process recorded") && said.contains("Simulator place held by an earlier service run") && said.contains("Cleanup confirmed"))
        #expect(said.contains("Attempt fenced: Worker service restarted"))
        let short = try #require(NSBitmapImageRep(data: NativePairingCapture.render(RecoveryView(report: RecoveryReport(), language: "ja").frame(width: 440))))
        let long = try #require(NSBitmapImageRep(data: NativePairingCapture.render(RecoveryView(report: quarantined.recovery, language: "ja").frame(width: 440))))
        #expect(short.pixelsHigh > 40 && long.pixelsHigh > short.pixelsHigh)
        // A fenced attempt says so wherever the attempt is shown.
        let plain = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: restart.report, language: "de").frame(width: 440))))
        var marked = restart.report
        marked.fence = .clockUnreliable
        let fenced = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: marked, language: "de").frame(width: 440))))
        #expect(fenced.pixelsHigh > plain.pixelsHigh)

        let options = try WorkerOptions.parse(["--recovery-fixture", "disconnect", "--recovery-scratch", scratch.root])
        #expect(options.recoveryFixture == "disconnect" && options.recoveryScratch == scratch.root)
        for arguments in [["--recovery-fixture", "live", "--recovery-scratch", scratch.root], ["--recovery-fixture", "restart"],
                          ["--recovery-scratch", scratch.root], ["--recovery-fixture", "restart", "--recovery-scratch", "relative"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(arguments) }
        }
        try WorkerOptions.parse(["--recovery-fixture", "restart", "--recovery-scratch", scratch.root, "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--recovery-fixture", "quarantined", "--recovery-scratch", scratch.root, "--language", "fr", "--appearance", "dark", "--capture", "/dev/null"]).export()
        #expect(throws: (any Error).self) {
            try WorkerOptions.parse(["--recovery-fixture", "restart", "--recovery-scratch", scratch.root + "/missing", "--capture", "/dev/null"]).export()
        }
        #expect(throws: Fixture.Invalid.self) { try RecoveryFixture.run("live", scratch: root) }
        #expect(throws: Fixture.Invalid.self) { try RecoveryFixture.run("restart", scratch: URL(fileURLWithPath: scratch.root + "/missing")) }
        #expect(names(scratch.root).isEmpty)
    }
}

extension RecoveryTests {
    @MainActor private func pairedReplay(_ storage: WorkerStorage, clock: FixtureClock, expire: Bool) async throws {
        let peer = PairingFixture.peer
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let candidate = try store.propose(peer: peer, binding: Data(repeating: 7, count: 64))
        try store.approve(token: candidate.token)
        let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
        defer { connection.close() }
        let pairing = PairingService(store: store, dialer: dialer, worker: PairingFixture.worker, identity: PairingFixture.identity())
        let service = try ServiceAuthority(storage: storage, owner: Fixture.localOwner, clock: clock)
        let admission = AdmissionService(coordinator: .init(source: AdmissionFixture.source, open: { throw AdmissionFailure.unavailable }))
        ServiceAuthority.connect(pairing, authority: service, admission: admission)
        #expect(service.canAdmit)
        let binding = Fixture.binding(controller: peer.identity), attempt = binding.attempt
        let url = try #require(storage.journal).appendingPathComponent(RecoveryJournal.fileName)
        func disk() throws -> JournaledAttempt {
            let record = try JSONDecoder().decode(RecoveryRecord.self, from: Data(contentsOf: url))
            return try #require(record.attempts.first)
        }
        func bytes(_ operation: ControlOperation) throws -> Data {
            try ControlFrameCodec.encode(.init(version: .init(minor: 3), requestID: UUID(), operation: operation))
        }
        func stream(_ operations: [ControlOperation]) async throws -> ProductLane {
            dialer.controlBytes = try operations.reduce(Data()) { try $0 + bytes($1) }
            try await connection.reconnect(.init(host: "fixture.invalid", port: 4433))
            return try connection.productLane(cache: nil)
        }
        func deliver(_ lane: ProductLane) async throws {
            try await pairing.onControl(connection.receiveControl(), lane)
        }

        let present = ControlOperation.presentController(peer.identity)
        let renewal = ControlOperation.renewAttempt(attempt, sequence: 7)
        let acquire = ControlOperation.admissionRequest(.init(binding: binding, sequence: 1, action: .acquire(label: "fixture")))
        let first = try await stream([acquire, .heartbeat(sequence: 1), present, renewal])
        // The pre-presentation 1.2 route still reaches admission and attempts
        // to publish its reply. This replay does not start a live sender.
        await #expect(throws: PairingFailure.closed) { try await deliver(first) }
        try await deliver(first)
        try await deliver(first)
        let owner = try #require(service.supervisor)
        try #require(owner.begin(attempt, binding: binding, manifestDigest: digest) == nil)
        clock.advance(seconds: 80)
        try await deliver(first)
        let renewed = try disk()
        #expect(renewed.renewalSequence == 7 && !renewed.finished)
        first.cancel()
        connection.close()
        clock.advance(seconds: 20)
        let other = Fixture.binding(generation: 2, controller: peer.identity).attempt
        let second = try await stream([renewal, present, renewal, renewal, .invalidateAttempt(other),
                                      expire ? .renewAttempt(attempt, sequence: 8) : .invalidateAttempt(attempt)])
        await #expect(throws: PairingFailure.wrongOperation) { try await deliver(second) }
        try await deliver(second)
        await #expect(throws: PairingFailure.closed) { try await deliver(first) }
        await #expect(throws: PairedAuthorityRejection.replayedRenewal) { try await deliver(second) }
        await #expect(throws: AuthorityRefusal.self) { try await deliver(second) }
        #expect(service.supervisor === owner)
        #expect(try disk() == renewed)
        #expect(owner.fence(of: attempt) == nil)
        if expire {
            clock.advance(seconds: 70)
            await #expect(throws: AuthorityRefusal.self) { try await deliver(second) }
        } else {
            try await deliver(second)
        }
        let reason: FenceReason = expire ? .authorizationExpired : .superseded
        #expect(owner.standing(of: attempt) == .fenced(reason))
        #expect(try disk().fence == reason)
        #expect(!service.canAdmit)
        #expect(admission.blockers() == ["Worker recovery unavailable"])
        #expect(throws: TrustRejection.controllerMismatch) {
            try store.frame(bytes(.invalidateAttempt(Fixture.binding().attempt)), peer: peer)
        }
        let wrongEpoch = ControllerIdentity(machine: peer.identity.machine, instanceID: peer.identity.instanceID, epoch: 2)
        #expect(throws: TrustRejection.controllerMismatch) {
            try store.frame(bytes(renewal), peer: .init(identity: wrongEpoch, fingerprint: peer.fingerprint))
        }
        #expect(throws: TrustRejection.pinMismatch) {
            try store.frame(bytes(renewal), peer: .init(identity: peer.identity, fingerprint: ControllerFixtureStream.workerKey))
        }
    }

    @Test @MainActor func aFailedWriteNeverExtendsAnAttempt() throws {
        let scratch = try Scratch()
        let storage = WorkerStorage.scratch(URL(fileURLWithPath: try scratch.directory()))
        let directory = try #require(storage.journal).path
        let clock = FixtureClock()
        let service = try ServiceAuthority(storage: storage, owner: Fixture.localOwner, clock: clock)
        let peer = PairingFixture.peer
        let approval = ControllerApproval.approved(.init(machine: peer.identity.machine, instanceID: peer.identity.instanceID,
                                                          fingerprint: peer.fingerprint))
        func send(_ identity: ControllerIdentity, operation: ControlOperation? = nil) throws {
            let live = PresentedController(identity: identity, fingerprint: peer.fingerprint)
            let frame = ControlFrame(version: .init(minor: 3), requestID: UUID(), operation: .presentController(identity))
            let presentation = try PairedAuthority(presentation: ControlFrameCodec.encode(frame), approval: approval, peer: live)
            let command = operation.map { ControlFrame(version: .init(minor: 3), requestID: UUID(), operation: $0) }
            try service.receive(command ?? frame, presentation: presentation, peer: live, approval: approval)
        }
        try send(peer.identity)
        let later = ControllerIdentity(machine: peer.identity.machine, instanceID: peer.identity.instanceID, epoch: 2)
        try send(later)
        #expect(throws: AuthorityRefusal.core(.invalidControllerChange)) { try send(peer.identity) }
        let owner = try #require(service.supervisor)
        let current = Fixture.binding(controller: later)
        try #require(owner.begin(current.attempt, binding: current, manifestDigest: digest) == nil)
        let directoryMode = try FileManager.default.attributesOfItem(atPath: directory)[.posixPermissions] as? NSNumber
        try #require(directoryMode?.intValue == 0o700)
        try #require(chmod(directory, 0o500) == 0)
        defer { _ = chmod(directory, 0o700) }
        clock.advance(seconds: 80)
        #expect(throws: AuthorityRefusal.journal) { try send(later, operation: .renewAttempt(current.attempt, sequence: 1)) }
        clock.advance(seconds: 10)
        owner.tick()
        #expect(owner.fence(of: current.attempt) == .authorizationExpired)
        #expect(owner.journalState == .unwritable)
        #expect(!service.canAdmit)
    }

    @Test @MainActor func pairedJournalRetainsItsFenceAcrossReconnectSleepAndRestart() async throws {
        let scratch = try Scratch()
        let local = try ServiceAuthority.localOwner(AdmissionFixture.source.machine)
        #expect(local.processID == getpid())
        #expect(local.startNanoseconds / 1000 == OwnedProcessInspector.record(of: getpid())?.startMicroseconds)
        #expect(throws: JournalFailure.storage) {
            try ServiceAuthority(storage: WorkerStorage.scratch(URL(fileURLWithPath: "/")), owner: local)
        }
        for expire in [false, true] {
            let storage = WorkerStorage.scratch(URL(fileURLWithPath: try scratch.directory()))
            try await pairedReplay(storage, clock: FixtureClock(), expire: expire)
            let restarted = try ServiceAuthority(storage: storage, owner: Fixture.restartedOwner)
            let restored = try #require(restarted.supervisor?.journaled.first)
            #expect(restored.renewalSequence == 7)
            #expect(restored.fence == (expire ? .authorizationExpired : .superseded))
            #expect(restored.claim == .stranded)
            #expect(!restarted.canAdmit)
        }
    }
}
