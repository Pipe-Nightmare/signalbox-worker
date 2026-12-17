import Foundation
import SignalboxCore

/// Where a request entered. Derived by the authenticated route, never read from a request.
enum AdmissionOrigin: String, Codable, Sendable { case local, controller }

/// Display evidence for one reservation. The backend's private token and owner stay inside
/// the coordinator; `ticket` is this service's own opaque handle.
struct AdmissionRecord: Codable, Equatable, Sendable {
    let binding: AdmissionBinding
    let origin: AdmissionOrigin
    let label: String
    var state: AdmissionState
    var ticket: UUID?
    var order: UInt64?
    var position: UInt64?
    var diagnostics: [String] = []
    var holdsCapacity: Bool { state == .admitted || state == .quarantined }
    /// Anything the backend may still hold, including an outcome nobody could confirm.
    var isLive: Bool { [.waiting, .admitted, .quarantined, .unknown].contains(state) }
}
struct AdmissionSnapshot: Codable, Equatable, Sendable {
    var records: [AdmissionRecord] = []
    /// False once the backend failed mid-exchange: what it still holds is unknown, not free.
    var current = true
    var reserved: Int { records.filter(\.holdsCapacity).count }
    var waiting: Int { records.filter { $0.state == .waiting }.count }
}
extension AdmissionState {
    var label: String {
        switch self {
        case .waiting: "Waiting for the simulator"
        case .admitted: "Simulator reserved"
        case .blocked: "Admission blocked"
        case .refused: "Admission refused"
        case .cancelled: "Reservation cancelled"
        case .released: "Reservation released"
        case .quarantined: "Reservation held — shutdown not confirmed"
        case .unknown: "Admission unknown"
        }
    }
}

/// One serial owner of simulator admission for this machine and user. It journals each
/// exact attempt, keeps the ticket it first handed out, and leaves every capacity decision
/// to the pinned lease backend. It never starts, stops or cleans a simulator.
final class AdmissionCoordinator: @unchecked Sendable {
    static let journalLimit = 64
    private struct Entry {
        var record: AdmissionRecord
        var token: String?
        var lastSequence: UInt64
        var lastRequestID: UUID
        var lastRequest: AdmissionRequest
        var lastResponse: AdmissionResponse?
    }
    private let source: SourceIdentity
    private let generation: UUID
    private let open: @Sendable () throws -> any LeaseBackend
    private let holdService: @Sendable (String?) -> Bool
    private let makeTicket: @Sendable () -> UUID
    private let serial = NSLock()
    private let published = NSLock()
    private var backend: (any LeaseBackend)?
    private var owner: LeaseOwner?
    private var fenced = false
    private var executing: AdmissionBinding?
    private var sequence: UInt64 = 0
    private var entries: [UUID: Entry] = [:]
    private var arrival: [UUID] = []
    private var latest = AdmissionSnapshot()

    /// `holdService` is the supervisor's atomic work seam: it is told the supplied title of
    /// the work that keeps the service alive, or nil, and refuses once the service is stopping.
    init(source: SourceIdentity, generation: UUID = UUID(), open: @escaping @Sendable () throws -> any LeaseBackend,
         holdService: @escaping @Sendable (String?) -> Bool = { _ in true },
         makeTicket: @escaping @Sendable () -> UUID = { UUID() }) {
        self.source = source; self.generation = generation; self.open = open
        self.holdService = holdService; self.makeTicket = makeTicket
    }
    func snapshot() -> AdmissionSnapshot { published.lock(); defer { published.unlock() }; return latest }

