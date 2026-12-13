import Foundation
import SignalboxCore

// What someone at this Mac may ask of the Worker's own work, and what each request does.
//
// Three separate requests, none of which implies another. Pause new work: nothing new begins, and what is
// running finishes, is renewed, is collected and is reported as if nothing had been asked. Stop the service
// after current work: the same, and then the service stops itself, once nothing of its own is left running,
// reserved, waiting or uncollected. Stop current work: the running attempt loses its authority now, so the
// execution adapter stops its own tests; the attempt is inconclusive and everything it left is kept.
//
// Core already has the rule. Its attempt authority refuses to assign anything while admission is paused or
// draining, and goes on renewing and completing what it had. This file is the owner around that rule, as
// `AuthoritySupervisor` is the owner around expiry: it asks the supervisor to set Core's admission, which
// writes it to the recovery journal, so a pause or a stop outlives the service that was asked for it. It adds
// the facts Core cannot know: what the lease backend still holds in this service's name, whether an
// attempt's evidence has been collected, and whether the service really stopped.
//
// Why a stopping service gives things back. The pinned lease backend refuses every later request on this Mac
// while a ticket or a reservation made by a service that has gone is still on record, and nothing can clear
// it (docs/RECOVERY.md, Limits). So a draining service withdraws the tickets it is still waiting on and
// releases a reservation no attempt began, each only on the backend's own answer, and does not stop while
// anything is left. Pausing gives nothing back: a waiting ticket keeps its place for when work resumes.
//
// These controls reach this Worker's own admissions and nothing else. They cancel nothing in the Studio's
// queue, touch no other session on this Mac, and stop no process themselves.
//
// The signed local client offers all four requests. See docs/DRAIN.md.

/// The requests the menu offers. Each is one explicit action; none is implied by another.
enum WorkerControl: String, Codable, Sendable, CaseIterable {
    case pause, resume, stopAfterCurrentWork, stopCurrentWork
    // Bind an immediate stop to the attempt the operator saw. A session may
    // run many attempts between a menu refresh and the delivery of a click.
    func request(for attempt: AttemptIdentity?) -> String? {
        guard self == .stopCurrentWork else { return rawValue }
        guard let attempt, let data = try? JSONEncoder().encode(attempt) else { return nil }
        return rawValue + ":" + data.base64EncodedString()
    }

    static func stopTarget(_ request: String) -> AttemptIdentity? {
        let prefix = stopCurrentWork.rawValue + ":"
        guard request.hasPrefix(prefix),
              let data = Data(base64Encoded: String(request.dropFirst(prefix.count))) else { return nil }
        return try? JSONDecoder().decode(AttemptIdentity.self, from: data)
    }

    var label: String {
        switch self {
        case .pause: "Pause new work"
        case .resume: "Resume"
        case .stopAfterCurrentWork: "Stop service after current work"
        case .stopCurrentWork: "Stop current work"
        }
    }
    /// What it does, in a sentence, for the control's help and its accessibility hint.
    var hint: String {
        switch self {
        case .pause: "Takes no new work. Work already running finishes."
        case .resume: "Takes new work again when this Mac is ready."
        case .stopAfterCurrentWork: "Takes no new work, then stops the service once current work and its evidence are finished."
        case .stopCurrentWork: "Stops the running tests now. The attempt is inconclusive and its evidence is kept."
        }
    }
}

enum DrainPhase: String, Codable, Sendable, CaseIterable {
    case accepting, paused, draining
    /// The service was told to stop itself and agreed. Nothing else changes in this service lifetime.
    case stopped
    var label: String {
        switch self {
        case .accepting: "Taking new work"
        case .paused: "New work paused"
        case .draining: "Stopping after current work"
        case .stopped: "Service stopped from this Mac"
        }
    }
}

