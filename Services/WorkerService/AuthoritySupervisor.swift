import Foundation
import Darwin
import SignalboxCore

// Holds this Worker's attempt authority over time, and says when an attempt has lost it.
//
// Core's reducer decides what an attempt may do: it expires one nobody renewed for ninety seconds, refuses a
// result from one the controller replaced, and quarantines a Worker whose cleanup nobody confirmed. This file
// is the owner around that reducer. It feeds it one clock that keeps counting through sleep and never goes
// back, writes every change to the recovery journal before the change takes effect, and names why an attempt
// ended. After a restart it rebuilds the reducer from the journal, with everything that was running ended,
// because the service that held that authority is gone and a restart must not extend it.
//
// It stops nothing itself while an attempt runs: the execution adapter owns its test process group and stops
// it when this owner says the attempt is no longer current. What this file adds is the afterwards. A process
// an earlier run recorded is stopped only while it is provably still that process, a reservation is given back
// only after that, and whatever cannot be confirmed leaves the Worker's one place unavailable.
//
// The service keeps one supervisor across controller connections. See docs/RECOVERY.md.

/// Nanoseconds that keep counting while this Mac sleeps, so a sleep cannot stretch an authorization.
struct SleepCountingClock: MonotonicClock {
    func nowNanoseconds() -> UInt64 { clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) }
}

enum AuthorityRefusal: Error, Equatable {
    /// Core's own reason.
    case core(AttemptRejection)
    /// The recovery journal could not take the change, so the change was not made.
    case journal
}

enum JournalState: String, Codable, Sendable, CaseIterable {
    /// Nothing is kept beyond this process. Fixtures and the suites that predate the journal.
    case none
    case current
    /// What an earlier run left cannot be read back, so nothing about it is assumed.
    case unreadable
    /// A change could not be written. What is on disk is older than what is true.
    case unwritable
    var label: String {
        switch self {
        case .none: "Recovery record not kept"
        case .current: "Recovery record current"
        case .unreadable: "Recovery record unreadable — new work refused"
        case .unwritable: "Recovery record not written — new work refused"
        }
    }
}

/// What became of a change someone at this Mac asked for in what new work is taken.
enum AdmissionChange: Equatable, Sendable {
    /// In force, and the recovery journal has it, or this lifetime keeps no journal at all.
    case recorded
    /// In force for this service lifetime only: the journal could not take it.
    case unrecorded
    /// Not made. A change that lets more work in is made only once it is written down.
    case refused
}

/// Whether a receipt may still be offered to the Studio as its attempt's result.
enum ReceiptStanding: Equatable, Sendable {
    /// The attempt reported its own result while Core still held it as current.
    case completed
    case fenced(FenceReason)
    /// Not an attempt this Worker finished.
    case unknown
}

/// What an uploader needs from the owner of attempt authority, and where its outbox is kept.
protocol ReceiptLedger: AnyObject, Sendable {
    func standing(of attempt: AttemptIdentity) -> ReceiptStanding
    var keptReceipts: [UploadReport] { get }
    /// Records what became of one receipt, with its own bytes when they are to be kept.
    func keep(_ report: UploadReport, header: Data?)
    func keptHeader(_ reference: String) -> Data?
}

/// What reconciling may do for one attempt, each supplied by the owner of the thing it touches.
struct RecoveryEffects {
    /// Keeps the attempt's package out of cache cleanup while its cleanup is unconfirmed.
    var reference: (JournaledAttempt) -> Void = { _ in }
    /// Gives back what the attempt reserved, after its processes are confirmed gone. True only when the
    /// lease backend itself confirmed.
    var release: (JournaledAttempt) -> Bool = { _ in false }
    /// Different lifetime: no release token or authority to stop a simulator.
    var recover: (PriorGrant) -> Bool = { _ in false }
    /// The attempt's cleanup is now confirmed.
    var confirmed: (JournaledAttempt) -> Void = { _ in }
}

/// The state of recovery as a person may read it. Identities are verbatim; nothing here is a path or a token.
struct RecoveryReport: Codable, Equatable, Sendable {
    struct Attempt: Codable, Equatable, Sendable {
        let identity: AttemptIdentity
        let outcome: AttemptOutcome?
        let fence: FenceReason?
        let cleanup: AttemptCleanup
        let claim: ClaimStanding
        /// How many processes its runner recorded, and what the last reconciliation found of each.
        let recordedProcesses: Int
        let processes: [OwnedProcessState]
    }
    var journal = JournalState.none
    /// True while Core refuses this Worker new work.
    var quarantined = false
    /// Every attempt that lost its authority or whose cleanup is not confirmed, oldest first.
    var attempts: [Attempt] = []
    var receiptsKept = 0
    var receiptsWithheld = 0
}