    /// One whole exchange: validation, at most one backend call, journal update, reply.
    /// `blockers` are the service's own readiness reasons; they stop new and waiting work
    /// from being admitted but never stand in the way of cancelling or releasing.
    func handle(_ request: AdmissionRequest, requestID: UUID, origin: AdmissionOrigin, blockers: [String] = []) -> AdmissionResponse {
        serial.lock(); defer { serial.unlock() }
        let key = request.binding.backendAttemptID
        if executing?.backendAttemptID == key {
            return reply(request, requestID, .refused, entry: nil, ["Reservation belongs to a running attempt"])
        }
        if let entry = entries[key], entry.lastRequestID == requestID {
            // An identical retry gets the original answer; nothing is asked of the backend twice.
            if entry.lastRequest == request, entry.record.origin == origin, let cached = entry.lastResponse { return cached }
            return reply(request, requestID, .refused, entry: nil, ["Request identity reused with different content"])
        }
        let frame = ControlFrame(version: .init(major: 1, minor: 2), requestID: requestID, operation: .admissionRequest(request))
        guard (try? ControlFrameCodec.encode(frame)) != nil, let udid = UUID(uuidString: request.binding.resource.localResourceID) else {
            return reply(request, requestID, .refused, entry: nil, ["Malformed admission request"])
        }
        guard request.binding.resource.machine == source.machine else {
            return reply(request, requestID, .refused, entry: nil, ["Resource belongs to another machine"])
        }
        let wire: LeaseRequest
        if var entry = entries[key] {
            guard entry.record.binding == request.binding, entry.record.origin == origin else {
                return reply(request, requestID, .refused, entry: nil, ["Reservation identity belongs to another request"])
            }
            guard request.sequence > entry.lastSequence else {
                return reply(request, requestID, .refused, entry: entry, ["Request out of order"])
            }
            guard entry.record.isLive else {
                return reply(request, requestID, .refused, entry: entry, ["Reservation already finished"])
            }
            if let ticket = request.action.ticket, ticket != entry.record.ticket {
                return reply(request, requestID, .refused, entry: nil, ["Ticket does not belong to this reservation"])
            }
            switch request.action {
            case .acquire(let label):
                guard label == entry.record.label else {
                    return reply(request, requestID, .refused, entry: entry, ["Reservation identity belongs to another request"])
                }
                wire = .acquire(attempt: key, udid: udid, client: origin == .local ? .local : .controller, label: label)
            case .poll: wire = .poll(attempt: key)
            case .cancelReservation, .release:
                guard let token = entry.token else {
                    return reply(request, requestID, .refused, entry: entry, ["No reservation to give up"])
                }
                wire = request.action.kind == .release ? .release(attempt: key, token: token) : .cancel(attempt: key, token: token)
            }
            if !blockers.isEmpty, [.acquire, .poll].contains(request.action.kind), !entry.record.holdsCapacity {
                entry.record.diagnostics = Self.diagnostics(blockers)
                return journal(&entry, request, requestID, state: .blocked, keepState: true)
            }
            return journal(&entry, request, requestID, exchange(wire, request, udid, entry))
        }
        guard case .acquire(let label) = request.action else {
            return reply(request, requestID, .refused, entry: nil, ["Unknown reservation"])
        }
        guard !entries.values.contains(where: { $0.record.binding.attempt == request.binding.attempt && $0.record.isLive }) else {
            return reply(request, requestID, .refused, entry: nil, ["Attempt already has a reservation identity"])
        }
        prune()
        guard entries.count < Self.journalLimit else {
            return reply(request, requestID, .refused, entry: nil, ["Admission journal full"])
        }
        guard blockers.isEmpty else { return reply(request, requestID, .blocked, entry: nil, blockers) }
        guard holdService(heldTitle() ?? label) else {
            return reply(request, requestID, .refused, entry: nil, ["Service is stopping"])
        }
        var entry = Entry(record: .init(binding: request.binding, origin: origin, label: label, state: .unknown),
                          token: nil, lastSequence: 0, lastRequestID: requestID, lastRequest: request, lastResponse: nil)
        wire = .acquire(attempt: key, udid: udid, client: origin == .local ? .local : .controller, label: label)
        let outcome = exchange(wire, request, udid, entry)
        if case .answered(let state, _, _, _, let detail) = outcome, [.blocked, .refused].contains(state) {
            // The backend created nothing for a blocked or rejected first request.
            _ = holdService(heldTitle())
            return reply(request, requestID, state, entry: nil, detail)
        }
        if case .unavailable(let detail) = outcome {
            // Nothing was sent for this new request, so it cannot have reserved anything.
            _ = holdService(heldTitle())
            return reply(request, requestID, .unknown, entry: nil, detail)
        }
        arrival.append(key)
        return journal(&entry, request, requestID, outcome)
    }

    /// Once execution takes the claim, only its owner can release it.
    func returnToController(_ binding: AdmissionBinding) {
        serial.lock(); defer { serial.unlock() }
        if executing == binding { executing = nil }
    }