/// Why a service asked to stop after its current work has not stopped yet. Each is something still there.
enum DrainHold: String, Codable, Sendable, CaseIterable {
    /// Core still holds an attempt as current.
    case attemptRunning
    /// An attempt of this service lifetime ended and its owner has not said its evidence is dealt with.
    case evidencePending
    /// An upload is under way.
    case receiptSending
    /// A reservation the lease backend has not confirmed given back.
    case placeHeld
    /// A waiting ticket the lease backend has not confirmed withdrawn.
    case requestWaiting
    /// What the lease backend holds is not known, so nothing is assumed free.
    case admissionUnknown
    /// The service's own stop refused: it still counts something as work.
    case serviceBusy
    var label: String {
        switch self {
        case .attemptRunning: "Tests still running"
        case .evidencePending: "Evidence not yet collected"
        case .receiptSending: "Receipt still being sent"
        case .placeHeld: "Simulator place not yet released"
        case .requestWaiting: "Waiting request not yet withdrawn"
        case .admissionUnknown: "Simulator admission unknown"
        case .serviceBusy: "Service still holds work"
        }
    }
}

/// One thing that was asked or done, in order. A record for a person and for an export, never a command.
struct DrainEvent: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        case paused, resumed, drainRequested, currentWorkStopped, requestWithdrawn, reservationReleased, serviceStopped
        /// Asked to take work again, and not done because the recovery journal could not record it.
        case resumeRefused
        var label: String {
            switch self {
            case .paused: "Paused from this Mac"
            case .resumed: "Resumed from this Mac"
            case .drainRequested: "Stop after current work requested"
            case .currentWorkStopped: "Current work stopped from this Mac"
            case .requestWithdrawn: "Waiting request withdrawn"
            case .reservationReleased: "Unused reservation released"
            case .serviceStopped: "Service told to stop"
            case .resumeRefused: "Resume refused — it could not be recorded"
            }
        }
    }
    let sequence: UInt64
    let kind: Kind
    /// The attempt it concerns, when it concerns one.
    var attempt: AttemptIdentity?
}

/// Pause and drain as a person may read them. Identities are verbatim; nothing here is a path or a token.
struct DrainStatus: Codable, Equatable, Sendable {
    /// Core's own word for what new work is taken.
    var admission = AttemptAdmission.accepting
    var phase = DrainPhase.accepting
    var journal = JournalState.none
    /// True when the recovery journal says what is in force, so a restart comes back the same.
    var recorded = false
    /// The attempt Core holds as current, if any. It is never ended by a pause or a drain.
    var activeAttempt: AttemptIdentity?
    /// Why a draining service has not stopped. Empty unless it is draining.
    var holds: [DrainHold] = []
    /// The latest requests and what was done for them, oldest first.
    var events: [DrainEvent] = []

    /// Whether a control can do anything now. A control that cannot is not offered.
    func offers(_ control: WorkerControl) -> Bool {
        switch control {
        case .pause: phase == .accepting
        case .resume: phase == .paused || phase == .draining
        case .stopAfterCurrentWork: phase == .accepting || phase == .paused
        case .stopCurrentWork: activeAttempt != nil
        }
    }
}

/// One owner of pause, drain and stop for this machine and user.
///
/// `settle` talks to the lease backend, which blocks, so it runs where the admission owner's other work runs.
/// `stopCurrentWork` touches only the supervisor and may be called while an attempt is running elsewhere.
final class DrainController: @unchecked Sendable {
    static let eventLimit = 64
    private let supervisor: AuthoritySupervisor
    private let admission: AdmissionCoordinator
    private let stopService: @Sendable () -> Bool
    private let lock = NSLock()
    // The signed client can resume while the serial outbox is settling its
    // last upload. Order the admission change and the final stop as a unit.
    private let transition = NSLock()
    private var replaying = 0

    func beginReplay() -> Bool {
        transition.lock(); defer { transition.unlock() }
        guard !isStopped else { return false }
        lock.lock(); replaying += 1; lock.unlock()
        return true
    }

    func endReplay() {
        lock.lock(); replaying -= 1; lock.unlock()
        settle()
    }

    private var settled: Set<AttemptIdentity> = []
    // An upload is pending from the instant collection ends, even before
    // the uploader can journal .sending. A drain must never stop in that gap.
    private var pending = Set<AttemptIdentity>()
    private var collections = 0
    private var uploads = 0
    var settlementCounts: (collections: Int, uploads: Int) {
        lock.lock(); defer { lock.unlock() }
        return (collections, uploads)
    }