final class AuthoritySupervisor: ReceiptLedger, @unchecked Sendable {
    let localOwner: QualifiedProcessIdentity
    private let clock: any MonotonicClock
    private let journal: RecoveryJournal?
    private let inspector: any OwnedProcessInspecting
    private let lock = NSLock()
    private var authority: AttemptAuthority
    private var receiver: PairedAuthority?
    private var record: RecoveryRecord
    private var state: JournalState
    private var headers: [String: Data] = [:]
    private var findings: [AttemptIdentity: [OwnedProcessState]] = [:]
    private var reasons: [AttemptIdentity: FenceReason] = [:]
    /// What a clock that once went back is behind by, so time goes on from the latest time Core has seen.
    private var behind: UInt64 = 0

    /// `controller` is the pinned paired controller as presented now; `localOwner` is this service process.
    /// With a journal, whatever an earlier run left is restored first, and nothing it left running is current.
    init(controller: ControllerIdentity, policy: AttemptPolicy = AttemptPolicy(), clock: any MonotonicClock, localOwner: QualifiedProcessIdentity,
         journal: RecoveryJournal? = nil, processes: any OwnedProcessInspecting = OwnedProcessInspector()) throws {
        self.clock = clock; self.localOwner = localOwner; self.journal = journal; inspector = processes
        authority = try AttemptAuthority(controller: controller, policy: policy)
        record = RecoveryRecord(controller: controller)
        state = journal == nil ? .none : .current
        guard let journal else { return }
        do {
            guard let loaded = try journal.load() else { try journal.store(record); return }
            let restored = try Self.restore(loaded, presented: controller, policy: policy, at: clock.nowNanoseconds(), machine: localOwner.machine)
            authority = restored.0; record = restored.1
            if record != loaded { try journal.store(record) }
        } catch {
            // Unknown is not free: nothing is assumed about what an earlier run left, and no new work starts.
            state = (error as? JournalFailure) == .unreadable ? .unreadable : .unwritable
        }
    }

    /// Rebuilds Core's reducer from the journal at one instant. Durations are not carried over: every attempt
    /// either ended before the restart, with the outcome journaled, or ends now.
    private static func restore(_ loaded: RecoveryRecord, presented: ControllerIdentity, policy: AttemptPolicy, at now: UInt64,
                                machine: MachineIdentity) throws -> (AttemptAuthority, RecoveryRecord) {
        var restored = loaded
        var authority = try AttemptAuthority(controller: loaded.attempts.first?.identity.run.controller ?? loaded.controller, policy: policy)
        func apply(_ action: AttemptAction) throws {
            // A history Core would not have allowed is not a history this service wrote.
            guard authority.apply(.init(atNanoseconds: now, action: action)).rejection == nil else { throw JournalFailure.unreadable }
        }
        try apply(.heartbeat(machine))
        for index in restored.attempts.indices {
            var attempt = restored.attempts[index]
            let identity = attempt.identity
            guard attempt.owner.machine == machine, attempt.binding.attempt == identity,
                  attempt.binding.resource.machine == machine,
                  attempt.grant == nil || attempt.grant?.binding == attempt.binding else { throw JournalFailure.unreadable }
            if identity.run.controller != authority.controller { try apply(.controllerChanged(identity.run.controller)) }
            try apply(.assign(.init(identity: identity, owner: attempt.owner)))
            if attempt.started { try apply(.start(identity)) }
            if !attempt.finished {
                // The service that owned it is gone, and its authority went with it.
                attempt.finished = true; attempt.outcome = .infrastructureInconclusive; attempt.fence = .serviceRestarted
            }
            if attempt.fence == nil, let outcome = attempt.outcome { try apply(.complete(identity, outcome)) } else { try apply(.invalidate(identity)) }
            if attempt.cleanup == .confirmed {
                try apply(.cleanupConfirmed(identity, attempt.owner))
            } else {
                try apply(.cleanupUnconfirmed(identity))
                // A reservation an earlier run still held is not this run's to give back.
                if attempt.claim == .held { attempt.claim = .stranded }
            }
            restored.attempts[index] = attempt
        }
        if loaded.controller != authority.controller { try apply(.controllerChanged(loaded.controller)) }
        if presented != authority.controller { try apply(.controllerChanged(presented)) }
        restored.controller = presented
        // A pause or a stop someone asked for outlives the service that was asked. Last, because the
        // attempts above were all taken while work was being taken.
        if let mode = loaded.admission, mode != .accepting { try apply(.admission(mode)) } else { restored.admission = nil }
        // An upload that was under way when the service stopped is not known to have arrived.
        for index in restored.receipts.indices where restored.receipts[index].stage == .sending { restored.receipts[index].stage = .interrupted }
        return (authority, restored)
    }

