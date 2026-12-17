import Foundation
import os
import SignalboxCore

// Runs one admitted unit partition through the verifier's execution adapter and reports what came back.
//
// The adapter is claude-config's `UnitExecutor` (`scripts/PreparedArtifacts`, result `verifier-unit-execution-v1`,
// commit 9975a35). It owns the fixed `xcodebuild … test-without-building` invocation, the test process group and
// the result extraction. This file is the native owner around it. It decides whether an order may run at all,
// answers the adapter's four owner questions from this service's own cache, reservation and Core attempt
// authority, and checks the returned result against what was admitted. It holds no command, argument list,
// test filter or build step, and nothing here can make one.
//
// The seam below mirrors the adapter's public API one for one. Its production conformer is the adapter started
// as a pinned child process (UnitExecutorChild.swift, DECISIONS.md D-05). See docs/EXECUTION.md.
//
// A verdict here is this Worker's observation of its own partition. It is never a gate, landing or acceptance.

/// What the paired controller asked for. Trusted input: the authenticated route vouches for every part.
struct PartitionOrder: Equatable, Sendable {
    let command: PartitionCommand
    let envelope: RunEnvelope
    /// The declaration the artifact was admitted under, the Studio's relocation evidence included.
    let offer: ArtifactOffer
    var attempt: AttemptIdentity {
        .init(run: command.attempt.run, partitionID: command.attempt.partitionID, generation: command.attempt.generation)
    }
}

/// Where attempts may write. Each is a real, private directory of this user; every attempt gets its own child.
struct ExecutionRoots: Equatable, Sendable {
    let arena: URL
    let evidence: URL
}

/// What the adapter re-reads while it works (its `UnitExecutionAuthorization`).
struct UnitRunAuthorization: Sendable {
    var authority: AttemptAuthority
    let envelope: RunEnvelope
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let manifest: ArtifactManifest
    let package: URL
    let location: ArtifactExecutionLocation
    let remoteEvidence: ArtifactRemoteEvidence?
    let capabilities: WorkerCapabilities
}

/// The adapter's owner seam (its `UnitExecutionOwner`). Every answer comes from this service's own state.
protocol UnitRunOwner: AnyObject {
    func currentExecution(for binding: AdmissionBinding) throws -> UnitRunAuthorization
    /// The lease backend's own current reply for this reservation, original token included.
    func currentAdmission(for binding: AdmissionBinding) throws -> Data
    func recordProcess(_ process: OwnedProcessRecord, for binding: AdmissionBinding) -> Bool
    /// With `processExited` the owner stops its reserved simulator and releases; without, it holds everything.
    func finishExecution(for binding: AdmissionBinding, processExited: Bool) throws -> Bool
}

/// What the adapter returns (its `UnitExecutionResult`), as this product reads it.
struct UnitRunRecord: Equatable, Sendable {
    var resultDirectory: URL
    var receipt: ResultReceipt
    var exitCode: Int
    var cleanupConfirmed: Bool
    var manifestDigest: ArtifactDigest
    var provenanceDigest: ArtifactDigest
    /// The bundle paths the adapter's sealed selection isolated.
    var isolation: [String]
}

/// One call into the adapter (`UnitExecutor.execute`). It blocks, so it runs on the owner's own queue.
protocol UnitRunning: Sendable {
    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity,
             roots: ExecutionRoots) throws -> UnitRunRecord
}

/// Why an order did not run. Nothing was started unless the report says so.
enum ExecutionRefusal: Error, Equatable, Sendable {
    case busy, artifactNotAdmitted, artifactChanged
    case simulatorUI, pointerUI, physicalDevice, selectionUnsupported
    case workMismatch, capabilitiesUnknown
    /// Core's concrete result for the toolchain, work kind or remote conditions.
    case eligibility(ArtifactRejection)
    case notReserved, storage
    case authority(AttemptRejection)
    /// The recovery journal could not record the attempt, so it was not taken.
    case journal
    /// The adapter refused, or failed before it could return a result.
    case adapter
    /// There was no adapter to ask: its script is absent or not the pinned one, or this host has no engine
    /// prepared. None of the owner's questions was asked, so nothing was started and nothing is left to clean.
    case adapterUnavailable