    func priorGrant(for binding: AdmissionBinding, taking: Bool = false) -> PriorGrant? {
        serial.lock(); defer { serial.unlock() }
        guard !fenced, let owner, let entry = entries[binding.backendAttemptID],
              entry.record.binding == binding, entry.record.state == .admitted, let token = entry.token else { return nil }
        if taking {
            guard executing == nil, entry.record.origin == .controller else { return nil }
            executing = binding
        }
        return PriorGrant(binding: binding, owner: owner, token: token)
    }

    /// Only called after the supervisor proves process cleanup. The backend independently
    /// checks its previous owner, the grant, simulator shutdown and neighbouring tickets.
    func reconcile(_ grant: PriorGrant) -> Bool {
        serial.lock(); defer { serial.unlock() }
        guard !fenced, grant.binding.resource.machine == source.machine else { return false }
        do {
            if backend == nil { backend = try open() }
            guard let backend else { return false }
            let answer = try checkedReply(.reconcile(grant), backend)
            if answer.state == .blocked || answer.state == .rejected { return false }
            guard answer.state == .reconciled, answer.udid == grant.binding.resource.localResourceID,
                  let current = answer.owner, current.machine_id == grant.owner.machine_id,
                  current.execution_uid == grant.owner.execution_uid, current.boot_session_id == grant.owner.boot_session_id,
                  current.pid != grant.owner.pid else { throw AdmissionFailure.ownership }
            return true
        } catch {
            fenced = true
            backend?.close()
            return false
        }
    }

    /// B-28: the grant of an attempt that was running when this owner's backend failed mid-exchange. That child was
    /// closed for good, so nothing it held could be released, and only a restart of the whole service settled it. A
    /// new child now does in this service life what the restart did: it is asked to reconcile the grant, and it
    /// answers `reconciled` only after proving on its own that the old child is gone, the grant is the one it gave
    /// and the simulator is shut down. Only for this owner's own grant, from the child that was closed, when no
    /// other reservation was live under it; anything else still waits for a restart. A refusal or a failed
    /// exchange leaves the owner fenced as before.
    func recoverAfterFence(_ grant: PriorGrant) -> Bool {
        serial.lock(); defer { serial.unlock() }
        let key = grant.binding.backendAttemptID
        guard fenced, let held = owner, grant.owner == held, grant.binding.resource.machine == source.machine,
              let entry = entries[key], entry.record.binding == grant.binding, let token = entry.token,
              PriorGrant(binding: grant.binding, owner: held, token: token) == grant,
              !arrival.contains(where: { $0 != key && entries[$0]?.record.isLive == true }) else { return false }
        // The new child proves the old one gone; it can only once the old one has actually left.
        backend?.closeAndWait()
        var fresh: (any LeaseBackend)?
        do {
            let next = try open()
            fresh = next
            // The new child's identity is learned from its own first reply, never carried over.
            owner = nil
            let answer = try checkedReply(.reconcile(grant), next)
            guard answer.state == .reconciled, answer.udid == grant.binding.resource.localResourceID,
                  let current = answer.owner, current.machine_id == held.machine_id, current.execution_uid == held.execution_uid,
                  current.boot_session_id == held.boot_session_id, current.pid != held.pid else { throw AdmissionFailure.ownership }
            backend = next; fenced = false
            if executing == grant.binding { executing = nil }
            entries[key]?.record.state = .released
            entries[key]?.record.diagnostics = ["Released by a new admission backend after the earlier one failed"]
            _ = holdService(heldTitle())
            publish()
            return true
        } catch {
            fresh?.close()
            owner = held
            return false
        }
    }

    private func checkedReply(_ wire: LeaseRequest, _ backend: any LeaseBackend) throws -> LeaseReply {
        let answer = try LeaseReply.decode(try backend.exchange(try wire.line()))
        if let reported = answer.owner {
            if let owner { guard reported == owner else { throw AdmissionFailure.ownership } }
            else {
                let known = backend.identity
                guard reported.machine_id == known.machine_id, reported.execution_uid == known.execution_uid,
                      reported.pid == known.process_id, !reported.boot_session_id.isEmpty,
                      !reported.process_start.isEmpty else { throw AdmissionFailure.ownership }
                owner = reported
            }
        }
        return answer
    }