    // MARK: Time

    /// Core's time never goes back, so nothing is stamped earlier than the latest time it has seen.
    private var stamp: UInt64 { max(clock.nowNanoseconds() &+ behind, authority.snapshot.atNanoseconds) }
    private func apply(_ action: AttemptAction) -> AttemptRejection? { authority.apply(.init(atNanoseconds: stamp, action: action)).rejection }

    /// Moves Core to now, so anything that expired is ended before anything else is asked. A clock behind
    /// the latest time Core has seen cannot say how much of an authorization is left, so whatever is running
    /// has none. Time then goes on from where Core was, so one step back does not fence what starts afterwards.
    private func advance() {
        let now = clock.nowNanoseconds() &+ behind, known = authority.snapshot.atNanoseconds
        if now < known {
            for attempt in authority.snapshot.attempts where attempt.isActive {
                let identity = attempt.assignment.identity
                if authority.apply(.init(atNanoseconds: known, action: .invalidate(identity))).rejection == nil { reasons[identity] = .clockUnreliable }
            }
            behind &+= known - now
        } else {
            _ = authority.apply(.init(atNanoseconds: now, action: .tick))
        }
        settle()
    }

    /// Writes down every attempt Core has ended since the last look, and why.
    private func settle() {
        let snapshot = authority.snapshot
        var changed = false
        for index in record.attempts.indices where !record.attempts[index].finished {
            let identity = record.attempts[index].identity
            guard let core = snapshot.attempts.first(where: { $0.assignment.identity == identity }), !core.isActive else { continue }
            record.attempts[index].finished = true
            record.attempts[index].outcome = core.outcome
            switch core.endReason {
            case .reported: break
            case .authorizationExpired: record.attempts[index].fence = .authorizationExpired
            case .controllerChanged: record.attempts[index].fence = .controllerChanged
            case .workerDisconnected: record.attempts[index].fence = .serviceRestarted
            case .invalidated, nil: record.attempts[index].fence = reasons[identity] ?? .superseded
            }
            changed = true
        }
        if changed { persist() }
    }

    private func persist() {
        guard let journal, state == .current else { return }
        do { try journal.store(record) } catch { state = .unwritable }
    }

    // MARK: One attempt

    /// Takes an attempt: this Worker is here now, Core assigns and starts it, and the journal has it before
    /// either counts. Nothing is taken when Core refuses or the journal cannot be written.
    func begin(_ identity: AttemptIdentity, binding: AdmissionBinding, manifestDigest: String, grant: PriorGrant? = nil,
               orderID: UUID? = nil) -> AuthorityRefusal? {
        lock.lock(); defer { lock.unlock() }
        guard state == .none || state == .current else { return .journal }
        if let orderID, record.attempts.contains(where: {
            $0.orderID == orderID && $0.identity.run.controller == identity.run.controller
        }) { return .journal }
        advance()
        let now = stamp
        _ = authority.apply(.init(atNanoseconds: now, action: .heartbeat(localOwner.machine)))
        var trial = authority
        for action in [AttemptAction.assign(.init(identity: identity, owner: localOwner)), .start(identity)] {
            if let rejection = trial.apply(.init(atNanoseconds: now, action: action)).rejection { return .core(rejection) }
        }
        var next = record
        next.attempts.append(.init(identity: identity, owner: localOwner, binding: binding, manifestDigest: manifestDigest, started: true, orderID: orderID, grant: grant))
        if let journal {
            do { try journal.store(next) } catch {
                // A full journal still takes the end of what it holds. Any other failure means it cannot be trusted.
                if (error as? JournalFailure) != .full { state = .unwritable }
                return .journal
            }
        }
        authority = trial; record = next
        return nil
    }