    var code: String {
        switch self {
        case .eligibility(let rejection): rejection.rawValue
        case .authority(let rejection): rejection.rawValue
        default: String(describing: self)
        }
    }
    /// The catalogue key a person reads. One label may cover several codes.
    var label: String {
        switch self {
        case .busy: "Another attempt is running"
        case .artifactNotAdmitted: "Artifact not admitted"
        case .artifactChanged: "Cached artifact changed"
        case .simulatorUI: "Simulator UI tests are not enabled"
        case .pointerUI: "Pointer UI tests never run on a Worker"
        case .physicalDevice: "Device tests never run on a Worker"
        case .selectionUnsupported: "Test selection not supported"
        case .workMismatch: "Order does not match the artifact"
        case .capabilitiesUnknown: ArtifactRefusalReason.toolchainUnknown.label
        case .eligibility(let rejection): ArtifactRefusalReason.eligibility(rejection).label
        case .notReserved: "Simulator not reserved"
        case .storage: "Execution storage unavailable"
        case .authority(.admissionStopped): "Not taking new work"
        case .authority: "Attempt is not current"
        case .journal: "Recovery record unavailable"
        case .adapter: "Execution adapter refused"
        case .adapterUnavailable: "Execution adapter unavailable"
        }
    }
    static let labels = ["Another attempt is running", "Artifact not admitted", "Cached artifact changed",
                         "Simulator UI tests are not enabled", "Pointer UI tests never run on a Worker",
                         "Device tests never run on a Worker", "Test selection not supported", "Order does not match the artifact",
                         "Simulator not reserved", "Execution storage unavailable", "Attempt is not current", "Not taking new work", "Recovery record unavailable",
                         "Execution adapter refused", "Execution adapter unavailable"]
}

enum ExecutionStage: String, Codable, Sendable, CaseIterable {
    case idle, checking, running, finished, refused
    var label: String {
        switch self {
        case .idle: "No attempt"
        case .checking: "Checking the order"
        case .running: "Running tests"
        case .finished: "Attempt finished"
        case .refused: "Order refused"
        }
    }
}

/// What this Worker saw of its own partition, in the verifier's three outcomes.
enum ExecutionVerdict: String, Codable, Sendable, CaseIterable {
    case testsPassed, testsFailed, unableToVerify
    var label: String {
        switch self {
        case .testsPassed: "Tests passed"
        case .testsFailed: "Tests failed"
        case .unableToVerify: "Unable to verify"
        }
    }
}

/// A reason a returned result is not taken as returned. The first group means the result is not this
/// attempt's at all, so neither its pass nor its failure counts.
enum ExecutionDoubt: String, Codable, Sendable, CaseIterable {
    case attempt, owner, manifest, work, selection, location, invocation
    case exitCode, collection, noTests, allSkipped, bundles, contradiction, rawResult, log, cleanup, authority
    var foreign: Bool { [.attempt, .owner, .manifest, .work, .selection, .location, .invocation].contains(self) }
}

/// The latest attempt as a person may read it. Identities are verbatim; no absolute path on this Mac appears.
struct ExecutionReport: Codable, Equatable, Sendable {
    var stage = ExecutionStage.idle
    var attempt: AttemptIdentity?
    var manifestDigest: String?
    var candidateTree: String?
    var plan: String?
    var configuration: String?
    var verdict: ExecutionVerdict?
    var exitCode: Int?
    var parseState: ResultParseState?
    var bundlePaths: [String] = []
    /// The tests the adapter's extraction named, each with its own outcome.
    var tests: [ResultTest] = []
    /// The raw result bundle and log, relative to the evidence root.
    var rawResult: String?
    var log: String?
    var cleanupConfirmed: Bool?
    var doubts: [ExecutionDoubt] = []
    var refusal: String?
    var refusalLabel: String?
    /// The check the adapter's own `refused` line named (`owner`, `roots`, `configuration`, `adapter` or
    /// `oversized`), and its fixed reason text when it gave one that names no path. Without these an adapter
    /// refusal reads only as `adapter`, and nothing on this Mac says which check refused (B-20).
    var adapterRefusal: String?
    /// The attempt ended before the adapter started any test process: no test ran (B-24).
    var beforeAnyTest: Bool?
    var adapterDetail: String?
    /// Why the attempt lost its authority, when it did. Whatever it then returned cannot count toward a gate.
    var fence: FenceReason?
    func count(_ outcome: ResultTestOutcome) -> Int { tests.filter { $0.outcome == outcome }.count }
}