    func collectionSettled(for attempt: AttemptIdentity, uploading: Bool) {
        evidenceSettled(for: attempt, uploading: uploading)
        settle()
    }

    func uploadSettled(_ report: UploadReport) {
        lock.lock()
        uploads += 1
        if let attempt = report.attempt { pending.remove(attempt) }
        lock.unlock()
        settle()
    }

    private var stopped = false
    private var refusedStop = false
    private var log: [DrainEvent] = []
    private var sequence: UInt64 = 0

    /// `stopService` is the service's own atomic stop (`ServiceSupervisor.stopDrained`): true only when it
    /// held no work and agreed to stop. It is asked at most once more after each refusal, and never forced.
    init(supervisor: AuthoritySupervisor, admission: AdmissionCoordinator, stopService: @escaping @Sendable () -> Bool) {
        self.supervisor = supervisor; self.admission = admission; self.stopService = stopService
    }

    private func note(_ kind: DrainEvent.Kind, _ attempt: AttemptIdentity? = nil) {
        lock.lock(); defer { lock.unlock() }
        sequence += 1
        log.append(.init(sequence: sequence, kind: kind, attempt: attempt))
        if log.count > Self.eventLimit { log.removeFirst(log.count - Self.eventLimit) }
    }
    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    // MARK: What someone at this Mac asks

    /// Nothing new begins. From a service that was stopping after its current work this also calls the stop
    /// off, which takes more than it gives up, so like a resume it is made only once it is written down.
    @discardableResult func pause() -> Bool {
        transition.lock(); defer { transition.unlock() }
        guard !isStopped else { return false }
        guard supervisor.snapshot.admission != .paused else { return true }
        guard supervisor.setAdmission(.paused) != .refused else { return false }
        note(.paused)
        return true
    }

    /// Work is taken again, subject to everything else that decides it: readiness still blocks, the one
    /// simulator place still queues, and a ticket that was waiting is served before a newer one. Refused
    /// when the recovery journal cannot record it, and after the service was told to stop.
    @discardableResult func resume() -> Bool {
        transition.lock(); defer { transition.unlock() }
        guard !isStopped else { return false }
        guard supervisor.snapshot.admission != .accepting else { return true }
        guard supervisor.setAdmission(.accepting) != .refused else { note(.resumeRefused); return false }
        note(.resumed)
        return true
    }

    /// Nothing new begins, and the service stops itself once nothing of its own is left. Asking again only
    /// looks again. Always in force once asked; `status.recorded` says whether a restart would remember it.
    @discardableResult func stopAfterCurrentWork() -> Bool {
        transition.lock(); defer { transition.unlock() }
        guard !isStopped else { return false }
        if supervisor.snapshot.admission != .draining {
            _ = supervisor.setAdmission(.draining)
            note(.drainRequested)
        }
        _ = settleLocked()
        return true
    }

    /// Ends the running attempt's authority now. The adapter then stops the test process group it started,
    /// and only that; the owner stops the one simulator the attempt reserved and gives the place back once
    /// the lease backend confirms. Core records the attempt as inconclusive, its evidence stays where it is
    /// and its receipt is withheld. It pauses nothing: what is taken next is a separate request.
    @discardableResult func stopCurrentWork(expected: AttemptIdentity? = nil) -> AttemptIdentity? {
        let owner = supervisor.localOwner
        guard let running = supervisor.snapshot.attempts.last(where: { $0.isActive && $0.assignment.owner == owner }) else { return nil }
        let identity = running.assignment.identity
        guard expected == nil || expected == identity else { return nil }
        guard supervisor.invalidate(identity, reason: .operatorStopped) == nil else { return nil }
        note(.currentWorkStopped, identity)
        return identity
    }

    /// One control by name, for a caller that carries the menu's choice. False when it changed nothing.
    @discardableResult func perform(_ control: WorkerControl) -> Bool {
        switch control {
        case .pause: pause()
        case .resume: resume()
        case .stopAfterCurrentWork: stopAfterCurrentWork()
        case .stopCurrentWork: stopCurrentWork() != nil
        }
    }

    // MARK: What its neighbours ask