    /// The paired controller is still there for this attempt. Without it Core lets the attempt expire.
    @discardableResult func renew(_ identity: AttemptIdentity) -> AttemptRejection? {
        lock.lock(); defer { lock.unlock() }
        advance()
        return apply(.renew(identity))
    }

    /// The attempt's own result. Core refuses it from an attempt that is no longer current, and from one
    /// that already ended, so a late or repeated success changes nothing.
    func complete(_ identity: AttemptIdentity, _ outcome: AttemptOutcome) -> AttemptRejection? {
        lock.lock(); defer { lock.unlock() }
        advance()
        if let rejection = apply(.complete(identity, outcome)) { return rejection }
        settle()
        return nil
    }

    /// What the owner of the attempt's resources found afterwards. `released` is the lease backend's own word.
    func cleanup(_ identity: AttemptIdentity, confirmed: Bool, released: Bool) {
        lock.lock(); defer { lock.unlock() }
        advance()
        _ = apply(confirmed ? .cleanupConfirmed(identity, localOwner) : .cleanupUnconfirmed(identity))
        guard let index = record.attempts.lastIndex(where: { $0.identity == identity }) else { return }
        record.attempts[index].cleanup = confirmed ? .confirmed : .unconfirmed
        record.attempts[index].claim = released ? .released : .held
        persist()
    }

    /// The adapter cannot receive launch data until the exact assignment and leader are on disk.
    /// A failed write must not leave an in-memory process eligible for recovery.
    func note(_ process: OwnedProcessRecord, for binding: AdmissionBinding) -> Bool {
        lock.lock(); defer { lock.unlock() }
        advance()
        guard let journal, state == .current, process.processID > 1, process.processID != localOwner.processID,
              process.startMicroseconds > 0,
              let index = record.attempts.lastIndex(where: { $0.binding == binding && $0.identity == binding.attempt }),
              record.attempts[index].owner == localOwner, !record.attempts[index].finished,
              record.attempts[index].processes.isEmpty,
              authority.snapshot.attempts.contains(where: {
                  $0.assignment.identity == binding.attempt && $0.assignment.owner == localOwner && $0.isActive && $0.phase == .running
              }) else { return false }
        var next = record
        next.attempts[index].processes.append(process)
        do { try journal.store(next) } catch { state = .unwritable; return false }
        record = next
        return true
    }

    /// A process the attempt's runner started. Recorded so a later run can tell it from a stranger.
    func note(_ process: OwnedProcessRecord, for identity: AttemptIdentity) {
        lock.lock(); defer { lock.unlock() }
        guard let index = record.attempts.lastIndex(where: { $0.identity == identity }), !record.attempts[index].finished,
              !record.attempts[index].processes.contains(process), record.attempts[index].processes.count < 16 else { return }
        record.attempts[index].processes.append(process)
        persist()
    }

    // MARK: Losing authority

    /// Advances Core to now. An attempt nobody renewed inside its window ends here.
    func tick() { lock.lock(); advance(); lock.unlock() }

    /// The controller cancelled this attempt or gave its partition to another, or, with another `reason`,
    /// someone at this Mac stopped it. Either way it is no longer current and the adapter stops its own tests.
    @discardableResult func invalidate(_ identity: AttemptIdentity, reason: FenceReason = .superseded) -> AttemptRejection? {
        lock.lock(); defer { lock.unlock() }
        advance()
        if let rejection = apply(.invalidate(identity)) { return rejection }
        reasons[identity] = reason
        settle()
        return nil
    }

    // MARK: What new work is taken

    private static func strictness(_ mode: AttemptAdmission) -> Int {
        switch mode {
        case .accepting: 0
        case .paused: 1
        case .draining: 2
        }
    }

    /// Core's own pause and drain: nothing new is assigned, and what is assigned carries on, renewals and
    /// results included. A change that takes less work is in force at once, written down or not, because a
    /// journal that cannot be written already refuses new work. A change that takes more is made only after
    /// the journal has it, so a restart can never undo a pause nobody lifted.
    func setAdmission(_ mode: AttemptAdmission) -> AdmissionChange {
        lock.lock(); defer { lock.unlock() }
        advance()
        let loosens = Self.strictness(mode) < Self.strictness(authority.snapshot.admission)
        var next = record
        next.admission = mode == .accepting ? nil : mode
        var written = state == .none
        if let journal, state == .current {
            do { try journal.store(next); written = true } catch { state = .unwritable }
        }
        guard written || !loosens else { return .refused }
        if written { record = next }
        _ = apply(.admission(mode))
        return written ? .recorded : .unrecorded
    }