    private enum Outcome {
        case answered(AdmissionState, token: String?, order: UInt64?, position: UInt64?, [String])
        /// Nothing was sent: no backend could be started, or it is already fenced.
        case unavailable([String])
        /// A backend existed and the exchange failed: its state is unknown and it is fenced.
        case uncertain([String])
    }
    private func exchange(_ wire: LeaseRequest, _ request: AdmissionRequest, _ udid: UUID, _ entry: Entry) -> Outcome {
        // Fenced: nothing more is sent in this service lifetime, and nothing is assumed free.
        guard !fenced else { return .unavailable(["Admission backend fenced after a failed exchange"]) }
        if backend == nil {
            do { backend = try open() } catch { return .unavailable(["Admission backend unavailable"]) }
        }
        do {
            guard let backend else { throw AdmissionFailure.unavailable }
            let answer = try checkedReply(wire, backend)
            guard answer.udid == nil || answer.udid == udid.uuidString,
                  entry.token == nil || answer.token == nil || answer.token == entry.token,
                  entry.record.order == nil || answer.order == nil || answer.order == entry.record.order else {
                throw AdmissionFailure.invalid
            }
            let kind = request.action.kind
            switch answer.state {
            case .reconciled: throw AdmissionFailure.invalid
            case .queued:
                guard [.acquire, .poll].contains(kind) else { throw AdmissionFailure.invalid }
                return .answered(.waiting, token: answer.token, order: answer.order, position: answer.position, [])
            case .granted:
                // One simulator for the whole Worker: a second reservation is never reported.
                guard [.acquire, .poll].contains(kind),
                      !entries.contains(where: { $0.key != request.binding.backendAttemptID && $0.value.record.holdsCapacity }) else {
                    throw AdmissionFailure.invalid
                }
                return .answered(.admitted, token: answer.token, order: nil, position: nil, [])
            case .blocked: return .answered(.blocked, token: nil, order: nil, position: nil, answer.blockers)
            case .rejected: return .answered(.refused, token: nil, order: nil, position: nil, [answer.reason ?? ""])
            case .cancelled:
                guard kind == .cancelReservation else { throw AdmissionFailure.invalid }
                return .answered(.cancelled, token: answer.token, order: nil, position: nil, [])
            case .released:
                guard kind == .release else { throw AdmissionFailure.invalid }
                return .answered(.released, token: answer.token, order: nil, position: nil, [])
            case .quarantined:
                guard kind == .release else { throw AdmissionFailure.invalid }
                return .answered(.quarantined, token: answer.token, order: nil, position: nil, answer.blockers)
            }
        } catch {
            // Never restarted in this service lifetime; whatever it holds stays held.
            fenced = true; backend?.close()
            return .uncertain([error as? AdmissionFailure == .ownership ? "Admission backend identity changed" : "Admission backend exchange failed"])
        }
    }
    private func journal(_ entry: inout Entry, _ request: AdmissionRequest, _ requestID: UUID, _ outcome: Outcome) -> AdmissionResponse {
        switch outcome {
        case .answered(let state, let token, let order, let position, let detail):
            if let token { entry.token = token }
            if let order { entry.record.order = order }
            if entry.record.ticket == nil, entry.token != nil { entry.record.ticket = makeTicket() }
            entry.record.diagnostics = Self.diagnostics(detail)
            // A blocked or refused answer changes nothing the backend holds for this attempt.
            let keep = [.blocked, .refused].contains(state)
            if !keep { entry.record.position = position }
            return journal(&entry, request, requestID, state: state, keepState: keep)
        case .unavailable(let detail), .uncertain(let detail):
            entry.record.diagnostics = Self.diagnostics(detail)
            return journal(&entry, request, requestID, state: .unknown, keepState: true)
        }
    }
    /// `keepState` answers with `state` while the journal keeps the last backend-confirmed one.
    private func journal(_ entry: inout Entry, _ request: AdmissionRequest, _ requestID: UUID, state: AdmissionState, keepState: Bool) -> AdmissionResponse {
        if !keepState { entry.record.state = state }
        entry.lastSequence = request.sequence; entry.lastRequestID = requestID; entry.lastRequest = request
        let response = reply(request, requestID, state, entry: entry, entry.record.diagnostics)
        entry.lastResponse = response
        entries[request.binding.backendAttemptID] = entry
        _ = holdService(heldTitle())
        publish()
        return response
    }
    private func reply(_ request: AdmissionRequest, _ requestID: UUID, _ state: AdmissionState, entry: Entry?, _ detail: [String]) -> AdmissionResponse {
        sequence += 1
        let ticket = entry?.record.ticket
        let needsTicket = [.waiting, .admitted, .cancelled, .released, .quarantined].contains(state)
        // A state the contract requires a ticket for is never claimed without one.
        let effective = needsTicket && (ticket == nil || (state == .waiting && (entry?.record.order == nil || entry?.record.position == nil))) ? AdmissionState.unknown : state
        return .init(binding: request.binding, inReplyTo: requestID, requestSequence: request.sequence,
                     action: request.action.kind, source: source, generation: generation, sequence: sequence,
                     state: effective, ticket: ticket, order: ticket == nil ? nil : entry?.record.order,
                     position: effective == .waiting ? entry?.record.position : nil, diagnostics: Self.diagnostics(detail))
    }
    // MARK: The execution owner's view