/// One finished attempt: the adapter's own Core receipt, where the raw evidence lies, and this Worker's reading.
struct PartitionResult: Equatable, Sendable {
    let receipt: ResultReceipt
    let directory: URL
    let rawResult: URL
    let report: ExecutionReport
}

/// One serial owner of execution for this machine and user: one attempt at a time, each run once.
final class PartitionExecutor: UnitRunOwner, @unchecked Sendable {
    private struct Active: Sendable {
        let order: PartitionOrder
        let binding: AdmissionBinding
        let object: ArtifactCacheObject
        let manifest: ArtifactManifest
        var finished = false
        /// True once the adapter has asked any of the owner's four questions. It starts nothing before one.
        var asked = false
        /// True once the adapter has asked to record a test process or to finish one: a test may have started.
        var launched = false
    }
    private let cache: ArtifactCache
    private let admission: AdmissionCoordinator
    private let runner: any UnitRunning
    private let simulator: any OwnedSimulatorStopping
    private let capabilities: @Sendable () -> WorkerCapabilities?
    private let localOwner: QualifiedProcessIdentity
    private let roots: ExecutionRoots
    private let lock = NSLock()
    /// The owner of Core's attempt authority and of the journal that outlives this process.
    let supervisor: AuthoritySupervisor
    private var active: Active?
    private var current = ExecutionReport()

    /// `controller` is the pinned paired controller; `localOwner` is this service process's own identity.
    /// `capabilities` is this Worker's observed toolchain, nil while unknown. Without a `supervisor` the
    /// attempt authority lives and dies with this object, as it did before there was a journal.
    init(cache: ArtifactCache, admission: AdmissionCoordinator, runner: any UnitRunning, simulator: any OwnedSimulatorStopping,
         capabilities: @escaping @Sendable () -> WorkerCapabilities?, clock: any MonotonicClock, controller: ControllerIdentity,
         localOwner: QualifiedProcessIdentity, roots: ExecutionRoots, policy: AttemptPolicy = AttemptPolicy(),
         supervisor: AuthoritySupervisor? = nil) throws {
        self.cache = cache; self.admission = admission; self.runner = runner; self.simulator = simulator
        self.capabilities = capabilities; self.localOwner = localOwner; self.roots = roots
        self.supervisor = try supervisor ?? AuthoritySupervisor(controller: controller, policy: policy, clock: clock, localOwner: localOwner)
    }

    var status: ExecutionReport { lock.lock(); defer { lock.unlock() }; return current }
    /// Core's own record of every attempt this owner has taken.
    var attempts: AttemptSnapshot { supervisor.snapshot }
    private func publish(_ report: ExecutionReport) { lock.lock(); current = report; lock.unlock() }

    /// The paired controller is still there for this attempt. Without it Core lets the attempt expire.
    @discardableResult func renew(_ attempt: AttemptIdentity) -> AttemptRejection? { supervisor.renew(attempt) }

    /// Before new work, and whenever asked: settles what earlier attempts left unconfirmed. Nothing is run
    /// again. A reservation is given back only for an attempt whose recorded
    /// processes are confirmed gone, and only the lease backend's answer frees the place.
    @discardableResult func reconcile() -> RecoveryReport {
        lock.lock()
        let busy = active != nil
        lock.unlock()
        guard !busy else { return supervisor.report }
        let cache = cache, admission = admission, simulator = simulator, evidence = roots.evidence
        func digest(_ attempt: JournaledAttempt) -> ArtifactDigest? { try? ArtifactDigest(sha256: attempt.manifestDigest) }
        return supervisor.reconcile(.init(
            // Whatever may still be reading the package keeps it out of cleanup.
            reference: { attempt in if let digest = digest(attempt) { _ = cache.pin(digest, owner: attempt.binding.backendAttemptID.uuidString) } },
            release: { attempt in
                guard let udid = UUID(uuidString: attempt.binding.resource.localResourceID) else { return false }
                let directory = evidence.appendingPathComponent(attempt.binding.backendAttemptID.uuidString.lowercased())
                // The stop is logged beside the attempt's evidence and never over an earlier log.
                if let log = ["simulator-shutdown.log", "simulator-shutdown-recovery.log"].map({ directory.appendingPathComponent($0) })
                    .first(where: { !FileManager.default.fileExists(atPath: $0.path) }) { _ = simulator.shutdown(udid, log: log) }
                if admission.finish(attempt.binding) == .released { return true }
                // B-28: a backend that failed mid-attempt was closed for good and can release nothing. A new one
                // may, once it has proved the old one gone, the grant its own and the simulator down.
                guard let grant = attempt.grant, grant.binding == attempt.binding else { return false }
                return admission.recoverAfterFence(grant)
            },
            recover: { admission.reconcile($0) },
            confirmed: { attempt in if let digest = digest(attempt) { cache.unpin(digest, owner: attempt.binding.backendAttemptID.uuidString) } }))
    }