    /// True when the journal on disk says what is in force now, so a restart would come back the same.
    var admissionRecorded: Bool {
        lock.lock(); defer { lock.unlock() }
        return state == .current && (record.admission ?? .accepting) == authority.snapshot.admission
    }

    /// The controller as it presents itself on a connection. The same one changes nothing; a newer instance
    /// of the same controller ends every attempt the older one authorised; anything else is refused.
    @discardableResult func controllerPresented(_ controller: ControllerIdentity) -> AttemptRejection? {
        lock.lock(); defer { lock.unlock() }
        advance()
        return present(controller)
    }

    private func present(_ controller: ControllerIdentity) -> AttemptRejection? {
        guard controller != authority.controller else { return nil }
        if let rejection = apply(.controllerChanged(controller)) { return rejection }
        record.controller = controller
        settle()
        persist()
        return nil
    }

    /// Preserve Core's per-attempt high-water marks across new presentations of this epoch.
    /// The lane already authenticated both streams. Check its current approval again at use.
    func receive(_ frame: ControlFrame, presentation: PairedAuthority,
                 peer: PresentedController, approval: ControllerApproval) throws {
        lock.lock(); defer { lock.unlock() }
        advance()
        let bytes = try ControlFrameCodec.encode(frame)
        if case .presentController = frame.operation, let error = present(presentation.controller) {
            throw AuthorityRefusal.core(error)
        }
        var session = presentation
        if let receiver, receiver.controller == presentation.controller { session = receiver }
        var trial = authority
        let transition = try session.receive(bytes, approval: approval, peer: peer,
            authority: &trial, clock: FixedMonotonicClock(nanoseconds: authority.snapshot.atNanoseconds))
        if let error = transition.rejection { throw AuthorityRefusal.core(error) }
        if case .renewAttempt(let attempt, let sequence) = frame.operation {
            guard state == .current, let journal,
                  let index = record.attempts.lastIndex(where: { $0.identity == attempt }) else { throw AuthorityRefusal.journal }
            var next = record
            next.attempts[index].renewalSequence = sequence
            do { try journal.store(next) }
            catch { state = .unwritable; throw AuthorityRefusal.journal }
            record = next
        }
        authority = trial
        receiver = session
        settle()
        guard state == .current else { throw AuthorityRefusal.journal }
    }

    // MARK: Reading

    var snapshot: AttemptSnapshot { lock.lock(); defer { lock.unlock() }; return authority.snapshot }
    var journalState: JournalState { lock.lock(); defer { lock.unlock() }; return state }
    /// Core's reducer advanced to now, for the adapter's own check of it.
    func current() -> AttemptAuthority { lock.lock(); defer { lock.unlock() }; advance(); return authority }
    func fence(of identity: AttemptIdentity) -> FenceReason? {
        lock.lock(); defer { lock.unlock() }
        return record.attempts.last(where: { $0.identity == identity })?.fence
    }
    var journaled: [JournaledAttempt] { lock.lock(); defer { lock.unlock() }; return record.attempts }

    var report: RecoveryReport {
        lock.lock(); defer { lock.unlock() }
        let unavailable = state == .unreadable || state == .unwritable
        return RecoveryReport(
            journal: state,
            quarantined: unavailable || authority.snapshot.workers.contains { $0.machine == localOwner.machine && $0.quarantined }
                || record.attempts.contains { $0.finished && $0.cleanup == .unconfirmed },
            attempts: record.attempts.filter { $0.fence != nil || ($0.finished && $0.cleanup == .unconfirmed) }.map {
                .init(identity: $0.identity, outcome: $0.outcome, fence: $0.fence, cleanup: $0.cleanup, claim: $0.claim,
                      recordedProcesses: $0.processes.count, processes: findings[$0.identity] ?? [])
            },
            receiptsKept: record.receipts.filter { $0.stage != .withheld }.count,
            receiptsWithheld: record.receipts.filter { $0.stage == .withheld }.count)
    }