    /// The backend's own current reply for one reserved attempt, asked again now. The execution
    /// adapter checks it against the real reservation, so it carries the backend's private token
    /// and goes to that adapter and nowhere else. Not a controller request: the request sequence
    /// the journal keeps is untouched.
    func claim(for binding: AdmissionBinding) throws -> Data {
        serial.lock(); defer { serial.unlock() }
        let key = binding.backendAttemptID
        guard !fenced, let backend, let entry = entries[key], entry.record.binding == binding,
              entry.record.state == .admitted, let token = entry.token else { throw AdmissionFailure.unavailable }
        let line: Data, answer: LeaseReply
        do { line = try backend.exchange(try LeaseRequest.poll(attempt: key).line()); answer = try LeaseReply.decode(line) }
        catch { fence(key, because: error); throw AdmissionFailure.invalid }
        // A reply that is not this grant ends the run as surely as a failed exchange; say which it was (B-28).
        if answer.state != .granted {
            entries[key]?.record.diagnostics = Self.diagnostics(["Admission poll answered " + answer.state.rawValue] + answer.blockers + [answer.reason].compactMap { $0 })
            publish()
        }
        guard answer.state == .granted, answer.token == token, answer.owner == owner,
              answer.udid == binding.resource.localResourceID else { throw AdmissionFailure.ownership }
        return line
    }

    /// Gives a reserved attempt back after its own run. The owner has already stopped the simulator
    /// it reserved; only the backend can confirm that and free the place. An unconfirmed shutdown
    /// stays held. Like `claim`, this leaves the controller's request sequence alone.
    func finish(_ binding: AdmissionBinding) -> AdmissionState {
        serial.lock(); defer { serial.unlock() }
        let key = binding.backendAttemptID
        guard !fenced, let backend, var entry = entries[key], entry.record.binding == binding,
              entry.record.holdsCapacity, let token = entry.token else { return .unknown }
        let answer: LeaseReply
        do { answer = try LeaseReply.decode(try backend.exchange(try LeaseRequest.release(attempt: key, token: token).line())) }
        catch { fence(key, because: error); return .unknown }
        guard answer.token == token, answer.owner == owner, [.released, .quarantined].contains(answer.state) else { return .unknown }
        if answer.state == .released, executing == binding { executing = nil }
        entry.record.state = answer.state == .released ? .released : .quarantined
        entry.record.diagnostics = Self.diagnostics(answer.blockers)
        entries[key] = entry
        _ = holdService(heldTitle())
        publish()
        return entry.record.state
    }
    /// Gives up a waiting ticket in this Worker's own name, for a service that is stopping after its current
    /// work: a ticket left behind by a service that has gone blocks every later request on this Mac. Only
    /// the backend's own `cancelled` counts, and anything else leaves the ticket as it was. Nothing held is
    /// touched here. The controller's request sequence is left alone, and its next request for this
    /// reservation is told the reservation already finished.
    func withdraw(_ binding: AdmissionBinding) -> AdmissionState {
        serial.lock(); defer { serial.unlock() }
        let key = binding.backendAttemptID
        guard !fenced, let backend, var entry = entries[key], entry.record.binding == binding,
              entry.record.state == .waiting, let token = entry.token else { return .unknown }
        let answer: LeaseReply
        do { answer = try LeaseReply.decode(try backend.exchange(try LeaseRequest.cancel(attempt: key, token: token).line())) }
        catch { fence(key, because: error); return .unknown }
        guard answer.state == .cancelled, answer.token == token, answer.owner == owner else { return .unknown }
        entry.record.state = .cancelled; entry.record.position = nil; entry.record.diagnostics = []
        entries[key] = entry
        _ = holdService(heldTitle())
        publish()
        return .cancelled
    }
    /// A failed exchange: the backend is closed for this service lifetime and what it holds stays held.
    private func fence(_ key: UUID, because error: (any Error)? = nil) {
        fenced = true; backend?.close()
        // Which way the exchange failed is kept beside the reservation, so a run it ended can say why (B-28).
        let reason = (error as? AdmissionFailure).map { "Admission backend exchange failed: \($0)" } ?? "Admission backend exchange failed"
        entries[key]?.record.diagnostics = [reason]
        publish()
    }