    // MARK: One attempt

    /// Checks the order, runs it through the adapter once and reads the result. Blocks for the whole run.
    func execute(_ order: PartitionOrder) throws -> PartitionResult {
        try run(prepare(order, selection: nil))
    }

    /// Commit the exact reservation and journal before the next control frame,
    /// then leave the stream free to renew or fence during the blocking dialogue.
    func submit(_ order: PartitionOrder, selection: UnitOrderSelection) throws -> Task<PartitionResult, Error> {
        let started = try prepare(order, selection: selection)
        return Task {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global().async { continuation.resume(with: Result { try self.run(started) }) }
            }
        }
    }

    private func prepare(_ order: PartitionOrder, selection: UnitOrderSelection?) throws -> Active {
        var report = ExecutionReport(stage: .checking, attempt: order.attempt, manifestDigest: order.offer.manifestDigest.sha256,
                                     candidateTree: order.offer.candidateTree, plan: order.offer.plan, configuration: order.offer.configuration)
        let started: Active
        do { started = try begin(order, selection: selection) }
        catch {
            let refusal = error as? ExecutionRefusal ?? .adapter
            // A second order never overwrites what is shown for the attempt that is running.
            if refusal != .busy {
                report.stage = .refused; report.refusal = refusal.code; report.refusalLabel = refusal.label
                publish(report)
            }
            throw refusal
        }
        report.stage = .running
        publish(report)
        return started
    }

    private func run(_ started: Active) throws -> PartitionResult {
        var report = status
        let order = started.order
        let identity = order.attempt, digest = order.offer.manifestDigest
        let returned: UnitRunRecord?
        var unavailable = false
        var refusedBy: UnitAdapterRefusal?
        do { returned = try runner.run(started.binding, owner: self, localOwner: localOwner, roots: roots) } catch {
            returned = nil
            if case UnitAdapterFailure.unavailable = error { unavailable = true }
            if case UnitAdapterFailure.refused(let refusal) = error { refusedBy = refusal }
        }
        lock.lock()
        let finished = active?.finished ?? false
        // The runner says there was no adapter, and this owner's own record agrees that nothing was asked.
        // Only then is it the host's state and not the failure of a run: nothing started, nothing to clean.
        let absent = unavailable && active?.asked == false
        // The adapter's own refusal, given before it asked to record or finish a test process, started no test (B-24).
        let beforeAnyTest = absent || (refusedBy != nil && active?.launched == false)
        lock.unlock()
        var doubts: [ExecutionDoubt] = []
        var verdict = ExecutionVerdict.unableToVerify
        var raw: URL?
        if let record = returned {
            let read = doubt(record, started)
            doubts = read.0; raw = read.1
            if !(record.cleanupConfirmed && finished) { doubts.append(.cleanup) }
            let code = [0, 1, 2].contains(record.exitCode) ? record.exitCode : 2
            if code != record.exitCode { doubts.append(.exitCode) }
            // The verifier's three outcomes, never improved on: a failure stays a failure beside missing
            // collection or cleanup, and a pass needs every check; a result that is not this attempt's is neither.
            verdict = doubts.contains(where: \.foreign) ? .unableToVerify : code == 1 ? .testsFailed
                : code == 0 && doubts.isEmpty ? .testsPassed : .unableToVerify
        }
        let outcome: AttemptOutcome = verdict == .testsPassed ? .succeeded : verdict == .testsFailed ? .testFailed : .infrastructureInconclusive
        if supervisor.complete(identity, outcome) != nil, returned != nil {
            // Core no longer held this attempt as current when it finished, so it cannot pass.
            doubts.append(.authority)
            if verdict == .testsPassed { verdict = .unableToVerify }
        }
        // Nothing ran, so this owner gives the reservation back itself, the way the adapter's finish would, and the
        // controller is told so instead of renewing an attempt that will never send evidence (B-24).
        let givenBack = returned == nil && beforeAnyTest && giveBack(started.binding)
        var cleaned = givenBack || (returned?.cleanupConfirmed == true && finished)
        supervisor.cleanup(identity, confirmed: cleaned || absent, released: finished || givenBack)
        report.fence = supervisor.fence(of: identity)
        lock.lock()
        active = nil
        lock.unlock()
        // B-28: an attempt whose release could not be asked because the admission backend failed and was closed is
        // settled now, in this service life, the way a restart settles it: the recorded processes must be gone (or
        // still the recorded ones, and stopped), the simulator is stopped and only a backend's own answer frees the
        // place. Before, nothing asked again until the service was restarted, so the claim and the place stayed held
        // while the controller renewed an attempt that had already ended. Any other unconfirmed cleanup (a process
        // that will not leave, a simulator not confirmed down) is left for reconciliation exactly as before.
        if !(cleaned || absent), !admission.snapshot().current {
            reconcile()
            cleaned = supervisor.journaled.last(where: { $0.identity == identity })?.cleanup == .confirmed
        }
        // A run that may still be alive may still be reading the package, so its reference stays with it.
        if absent && !givenBack { admission.returnToController(started.binding) }
        if cleaned || absent { cache.unpin(digest, owner: started.binding.backendAttemptID.uuidString) }
        guard let record = returned, let raw else {
            let refusal = absent ? ExecutionRefusal.adapterUnavailable : .adapter
            report.stage = .refused; report.refusal = refusal.code; report.refusalLabel = refusal.label
            report.adapterRefusal = refusedBy?.reason.rawValue; report.adapterDetail = refusedBy?.detail
            report.cleanupConfirmed = cleaned ? true : absent ? nil : false
            report.beforeAnyTest = beforeAnyTest
            publish(report)
            throw refusal
        }
        let name = started.binding.backendAttemptID.uuidString.lowercased()
        report.stage = .finished; report.verdict = verdict; report.exitCode = record.exitCode
        report.parseState = record.receipt.parseState; report.bundlePaths = record.receipt.bundlePaths; report.tests = record.receipt.tests
        report.rawResult = name + "/test.xcresult"; report.log = name + "/test.log"
        report.cleanupConfirmed = cleaned; report.doubts = doubts
        publish(report)
        return PartitionResult(receipt: record.receipt, directory: record.resultDirectory, rawResult: raw, report: report)
    }

    /// The pinned remote contract accepts a target and class, never a test
    /// method, wildcard, argument or path. Bound both ASCII components.
    static func validSuite(_ suite: String) -> Bool {
        let parts = suite.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ (1...256).contains($0.utf8.count) }) else { return false }
        func word(_ value: Character) -> Bool {
            value.isASCII && (value.isLetter || value.isNumber || value == "_")
        }
        return word(parts[0].first!) && parts[0].allSatisfy { word($0) || $0 == "." || $0 == "-" }
            && parts[1].first?.isNumber == false && parts[1].allSatisfy(word)
    }

    /// Every check that can refuse, then the three things that mark an attempt as begun: the cache
    /// reference, Core's assignment and start, and the one active slot.
    private func begin(_ order: PartitionOrder, selection: UnitOrderSelection?) throws -> Active {
        let identity = order.attempt, digest = order.offer.manifestDigest
        guard order.command.artifactID == digest.sha256, let object = cache.lookup(digest) else { throw ExecutionRefusal.artifactNotAdmitted }
        guard let bytes = try? ArtifactTree.bytes(object.package.path + "/manifest.json", limit: ArtifactLimits().maximumMetadataBytes),
              let manifest = try? JSONDecoder().decode(ArtifactManifest.self, from: bytes), (try? manifest.digest()) == digest
        else { throw ExecutionRefusal.artifactChanged }
        switch manifest.partition.kind {
        case .simulatorUnit: break
        case .simulatorUI: throw ExecutionRefusal.simulatorUI
        case .localPointerUI: throw ExecutionRefusal.pointerUI
        case .attachedPhysicalDevice: throw ExecutionRefusal.physicalDevice
        }
        let partition = manifest.partition
        guard partition.excludedTestIdentifiers.isEmpty else { throw ExecutionRefusal.selectionUnsupported }
        if let selection {
            let suites = partition.testIdentifiers
            guard !selection.isReplay, selection.order.partition == partition,
                  selection.order.acknowledgement.manifestDigest == digest,
                  !partition.isResidual, !suites.isEmpty, suites.count <= 128,
                  Set(suites).count == suites.count, suites.reduce(0, { $0 + $1.utf8.count }) <= 8192,
                  suites.allSatisfy(Self.validSuite)
            else { throw ExecutionRefusal.selectionUnsupported }
        } else {
            guard partition.isResidual, partition.testIdentifiers.isEmpty else { throw ExecutionRefusal.selectionUnsupported }
        }
        let offer = order.offer, record = object.record, envelope = order.envelope
        guard record.provenanceDigest == offer.provenanceDigest, offer.candidateTree == manifest.candidateTree, offer.plan == manifest.plan,
              offer.configuration == manifest.configuration, offer.partition == manifest.partition, offer.environment == manifest.environment,
              manifest.partition.identifier == identity.partitionID, envelope.version == 1, envelope.identity == identity.run,
              envelope.partitionID == identity.partitionID, envelope.attemptGeneration == identity.generation,
              envelope.candidateTree == manifest.candidateTree, envelope.plan == manifest.plan,
              envelope.configuration == manifest.configuration else { throw ExecutionRefusal.workMismatch }
        guard let observed = capabilities() else { throw ExecutionRefusal.capabilitiesUnknown }
        // The toolchain can have changed since admission, so Core judges it again, always as a remote location.
        guard let eligibility = try? ArtifactEligibilityPolicy.evaluate(manifest: manifest, inventory: manifest.entries,
                                                                        request: offer.request, capabilities: observed)
        else { throw ExecutionRefusal.eligibility(.invalidManifest) }
        guard eligibility.eligible else { throw ExecutionRefusal.eligibility(eligibility.rejection ?? .invalidManifest) }
        guard let reserved = admission.snapshot().records.first(where: { $0.binding.attempt == identity && $0.state == .admitted }),
              reserved.binding.resource.machine == localOwner.machine,
              selection == nil || selection?.order.binding == reserved.binding else { throw ExecutionRefusal.notReserved }
        for root in [roots.arena.path, roots.evidence.path] {
            guard ArtifactTree.canonical(root) == root, ArtifactTree.isOwnedDirectory(root) else { throw ExecutionRefusal.storage }
        }
        lock.lock(); defer { lock.unlock() }
        guard active == nil else { throw ExecutionRefusal.busy }
        let reference = reserved.binding.backendAttemptID.uuidString
        guard cache.pin(digest, owner: reference) else { throw ExecutionRefusal.artifactNotAdmitted }
        guard let grant = admission.priorGrant(for: reserved.binding, taking: selection != nil) else {
            cache.unpin(digest, owner: reference)
            throw ExecutionRefusal.notReserved
        }
        // This Worker is here now; Core then decides whether the attempt is new, current and allowed, and
        // the journal has the attempt before it counts as begun.
        if let refusal = supervisor.begin(identity, binding: reserved.binding, manifestDigest: digest.sha256, grant: grant,
                                            orderID: selection?.requestID) {
            admission.returnToController(reserved.binding)
            cache.unpin(digest, owner: reference)
            switch refusal {
            case .core(let rejection): throw ExecutionRefusal.authority(rejection)
            case .journal: throw ExecutionRefusal.journal
            }
        }
        let begun = Active(order: order, binding: reserved.binding, object: object, manifest: manifest)
        active = begun
        return begun
    }

    /// Reads a returned result against what was admitted. Nothing here trusts a count or a pass flag.
    private func doubt(_ record: UnitRunRecord, _ active: Active) -> ([ExecutionDoubt], URL) {
        var doubts: [ExecutionDoubt] = []
        let manifest = active.manifest, receipt = record.receipt, offer = active.order.offer
        let name = active.binding.backendAttemptID.uuidString.lowercased()
        let directory = roots.evidence.appendingPathComponent(name), raw = directory.appendingPathComponent("test.xcresult")
        if receipt.attempt != active.order.attempt { doubts.append(.attempt) }
        if receipt.owner != localOwner { doubts.append(.owner) }
        if receipt.manifestDigest != offer.manifestDigest || record.manifestDigest != offer.manifestDigest
            || record.provenanceDigest != offer.provenanceDigest { doubts.append(.manifest) }
        if receipt.candidateTree != manifest.candidateTree || receipt.plan != manifest.plan
            || receipt.configuration != manifest.configuration || receipt.environment != manifest.environment { doubts.append(.work) }
        let expected = Set(manifest.partition.bundlePaths)
        if Set(record.isolation) != expected || record.isolation.count != expected.count { doubts.append(.selection) }
        if record.resultDirectory.path != directory.path || !ArtifactTree.isOwnedDirectory(directory.path) { doubts.append(.location) }
        if !invocationIsClosed(directory, raw, active) { doubts.append(.invocation) }
        let identities = receipt.tests.map(\.identity)
        if receipt.parseState != .parsed || Set(identities).count != identities.count { doubts.append(.collection) }
        if receipt.tests.isEmpty { doubts.append(.noTests) }
        let observed = Set(receipt.bundlePaths)
        if observed != expected || !Set(identities.map(\.bundlePath)).isSubset(of: observed) { doubts.append(.bundles) }
        if observed.contains(where: { bundle in
            let outcomes = receipt.tests.filter { $0.identity.bundlePath == bundle }.map(\.outcome)
            return !outcomes.isEmpty && outcomes.allSatisfy { $0 == .skipped }
        }) { doubts.append(.allSkipped) }
        if record.exitCode == 0, receipt.tests.contains(where: { $0.outcome == .failed }) { doubts.append(.contradiction) }
        if !ArtifactTree.isOwnedDirectory(raw.path) { doubts.append(.rawResult) }
        if (try? ArtifactTree.bytes(directory.appendingPathComponent("test.log").path, limit: 16 * 1024 * 1024)) == nil { doubts.append(.log) }
        return (doubts, raw)
    }

    /// Derive every expected field from the admitted work and local roots, never the returned record.
    private func invocationIsClosed(_ directory: URL, _ raw: URL, _ active: Active) -> Bool {
        guard let bytes = try? ArtifactTree.bytes(directory.appendingPathComponent("invocation.json").path, limit: 65_536)
        else { return false }
        let arena = roots.arena.appendingPathComponent(active.binding.backendAttemptID.uuidString.lowercased())
        return Self.matchesInvocation(bytes, arena: arena, result: raw, simulator: active.binding.resource.localResourceID,
                                      configuration: active.manifest.configuration, planPath: active.manifest.xctestrunPath,
                                      suites: active.manifest.partition.testIdentifiers)
    }

    static func matchesInvocation(_ bytes: Data, arena: URL, result: URL, simulator: String,
                                  configuration: String, planPath: String, suites: [String]) -> Bool {
        guard var fields = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let selected = fields.removeValue(forKey: "suites") as? [String], selected == suites else { return false }
        // claude-config B-121: the adapter records the one rewrite it may make to the installed configuration, the
        // inserted main thread checker moved from the producer's runtime mount to this Mac's. Only that shape passes.
        if let rewrite = fields.removeValue(forKey: "runtimeRewrite"), !isRuntimeRewrite(rewrite) { return false }
        guard let strings = fields as? [String: String] else { return false }
        return strings == ["xctestrun": arena.appendingPathComponent("Install/" + planPath).path,
                           "simulator": simulator, "arena": arena.path, "result": result.path,
                           "configuration": configuration]
    }

    static func isRuntimeRewrite(_ value: Any) -> Bool {
        guard let record = value as? [String: Any], Set(record.keys) == ["from", "to", "entries"],
              let from = record["from"] as? String, let to = record["to"] as? String, from != to,
              let count = record["entries"] as? NSNumber, CFGetTypeID(count) != CFBooleanGetTypeID(),
              count.doubleValue == Double(count.intValue), (1...64).contains(count.intValue) else { return false }
        let mount = "/private/var/run/com.apple.security.cryptexd/mnt/"
        let checker = ".simruntime/Contents/Resources/RuntimeRoot/usr/lib/libMainThreadChecker.dylib"
        return [from, to].allSatisfy { $0.hasPrefix(mount) && $0.hasSuffix(checker) && $0.count <= 1024 && !$0.contains("/../") && !$0.contains("//") }
    }

    /// The adapter's own finish for an attempt that started no test: stop the one simulator it reserved, then ask
    /// the lease backend to take the reservation back. True only on the backend's own `released`.
    private func giveBack(_ binding: AdmissionBinding) -> Bool {
        guard let udid = UUID(uuidString: binding.resource.localResourceID) else { return false }
        let directory = roots.evidence.appendingPathComponent(binding.backendAttemptID.uuidString.lowercased())
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        _ = simulator.shutdown(udid, log: directory.appendingPathComponent("simulator-shutdown.log"))
        return admission.finish(binding) == .released
    }

    // MARK: The adapter's owner questions

    /// The attempt a question is about. Called with the lock held; a question for it marks it as asked.
    private func running(_ binding: AdmissionBinding) throws -> Active {
        guard let asked = active, asked.binding == binding else { throw ExecutionRefusal.notReserved }
        active?.asked = true
        return asked
    }

    func currentExecution(for binding: AdmissionBinding) throws -> UnitRunAuthorization {
        lock.lock(); defer { lock.unlock() }
        let active = try running(binding), identity = active.order.attempt
        // Core expires an attempt nobody renewed; an expired one is never current again.
        let authority = supervisor.current()
        guard let record = authority.snapshot.attempts.first(where: { $0.assignment.identity == identity }), record.isActive,
              record.phase == .running, record.assignment.owner == localOwner else {
            noteRefusal(binding, "execution", ExecutionRefusal.authority(.notActive).code)
            throw ExecutionRefusal.authority(.notActive)
        }
        guard let observed = capabilities() else {
            noteRefusal(binding, "execution", ExecutionRefusal.capabilitiesUnknown.code)
            throw ExecutionRefusal.capabilitiesUnknown
        }
        guard cache.lookup(active.order.offer.manifestDigest) == active.object else {
            noteRefusal(binding, "execution", ExecutionRefusal.artifactChanged.code)
            throw ExecutionRefusal.artifactChanged
        }
        return UnitRunAuthorization(authority: authority, envelope: active.order.envelope, manifestDigest: active.order.offer.manifestDigest,
                                    provenanceDigest: active.order.offer.provenanceDigest, manifest: active.manifest,
                                    package: active.object.package, location: .remote, remoteEvidence: active.order.offer.remoteEvidence,
                                    capabilities: observed)
    }

    func currentAdmission(for binding: AdmissionBinding) throws -> Data {
        lock.lock()
        let known = try? running(binding)
        lock.unlock()
        guard known != nil else { throw ExecutionRefusal.notReserved }
        do { return try admission.claim(for: binding) } catch {
            // The backend's own word, or how the exchange failed, is what ends the run: keep it beside the attempt.
            let record = admission.snapshot().records.last { $0.binding == binding }
            noteRefusal(binding, "admission", ([ExecutionRefusal.notReserved.code, "\(error)"] + (record?.diagnostics ?? [])).joined(separator: "; "))
            throw ExecutionRefusal.notReserved
        }
    }

    /// B-28: the adapter stops a running test the moment an owner question is refused, and keeps no reason. The
    /// owner says which answer stopped it in the unified log (subsystem `com.signalbox.worker`, category `owner`),
    /// never in the attempt's evidence, which stays exactly as the run left it. Changes no answer.
    private func noteRefusal(_ binding: AdmissionBinding, _ question: String, _ reason: String) {
        let attempt = binding.backendAttemptID.uuidString.lowercased()
        Self.ownerLog.notice("attempt \(attempt, privacy: .public) \(question, privacy: .public) refused: \(reason, privacy: .public)")
    }
    private static let ownerLog = Logger(subsystem: "com.signalbox.worker", category: "owner")

    func recordProcess(_ process: OwnedProcessRecord, for binding: AdmissionBinding) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if active?.binding == binding { active?.launched = true }
        guard let known = try? running(binding), !known.finished, supervisor.localOwner == localOwner else { return false }
        return supervisor.note(process, for: binding)
    }

    func finishExecution(for binding: AdmissionBinding, processExited: Bool) throws -> Bool {
        lock.lock()
        if active?.binding == binding { active?.launched = true }
        let known = try? running(binding)
        lock.unlock()
        guard known != nil, let udid = UUID(uuidString: binding.resource.localResourceID) else { throw ExecutionRefusal.notReserved }
        // A test process that may still be alive may still be using the simulator: stop nothing, release nothing.
        guard processExited else { return false }
        let log = roots.evidence.appendingPathComponent(binding.backendAttemptID.uuidString.lowercased() + "/simulator-shutdown.log")
        // Only the simulator this attempt reserved. The backend, not the command's exit, confirms it is down.
        _ = simulator.shutdown(udid, log: log)
        let released = admission.finish(binding) == .released
        lock.lock()
        if active?.binding == binding { active?.finished = released }
        lock.unlock()
        return released
    }
}