    // MARK: Receipts

    func standing(of attempt: AttemptIdentity) -> ReceiptStanding {
        lock.lock(); defer { lock.unlock() }
        advance()
        guard let known = record.attempts.last(where: { $0.identity == attempt }), known.finished else { return .unknown }
        if let fence = known.fence { return .fenced(fence) }
        return .completed
    }

    var keptReceipts: [UploadReport] { lock.lock(); defer { lock.unlock() }; return record.receipts }

    func keep(_ report: UploadReport, header: Data?) {
        lock.lock(); defer { lock.unlock() }
        guard let reference = report.reference else { return }
        if let header {
            if let journal {
                if state == .current { do { try journal.keep(reference: reference, header: header) } catch { state = .unwritable } }
            } else {
                headers[reference] = header
            }
        }
        if let index = record.receipts.firstIndex(where: { $0.reference == reference }) { record.receipts[index] = report } else { record.receipts.append(report) }
        persist()
    }

    func keptHeader(_ reference: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        if let journal { return journal.header(reference) }
        return headers[reference]
    }

    // MARK: Reconciling

    private func currentOnDisk(_ attempt: JournaledAttempt) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard state == .current, let journal, let stored = try? journal.load(), stored == record else {
            state = .unreadable
            return false
        }
        return stored.attempts.contains(attempt)
    }

    /// The service process an attempt was assigned to is provably not running: never this one, and either
    /// from an earlier boot or its number now names no process or another one. Unknown is not gone.
    private func ownerGone(_ owner: QualifiedProcessIdentity) -> Bool {
        guard owner != localOwner else { return false }
        guard owner.bootGeneration == localOwner.bootGeneration else { return true }
        let state = inspector.state(.init(processID: owner.processID, startMicroseconds: owner.startNanoseconds / 1000))
        return state == .gone || state == .replaced
    }

    /// Decides what became of everything whose cleanup is still unconfirmed, before any new work. A recorded
    /// process is stopped only while it is still the recorded one; a reservation is given back only after
    /// every recorded process is confirmed gone; cleanup is confirmed to Core only after that. Whatever cannot
    /// be confirmed stays as it is, and Core goes on refusing this Worker new work.
    @discardableResult func reconcile(_ effects: RecoveryEffects = RecoveryEffects()) -> RecoveryReport {
        lock.lock()
        let pending = record.attempts.filter { $0.finished && $0.cleanup == .unconfirmed }
        lock.unlock()
        for attempt in pending {
            effects.reference(attempt)
            var states: [OwnedProcessState] = []
            for process in attempt.processes {
                // A process recorded before this Mac last started cannot be running, and its number means nothing now.
                guard attempt.owner.bootGeneration == localOwner.bootGeneration else { states.append(.gone); continue }
                var found = inspector.state(process)
                if found == .running { found = inspector.stopGroup(process) ? .gone : inspector.state(process) }
                if found == .gone, !inspector.groupEmpty(process) { found = .unknown }
                states.append(found)
            }
            // An attempt that started and recorded nothing gives nothing to confirm while its owner may still be
            // running it. Once that owner is gone (an earlier boot, or its recorded process no longer there), the
            // adapter it started went with it: the adapter stops its own test group when its owner leaves, and a
            // test process is never let run before its owner has recorded it. So nothing of it can still run (B-21).
            let dead = !attempt.started || (attempt.processes.isEmpty ? ownerGone(attempt.owner)
                                                                      : states.allSatisfy { $0 == .gone })
            var claim = attempt.claim
            if dead, claim == .held, attempt.owner == localOwner, effects.release(attempt) { claim = .released }
            if dead, claim == .stranded, attempt.started, attempt.owner.bootGeneration == localOwner.bootGeneration,
               let grant = attempt.grant, grant.binding == attempt.binding, currentOnDisk(attempt),
               effects.recover(grant) { claim = .released }
            let confirmed = dead && claim == .released
            lock.lock()
            findings[attempt.identity] = states
            if let index = record.attempts.lastIndex(where: { $0.identity == attempt.identity }) {
                record.attempts[index].claim = claim
                if confirmed, apply(.cleanupConfirmed(attempt.identity, attempt.owner)) == nil { record.attempts[index].cleanup = .confirmed }
                persist()
            }
            lock.unlock()
            if confirmed { effects.confirmed(attempt) }
        }
        return report
    }
}