    private func heldTitle() -> String? {
        arrival.compactMap { entries[$0]?.record }.first(where: \.isLive)?.label
    }
    private func prune() {
        guard entries.count >= Self.journalLimit else { return }
        // Only finished reservations leave the journal; a live or uncertain one never does.
        for key in arrival where entries[key]?.record.isLive == false { entries[key] = nil }
        arrival.removeAll { entries[$0] == nil }
    }
    private func publish() {
        let value = AdmissionSnapshot(records: arrival.compactMap { entries[$0]?.record }, current: !fenced)
        published.lock(); latest = value; published.unlock()
    }
    /// Bounded inert display text: at most 16 entries of 512 printable scalars, no paths.
    static func diagnostics(_ values: [String]) -> [String] {
        values.prefix(16).map { value in
            let kept = String(String.UnicodeScalarView(value.unicodeScalars.prefix(512).map { scalar -> Unicode.Scalar in
                switch scalar.properties.generalCategory {
                case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator, .spaceSeparator: " "
                default: scalar
                }
            })).trimmingCharacters(in: .whitespaces)
            return kept.isEmpty ? "Detail unavailable" : kept.contains("/") ? "Detail withheld" : kept
        }
    }
}

/// The service's one admission owner. Requests reach it only over the paired controller
/// channel; there is no local route yet because no native owner can vouch for a local run.
@MainActor final class AdmissionService {
    let coordinator: AdmissionCoordinator
    private let queue = DispatchQueue(label: "com.signalbox.worker.admission")
    /// Unknown readiness blocks; the composition supplies the service's current reasons.
    var blockers: () -> [String] = { ["Observation unknown"] }
    var send: (AdmissionResponse) async throws -> Void = { _ in throw PairingFailure.closed }
    init(coordinator: AdmissionCoordinator) { self.coordinator = coordinator }
    func snapshot() -> AdmissionSnapshot { coordinator.snapshot() }
    /// Called only after the pinned controller's frame was authenticated and authorized.
    func handleControl(_ frame: ControlFrame) async throws {
        guard frame.version.major == 1, frame.version.minor >= 2,
              case .admissionRequest(let request) = frame.operation else { throw PairingFailure.wrongOperation }
        let coordinator = coordinator, reasons = blockers(), identifier = frame.requestID
        // Backend pipe I/O blocks, so it runs on this owner's serial queue, never a cooperative thread.
        let response = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: coordinator.handle(request, requestID: identifier, origin: .controller, blockers: reasons)) }
        }
        try await send(response)
    }
    /// The helper's control vocabulary: admission is handled here, the rest stays with readiness.
    func route(_ frame: ControlFrame, otherwise: (ControlFrame) async throws -> Void) async throws {
        if frame.operation.kind == .admissionRequest { try await handleControl(frame) }
        else { try await otherwise(frame) }
    }
    /// Production composition: the pinned backend, started on first use from trusted enrollment.
    static func production(machine: MachineIdentity, holdService: @escaping @Sendable (String?) -> Bool) -> AdmissionService {
        .init(coordinator: .init(source: .init(machine: machine, localSourceID: "worker-admission"),
            open: { try LeaseChild(LeaseChild.launch(log: LeaseChild.logURL)) }, holdService: holdService))
    }
}