    /// The reason new simulator requests are refused now, in readiness's own words, for the admission owner
    /// to add to its other reasons. A reservation already made is never stood in the way of.
    func blockers() -> [String] {
        switch supervisor.snapshot.admission {
        case .accepting: []
        case .paused: [ReadinessBlocker.paused.label]
        case .draining: [ReadinessBlocker.draining.label]
        }
    }

    /// The owner of an attempt says it has dealt with what the attempt left: collected it and handed the
    /// receipt to the uploader, or found there was nothing to collect. A draining service waits for this.
    func evidenceSettled(for attempt: AttemptIdentity, uploading: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        collections += 1
        settled.insert(attempt)
        if uploading { pending.insert(attempt) }
    }

    /// For a service that is stopping after its current work: gives back what no attempt began, looks at
    /// what is left, and tells the service to stop when nothing is. Does nothing otherwise. Called after
    /// anything that could have been the last thing in the way.
    @discardableResult func settle() -> DrainStatus {
        transition.lock(); defer { transition.unlock() }
        return settleLocked()
    }

    private func settleLocked() -> DrainStatus {
        guard supervisor.snapshot.admission == .draining, !isStopped else { return status }
        // Core assigns nothing while draining, so a reservation no attempt has begun never will be used.
        let begun = Set(supervisor.journaled.filter { $0.owner == supervisor.localOwner }.map(\.binding.backendAttemptID))
        for record in admission.snapshot().records {
            if record.state == .waiting {
                if admission.withdraw(record.binding) == .cancelled { note(.requestWithdrawn, record.binding.attempt) }
            } else if record.holdsCapacity, !begun.contains(record.binding.backendAttemptID) {
                // The backend frees it only if it finds the simulator shut down. This file stops no simulator.
                if admission.finish(record.binding) == .released { note(.reservationReleased, record.binding.attempt) }
            }
        }
        guard holds().isEmpty else { return status }
        let agreed = stopService()
        lock.lock(); stopped = agreed; refusedStop = !agreed; lock.unlock()
        if agreed { note(.serviceStopped) }
        return status
    }

    // Settings may ask for an idle stop after the simulator is released
    // but before collection or the last upload has finished.
    var idle: Bool { holds().isEmpty }

    private func holds() -> [DrainHold] {
        var holds: [DrainHold] = []
        if supervisor.snapshot.attempts.contains(where: \.isActive) { holds.append(.attemptRunning) }
        lock.lock()
        let settled = settled, uploading = !pending.isEmpty || replaying > 0
        lock.unlock()
        // Only what this service lifetime ran can still be collected. An earlier one's evidence is where it was left.
        if supervisor.journaled.contains(where: { $0.owner == supervisor.localOwner && $0.finished && !settled.contains($0.identity) }) {
            holds.append(.evidencePending)
        }
        if uploading || supervisor.keptReceipts.contains(where: { $0.stage == .sending }) { holds.append(.receiptSending) }
        let reservations = admission.snapshot()
        if reservations.records.contains(where: \.holdsCapacity) ||
            supervisor.journaled.contains(where: { $0.finished && $0.cleanup == .unconfirmed }) {
            holds.append(.placeHeld)
        }
        if reservations.records.contains(where: { $0.state == .waiting }) { holds.append(.requestWaiting) }
        if !reservations.current || reservations.records.contains(where: { $0.state == .unknown }) { holds.append(.admissionUnknown) }
        return holds
    }

    var status: DrainStatus {
        let snapshot = supervisor.snapshot
        lock.lock()
        let stopped = stopped, refused = refusedStop, events = log
        lock.unlock()
        var status = DrainStatus(admission: snapshot.admission, journal: supervisor.journalState, recorded: supervisor.admissionRecorded,
                                 activeAttempt: snapshot.attempts.last(where: \.isActive)?.assignment.identity, events: events)
        switch snapshot.admission {
        case .accepting: status.phase = .accepting
        case .paused: status.phase = .paused
        case .draining:
            status.phase = stopped ? .stopped : .draining
            if !stopped {
                status.holds = holds()
                if status.holds.isEmpty, refused { status.holds = [.serviceBusy] }
            }
        }
        return status
    }
}
