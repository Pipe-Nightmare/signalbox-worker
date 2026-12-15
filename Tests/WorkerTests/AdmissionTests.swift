import Foundation
import AppKit
import CryptoKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

/// How long a test waits for a child process to do what it is expected to do. Children here can go unscheduled
/// for seconds on a heavily loaded Mac, so a wait that should succeed is generous: it ends as soon as the child
/// answers and runs out only when something is really wrong. A wait whose running out is what a test checks
/// stays short (B-11, D-09).
private let patience: TimeInterval = 60
/// A one-simulator stand-in for failure injection and ordering. The recorded transcripts,
/// not this model, are the evidence of what the pinned backend answers.
private final class ScriptedBackend: LeaseBackend, @unchecked Sendable {
    let identity = LeaseBackendIdentity(machine_id: "test-host", execution_uid: 501, process_id: 77)
    private let lock = NSLock()
    private var sent: [[String: String]] = []
    private var tokens: [String: String] = [:], queue: [String] = [], orders: [String: Int] = [:]
    private var holder: String?, next = 0, inFlight = 0, most = 0, closes = 0
    var owner: [String: Any] = ["machine_id": "test-host", "execution_uid": 501, "boot_session_id": "boot", "pid": 77, "process_start": "start"]
    var shutdownConfirmed = true
    var fails = false
    var raw: Data?
    var override: (([String: String]) -> [String: Any]?)?
    var requests: [[String: String]] { lock.lock(); defer { lock.unlock() }; return sent }
    var mostInFlight: Int { lock.lock(); defer { lock.unlock() }; return most }
    var closed: Int { lock.lock(); defer { lock.unlock() }; return closes }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); inFlight += 1; most = max(most, inFlight); lock.unlock()
        defer { lock.lock(); inFlight -= 1; lock.unlock() }
        Thread.sleep(forTimeInterval: 0.002)
        lock.lock(); defer { lock.unlock() }
        let request = try JSONSerialization.jsonObject(with: line) as! [String: String]
        sent.append(request)
        if fails { throw AdmissionFailure.unavailable }
        if let raw { return raw }
        var answer = override?(request) ?? model(request)
        answer["schema_version"] = answer["schema_version"] ?? 1; answer["kind"] = answer["kind"] ?? "worker_admission"
        answer["api_version"] = answer["api_version"] ?? 1
        if answer["state"] as? String != "rejected" { answer["owner"] = answer["owner"] ?? owner }
        return try JSONSerialization.data(withJSONObject: answer)
    }
    private func model(_ request: [String: String]) -> [String: Any] {
        let attempt = request["attempt_id"]!
        switch request["operation"]! {
        case "acquire", "poll":
            if tokens[attempt] == nil {
                guard request["operation"] == "acquire" else { return ["state": "rejected", "reason": "attempt not found"] }
                next += 1; tokens[attempt] = String(format: "00000000-0000-0000-0000-%012x", next)
                orders[attempt] = next; queue.append(attempt)
            }
            let udid = request["udid"] ?? udids[attempt]!; udids[attempt] = udid
            if holder == nil, queue.first == attempt { holder = attempt; queue.removeFirst() }
            if holder == attempt { return ["state": "granted", "token": tokens[attempt]!, "udid": udid] }
            return ["state": "queued", "token": tokens[attempt]!, "udid": udid, "order": orders[attempt]!, "position": queue.firstIndex(of: attempt)! + 1]
        case "cancel":
            queue.removeAll { $0 == attempt }
            return ["state": "cancelled", "token": tokens[attempt]!, "udid": udids[attempt]!]
        default:
            guard shutdownConfirmed else { return ["state": "quarantined", "token": tokens[attempt]!, "udid": udids[attempt]!, "blockers": ["owned simulator shutdown not confirmed"]] }
            holder = nil
            return ["state": "released", "token": tokens[attempt]!, "udid": udids[attempt]!]
        }
    }
    private var udids: [String: String] = [:]
    func close() { lock.lock(); closes += 1; lock.unlock() }
}
private final class Recorder<T>: @unchecked Sendable {
    private let lock = NSLock(); private var items: [T] = []
    func add(_ item: T) { lock.lock(); items.append(item); lock.unlock() }
    var all: [T] { lock.lock(); defer { lock.unlock() }; return items }
}

struct AdmissionTests {
    private let udid = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private func binding(_ number: Int, machine: MachineIdentity = AdmissionFixture.source.machine, pool: String = "simulator",
                         controller: ControllerIdentity = AdmissionFixture.controller, backendID: UUID? = nil) -> AdmissionBinding {
        .init(attempt: .init(run: .init(controller: controller, runID: AdmissionFixture.identifier(0xA000, number)), partitionID: "unit-\(number)", generation: 1),
              backendAttemptID: backendID ?? AdmissionFixture.identifier(0xB000, number),
              resource: .init(machine: machine, poolKind: pool, localResourceID: AdmissionFixture.identifier(0, number).uuidString))
    }
    private func coordinator(_ backend: ScriptedBackend, opened: Recorder<Int>? = nil, held: Recorder<String?>? = nil,
                             stopping: Bool = false, unavailable: Bool = false) -> AdmissionCoordinator {
        .init(source: AdmissionFixture.source, generation: AdmissionFixture.generation,
              open: { opened?.add(1); if unavailable { throw AdmissionFailure.unavailable }; return backend },
              holdService: { held?.add($0); return !stopping })
    }
    private func ask(_ coordinator: AdmissionCoordinator, _ number: Int, _ sequence: UInt64, _ action: AdmissionAction,
                     origin: AdmissionOrigin = .controller, id: UUID = UUID(), blockers: [String] = []) -> AdmissionResponse {
        coordinator.handle(.init(binding: binding(number), sequence: sequence, action: action), requestID: id, origin: origin, blockers: blockers)
    }
    private func encodes(_ response: AdmissionResponse) -> Bool {
        (try? ControlFrameCodec.encode(.init(version: .init(major: 1, minor: 2), requestID: UUID(), operation: .admissionResponse(response)))) != nil
    }

    // MARK: recorded backend replays

    @Test func competingRequestsAndAnUnmanagedSimulatorNeverReserveMoreThanOne() throws {
        let transcript = try AdmissionFixture.transcript("competing")
        let (replay, coordinator, backend) = try AdmissionFixture.run(transcript)
        #expect(replay.exchanges.map(\.response.state) == [.waiting, .waiting, .waiting, .waiting, .admitted, .waiting, .quarantined, .released, .admitted])
        #expect(replay.mostReservedAtOnce == 1 && replay.backendExchanges == 9 && replay.reserved == 1 && replay.waiting == 0)
        #expect(replay.exchanges.allSatisfy { encodes($0.response) } && !replay.executionEnabled)
        // While the unmanaged simulator is booted nobody is admitted, and the queue is real.
        #expect(try AdmissionFixture.replay("competing", steps: 3).reserved == 0)
        #expect(try AdmissionFixture.replay("competing", steps: 3).waiting == 2)
        // The second request keeps one visible ticket and its original order from first wait to admission.
        let second = replay.exchanges.filter { $0.origin == .local }.map(\.response)
        #expect(Set(second.map(\.ticket)).count == 1 && second[0].ticket != nil)
        #expect(second.map(\.order) == [2, 2, 2, 2, 2] && second.map(\.position) == [2, 2, 2, 1, nil])
        let first = replay.exchanges.filter { $0.origin == .controller }.map(\.response)
        #expect(Set(first.map(\.ticket)).count == 1 && first[0].ticket != second[0].ticket)
        // Release before confirmed shutdown stays held and says why.
        #expect(first[2].state == .quarantined && first[2].diagnostics == ["owned simulator shutdown not confirmed"])
        // The private backend token never becomes the visible ticket or part of any record.
        let tokens = Set(transcript.exchanges.compactMap { exchange -> String? in
            if case .object(let reply) = exchange.response, case .string(let token)? = reply["token"] { return token }; return nil
        })
        #expect(tokens.count == 2 && replay.exchanges.allSatisfy { !tokens.contains($0.response.ticket?.uuidString.lowercased() ?? "") })
        let exported = String(decoding: try JSONEncoder().encode(replay), as: UTF8.self)
        #expect(tokens.allSatisfy { !exported.contains($0) } && !exported.contains("fixture-start") && !exported.contains("process_start"))
        // Every request the coordinator sent was exactly the recorded one: the fixed vocabulary only.
        let allowed: Set<String> = ["operation", "attempt_id", "udid", "client", "label", "token"]
        #expect(transcript.exchanges.allSatisfy { Set($0.request.keys).isSubset(of: allowed) && ["acquire", "poll", "cancel", "release"].contains($0.request["operation"]!) })
        // Past the recording the backend is silent: the coordinator fences it and invents nothing.
        let step = transcript.exchanges[8].step
        let late = coordinator.handle(.init(binding: AdmissionFixture.binding(step), sequence: 99, action: .poll(ticket: second[0].ticket!)), requestID: UUID(), origin: .local)
        #expect(late.state == .unknown && late.ticket == second[0].ticket && backend.replayed == 9)
        #expect(!coordinator.snapshot().current && coordinator.snapshot().reserved == 1)
    }
    @Test func staleUnreadableOrTransitionalObservationRefusesNewWorkWithoutATicket() throws {
        let replay = try AdmissionFixture.replay("unknown")
        #expect(replay.exchanges.map(\.response.state) == [.blocked, .blocked, .blocked])
        #expect(replay.exchanges.allSatisfy { $0.response.ticket == nil && $0.response.order == nil && encodes($0.response) })
        #expect(replay.exchanges.map(\.response.diagnostics) == [["simulator inventory stale", "incomplete simulator inventory"], ["simulator inventory stale"], ["transitional or unknown simulator state"]])
        #expect(replay.snapshot.records.isEmpty && replay.reserved == 0 && replay.waiting == 0 && replay.backendExchanges == 3)
    }
    @Test func localAndControllerRequestsShareOneBackendAndAWaitingTicketCanBeCancelled() throws {
        let transcript = try AdmissionFixture.transcript("cancelled")
        let held = Recorder<String?>()
        let (replay, coordinator, backend) = try AdmissionFixture.run(transcript, holdService: { held.add($0); return true })
        #expect(replay.exchanges.map(\.origin) == [.local, .controller, .controller])
        #expect(replay.exchanges.map(\.response.state) == [.admitted, .waiting, .cancelled])
        #expect(transcript.exchanges.map { $0.request["client"] } == ["local", "controller", nil])
        #expect(replay.mostReservedAtOnce == 1 && replay.reserved == 1 && replay.waiting == 0)
        #expect(replay.exchanges[1].response.ticket == replay.exchanges[2].response.ticket)
        // The local reservation keeps the service alive throughout; a finished ticket no longer answers.
        #expect(held.all.last == "Local simulator job" && !held.all.contains(nil))
        let step = transcript.exchanges[2].step
        let again = coordinator.handle(.init(binding: AdmissionFixture.binding(step), sequence: 3, action: .poll(ticket: replay.exchanges[2].response.ticket!)), requestID: UUID(), origin: .controller)
        #expect(again.state == .refused && backend.replayed == 3)
        // The same reservation identity presented through the other route is refused before the backend.
        let other = coordinator.handle(.init(binding: AdmissionFixture.binding(transcript.exchanges[0].step), sequence: 2, action: .release(ticket: replay.exchanges[0].response.ticket!)), requestID: UUID(), origin: .controller)
        #expect(other.state == .refused && other.ticket == nil && backend.replayed == 3)
    }
    @Test func recordedProvenanceMustMatchThePinnedBackendAndCoreCorrelatorAcceptsEveryReply() throws {
        let transcript = try AdmissionFixture.transcript("competing")
        #expect(transcript.backend == .init(revision: AuthoritativeLeaseObserver.sourceRevision, sha256: AuthoritativeLeaseObserver.sourceHash, api_version: 1))
        let bytes = try Data(contentsOf: #require(Bundle.main.url(forResource: "admission-competing", withExtension: "json")))
        var object = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        object["backend"] = ["revision": AuthoritativeLeaseObserver.sourceRevision, "sha256": String(repeating: "0", count: 64), "api_version": 1]
        let stale = try JSONDecoder().decode(ReplayLeaseBackend.Transcript.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(throws: AdmissionFailure.unavailable) { _ = try ReplayLeaseBackend(stale) }
        #expect(throws: AdmissionFixture.Invalid.self) { _ = try AdmissionFixture.transcript("live") }
        // Core's own response correlator, fed the exact frames a controller would see.
        let replay = try AdmissionFixture.replay("competing")
        for origin in [AdmissionOrigin.controller, .local] {
            let step = try #require(transcript.exchanges.first { $0.step.origin == origin.rawValue }?.step)
            var receiver = AdmissionReceiver(binding: AdmissionFixture.binding(step), source: AdmissionFixture.source, generation: AdmissionFixture.generation)
            var ticket: UUID?
            for (index, exchange) in replay.exchanges.enumerated() where exchange.origin == origin {
                let reply = exchange.response
                let action: AdmissionAction = switch reply.action {
                case .acquire: .acquire(label: step.label)
                case .poll: .poll(ticket: ticket!)
                case .cancelReservation: .cancelReservation(ticket: ticket!)
                case .release: .release(ticket: ticket!)
                }
                let sent = ControlFrame(version: .init(major: 1, minor: 2), requestID: reply.inReplyTo,
                                        operation: .admissionRequest(.init(binding: reply.binding, sequence: reply.requestSequence, action: action)))
                try receiver.expectResponse(to: sent, sentAtNanoseconds: UInt64(index))
                let accepted = receiver.receive(.init(version: .init(major: 1, minor: 2), requestID: UUID(), operation: .admissionResponse(reply)), receivedAtNanoseconds: UInt64(index))
                #expect(accepted)
                ticket = reply.ticket ?? ticket
            }
            #expect(receiver.contact(clock: FixedMonotonicClock(nanoseconds: 9)).state == (origin == .controller ? .released : .admitted))
        }
    }

    // MARK: one serial owner

    @Test func simultaneousRequestsAreSerialisedAndOnlyOneIsReserved() {
        let backend = ScriptedBackend(), opened = Recorder<Int>(), coordinator = coordinator(backend, opened: opened)
        let replies = Recorder<(Int, AdmissionResponse)>()
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            replies.add((index, ask(coordinator, index + 1, 1, .acquire(label: "job \(index)"), origin: index % 2 == 0 ? .controller : .local)))
        }
        let all = replies.all
        #expect(all.filter { $0.1.state == .admitted }.count == 1 && all.filter { $0.1.state == .waiting }.count == 7)
        #expect(backend.mostInFlight == 1 && opened.all.count == 1)
        #expect(Set(backend.requests.compactMap { $0["client"] }) == ["local", "controller"])
        #expect(Set(all.compactMap(\.1.ticket)).count == 8 && coordinator.snapshot().reserved == 1 && coordinator.snapshot().waiting == 7)
        // Every waiter polls again and still has its own ticket and order; nobody else gets in.
        for (index, reply) in all where reply.state == .waiting {
            let polled = ask(coordinator, index + 1, 2, .poll(ticket: reply.ticket!), origin: index % 2 == 0 ? .controller : .local)
            #expect(polled.state == .waiting && polled.ticket == reply.ticket && polled.order == reply.order)
        }
        #expect(coordinator.snapshot().reserved == 1)
    }
    @Test func aSecondGrantFromTheBackendIsNeverReported() {
        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        #expect(ask(coordinator, 1, 1, .acquire(label: "first")).state == .admitted)
        backend.override = { request in ["state": "granted", "token": "00000000-0000-0000-0000-0000000000ff", "udid": request["udid"]!] }
        let second = ask(coordinator, 2, 1, .acquire(label: "second"))
        #expect(second.state == .unknown && second.ticket == nil && backend.closed == 1)
        #expect(coordinator.snapshot().reserved == 1 && !coordinator.snapshot().current)
        // Fenced for this service lifetime: nothing more is sent and nothing is assumed free.
        let sent = backend.requests.count
        #expect(ask(coordinator, 3, 1, .acquire(label: "third")).state == .unknown && backend.requests.count == sent)
    }

    // MARK: journal, tickets and ownership

    @Test func retriesSequencesAndReservationIdentityAreJournalled() {
        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        let id = UUID()
        let granted = ask(coordinator, 1, 1, .acquire(label: "held"), id: id)
        let waiting = ask(coordinator, 2, 1, .acquire(label: "queued"))
        #expect(granted.state == .admitted && waiting.state == .waiting && waiting.position == 1 && waiting.order == 2)
        // An identical retry is answered from the journal; reuse with other content is refused.
        #expect(ask(coordinator, 1, 1, .acquire(label: "held"), id: id) == granted && backend.requests.count == 2)
        #expect(ask(coordinator, 1, 2, .poll(ticket: granted.ticket!), id: id).state == .refused)
        #expect(ask(coordinator, 1, 1, .acquire(label: "held"), origin: .local, id: id).state == .refused)
        // Order, label, ticket and binding are fixed once journalled.
        #expect(ask(coordinator, 1, 1, .poll(ticket: granted.ticket!)).diagnostics == ["Request out of order"])
        #expect(ask(coordinator, 1, 2, .acquire(label: "renamed")).state == .refused)
        #expect(ask(coordinator, 2, 2, .poll(ticket: granted.ticket!)).diagnostics == ["Ticket does not belong to this reservation"])
        #expect(ask(coordinator, 2, 2, .release(ticket: UUID())).state == .refused)
        #expect(ask(coordinator, 9, 1, .poll(ticket: UUID())).diagnostics == ["Unknown reservation"])
        #expect(ask(coordinator, 9, 1, .release(ticket: waiting.ticket!)).state == .refused)
        let rebound = coordinator.handle(.init(binding: binding(1, backendID: UUID()), sequence: 1, action: .acquire(label: "held")), requestID: UUID(), origin: .controller)
        #expect(rebound.diagnostics == ["Attempt already has a reservation identity"])
        let elsewhere = coordinator.handle(.init(binding: binding(7, machine: .init(installationID: UUID())), sequence: 1, action: .acquire(label: "x")), requestID: UUID(), origin: .controller)
        #expect(elsewhere.diagnostics == ["Resource belongs to another machine"])
        for malformed in [AdmissionRequest(binding: binding(7, pool: "compile"), sequence: 1, action: .acquire(label: "x")),
                          .init(binding: binding(7), sequence: 0, action: .acquire(label: "x")),
                          .init(binding: binding(7), sequence: 1, action: .acquire(label: "line\nbreak"))] {
            #expect(coordinator.handle(malformed, requestID: UUID(), origin: .controller).diagnostics == ["Malformed admission request"])
        }
        // None of those refusals reached the backend or changed what is held.
        #expect(backend.requests.count == 2 && coordinator.snapshot().reserved == 1 && coordinator.snapshot().waiting == 1)
        // A repeated acquire is the backend's own idempotent answer: same ticket, same order.
        let repeated = ask(coordinator, 2, 2, .acquire(label: "queued"))
        #expect(repeated.state == .waiting && repeated.ticket == waiting.ticket && repeated.order == waiting.order)
    }
    @Test func releaseNeedsTheExactOwnedReservationAndConfirmedShutdown() {
        let backend = ScriptedBackend(), held = Recorder<String?>(), coordinator = coordinator(backend, held: held)
        let granted = ask(coordinator, 1, 1, .acquire(label: "owned"))
        let waiting = ask(coordinator, 2, 1, .acquire(label: "next"), origin: .local)
        // A waiting ticket cannot release anything, and another attempt's handle is foreign.
        #expect(ask(coordinator, 1, 2, .release(ticket: waiting.ticket!)).state == .refused && backend.requests.count == 2)
        backend.shutdownConfirmed = false
        let quarantined = ask(coordinator, 1, 2, .release(ticket: granted.ticket!))
        #expect(quarantined.state == .quarantined && quarantined.ticket == granted.ticket && coordinator.snapshot().reserved == 1)
        #expect(backend.requests.last == ["operation": "release", "attempt_id": binding(1).backendAttemptID.uuidString.lowercased(), "token": "00000000-0000-0000-0000-000000000001"])
        #expect(ask(coordinator, 2, 2, .poll(ticket: waiting.ticket!), origin: .local).state == .waiting)
        backend.shutdownConfirmed = true
        #expect(ask(coordinator, 1, 3, .release(ticket: granted.ticket!)).state == .released && coordinator.snapshot().reserved == 0)
        #expect(ask(coordinator, 1, 4, .release(ticket: granted.ticket!)).diagnostics == ["Reservation already finished"])
        let admitted = ask(coordinator, 2, 3, .poll(ticket: waiting.ticket!), origin: .local)
        #expect(admitted.state == .admitted && admitted.ticket == waiting.ticket && admitted.order == waiting.order)
        // The backend's process identity changes mid-life: its word on release is not accepted.
        backend.owner["process_start"] = "another start"
        let fenced = ask(coordinator, 2, 4, .release(ticket: waiting.ticket!), origin: .local)
        #expect(fenced.state == .unknown && fenced.diagnostics == ["Admission backend identity changed"])
        #expect(coordinator.snapshot().reserved == 1 && !coordinator.snapshot().current && backend.closed == 1)
        // The service stays held by the reservation nobody could confirm released.
        #expect(held.all.last == "next")
    }
    @Test func theFirstReplyMustComeFromThisServicesOwnBackend() {
        for (field, value) in [("pid", 78 as Any), ("machine_id", "other-host"), ("execution_uid", 502), ("boot_session_id", ""), ("process_start", "")] {
            let backend = ScriptedBackend(); backend.owner[field] = value
            let coordinator = coordinator(backend)
            let reply = ask(coordinator, 1, 1, .acquire(label: "x"))
            #expect(reply.state == .unknown && reply.ticket == nil && backend.closed == 1 && !coordinator.snapshot().current)
        }
        // A reply about another simulator, a changed token or a state the action cannot produce is refused too.
        for answer in [["state": "granted", "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-0000000000EE"],
                       ["state": "released", "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-000000000001"],
                       ["state": "cancelled", "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-000000000001"],
                       ["state": "quarantined", "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-000000000001"]] {
            let backend = ScriptedBackend(); backend.override = { _ in answer }
            #expect(ask(coordinator(backend), 1, 1, .acquire(label: "x")).state == .unknown && backend.closed == 1)
        }
        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        _ = ask(coordinator, 1, 1, .acquire(label: "first")); let waiting = ask(coordinator, 2, 1, .acquire(label: "second"))
        backend.override = { request in ["state": "queued", "token": "00000000-0000-0000-0000-0000000000aa", "udid": request["udid"] ?? "00000000-0000-0000-0000-000000000002", "order": 2, "position": 1] }
        #expect(ask(coordinator, 2, 2, .poll(ticket: waiting.ticket!)).state == .unknown)
        let again = ScriptedBackend(), second = self.coordinator(again)
        _ = ask(second, 1, 1, .acquire(label: "first")); let queued = ask(second, 2, 1, .acquire(label: "second"))
        again.override = { _ in ["state": "granted", "token": "00000000-0000-0000-0000-000000000002", "udid": "00000000-0000-0000-0000-000000000002"] }
        #expect(ask(second, 2, 2, .cancelReservation(ticket: queued.ticket!)).state == .unknown)
        for state in ["queued", "granted"] {
            let wrong = ScriptedBackend(), third = self.coordinator(wrong)
            let granted = ask(third, 1, 1, .acquire(label: "first"))
            wrong.override = { _ in ["state": state, "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-000000000001", "order": 1, "position": 1] }
            #expect(ask(third, 1, 2, .release(ticket: granted.ticket!)).state == .unknown && third.snapshot().reserved == 1)
        }
    }
    @Test func backendRefusalsAndFailuresNeverBecomeAReservation() {
        let unavailable = Recorder<Int>(), held = Recorder<String?>()
        let absent = coordinator(ScriptedBackend(), opened: unavailable, held: held, unavailable: true)
        let first = ask(absent, 1, 1, .acquire(label: "x"))
        #expect(first.state == .unknown && first.diagnostics == ["Admission backend unavailable"] && absent.snapshot().records.isEmpty)
        // Nothing was started, so nothing is fenced: a later request may try again, and the service is not held.
        _ = ask(absent, 1, 2, .acquire(label: "x"))
        #expect(unavailable.all.count == 2 && absent.snapshot().current && held.all.last == .some(nil))

        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        backend.override = { _ in ["state": "rejected", "reason": "exact simulator absent from authoritative inventory"] }
        let rejected = ask(coordinator, 1, 1, .acquire(label: "x"))
        #expect(rejected.state == .refused && rejected.diagnostics == ["exact simulator absent from authoritative inventory"] && coordinator.snapshot().records.isEmpty)
        backend.override = { _ in ["state": "blocked", "blockers": ["foreign or stale Worker ownership requires lifecycle reconciliation", "state at /private/tmp/secret"]] }
        let blocked = ask(coordinator, 1, 2, .acquire(label: "x"))
        #expect(blocked.state == .blocked && blocked.diagnostics == ["foreign or stale Worker ownership requires lifecycle reconciliation", "Detail withheld"])
        backend.override = nil
        let waiting: AdmissionResponse = { _ = ask(coordinator, 1, 3, .acquire(label: "x")); return ask(coordinator, 2, 1, .acquire(label: "y")) }()
        // A blocked or rejected answer about a known ticket keeps the ticket and what was last confirmed.
        backend.override = { _ in ["state": "blocked", "blockers": ["simulator inventory stale"]] }
        let stale = ask(coordinator, 2, 2, .poll(ticket: waiting.ticket!))
        #expect(stale.state == .blocked && stale.ticket == waiting.ticket && stale.order == waiting.order && stale.position == nil)
        backend.override = { _ in ["state": "rejected", "reason": "attempt not found"] }
        #expect(ask(coordinator, 2, 3, .poll(ticket: waiting.ticket!)).state == .refused && coordinator.snapshot().waiting == 1)
        // A transport failure or malformed reply fences the backend and keeps everything held.
        backend.override = nil; backend.fails = true
        let failed = ask(coordinator, 2, 4, .poll(ticket: waiting.ticket!))
        #expect(failed.state == .unknown && failed.ticket == waiting.ticket && encodes(failed))
        #expect(coordinator.snapshot().reserved == 1 && coordinator.snapshot().waiting == 1 && !coordinator.snapshot().current)
        let garbled = ScriptedBackend(); garbled.raw = Data("not json".utf8)
        let other = self.coordinator(garbled)
        let uncertain = ask(other, 1, 1, .acquire(label: "x"))
        // The request was sent, so the outcome is uncertain and stays journalled as possibly held.
        #expect(uncertain.state == .unknown && other.snapshot().records.map(\.state) == [.unknown] && garbled.closed == 1)
    }
    @Test func readinessBlockersStopAdmissionButNeverCleanup() {
        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        let refused = ask(coordinator, 1, 1, .acquire(label: "x"), blockers: ["Connect external power"])
        #expect(refused.state == .blocked && refused.diagnostics == ["Connect external power"] && backend.requests.isEmpty && coordinator.snapshot().records.isEmpty)
        let granted = ask(coordinator, 1, 2, .acquire(label: "x")), waiting = ask(coordinator, 2, 1, .acquire(label: "y"))
        let held = ask(coordinator, 2, 2, .poll(ticket: waiting.ticket!), blockers: ["Worker sleeping"])
        #expect(held.state == .blocked && held.ticket == waiting.ticket && held.order == waiting.order && backend.requests.count == 2)
        #expect(coordinator.snapshot().waiting == 1)
        #expect(ask(coordinator, 2, 3, .cancelReservation(ticket: waiting.ticket!), blockers: ["Worker sleeping"]).state == .cancelled)
        #expect(ask(coordinator, 1, 3, .poll(ticket: granted.ticket!), blockers: ["Worker sleeping"]).state == .admitted)
        #expect(ask(coordinator, 1, 4, .release(ticket: granted.ticket!), blockers: ["Worker sleeping"]).state == .released)
    }
    @Test func reservationsHoldTheServiceAndAStoppingServiceRefusesNewWork() {
        let backend = ScriptedBackend(), held = Recorder<String?>(), coordinator = coordinator(backend, held: held)
        let granted = ask(coordinator, 1, 1, .acquire(label: "Supplied title — one"))
        let waiting = ask(coordinator, 2, 1, .acquire(label: "two"))
        #expect(held.all.allSatisfy { $0 == "Supplied title — one" })
        _ = ask(coordinator, 1, 2, .release(ticket: granted.ticket!))
        #expect(held.all.last == "two")
        _ = ask(coordinator, 2, 2, .cancelReservation(ticket: waiting.ticket!))
        #expect(held.all.last == .some(nil))
        let stopping = self.coordinator(backend, stopping: true)
        let sent = backend.requests.count
        let refused = ask(stopping, 3, 1, .acquire(label: "late"))
        #expect(refused.state == .refused && refused.diagnostics == ["Service is stopping"] && backend.requests.count == sent)
        // The real supervisor seam: a reservation refuses an idle stop, and a stop refuses a reservation.
        let supervisor = ServiceSupervisor(processID: 1, terminateSelf: {})
        let live = AdmissionCoordinator(source: AdmissionFixture.source, open: { ScriptedBackend() }, holdService: { supervisor.setActiveWork($0) })
        let reply = ask(live, 1, 1, .acquire(label: "kept"))
        #expect(supervisor.state().activeWorkID == "kept")
        _ = ask(live, 1, 2, .release(ticket: reply.ticket!))
        #expect(supervisor.state().activeWorkID == nil)
        supervisor.stopIfIdle { #expect($0) }
        #expect(ask(live, 2, 1, .acquire(label: "after stop")).state == .refused)
    }
    @Test func theJournalIsBoundedAndOnlyFinishedReservationsLeaveIt() {
        let backend = ScriptedBackend(), coordinator = coordinator(backend)
        var replies: [AdmissionResponse] = []
        for number in 1...AdmissionCoordinator.journalLimit { replies.append(ask(coordinator, number, 1, .acquire(label: "job"))) }
        #expect(ask(coordinator, 500, 1, .acquire(label: "over")).diagnostics == ["Admission journal full"])
        #expect(coordinator.snapshot().records.count == AdmissionCoordinator.journalLimit)
        #expect(ask(coordinator, 2, 2, .cancelReservation(ticket: replies[1].ticket!)).state == .cancelled)
        #expect(ask(coordinator, 500, 2, .acquire(label: "over")).state == .waiting)
        #expect(coordinator.snapshot().records.count == AdmissionCoordinator.journalLimit && coordinator.snapshot().reserved == 1)
        #expect(AdmissionCoordinator.diagnostics(Array(repeating: "x", count: 40)).count == 16)
        #expect(AdmissionCoordinator.diagnostics([String(repeating: "é", count: 600), "tab\there", "\u{200B}"]) == [String(repeating: "é", count: 512), "tab here", "Detail unavailable"])
    }

    // MARK: backend wire and owned child

    @Test func requestLinesUseOnlyTheBackendVocabulary() throws {
        let attempt = UUID(uuidString: "ABCDEF00-0000-0000-0000-00000000000A")!
        func object(_ request: LeaseRequest) throws -> [String: String] { try #require(try JSONSerialization.jsonObject(with: request.line()) as? [String: String]) }
        #expect(try object(.acquire(attempt: attempt, udid: udid, client: .controller, label: "Título — 日本語")) ==
                ["operation": "acquire", "attempt_id": "abcdef00-0000-0000-0000-00000000000a", "udid": udid.uuidString, "client": "controller", "label": "Título — 日本語"])
        #expect(try object(.poll(attempt: attempt)) == ["operation": "poll", "attempt_id": attempt.uuidString.lowercased()])
        #expect(try object(.cancel(attempt: attempt, token: "t")) == ["operation": "cancel", "attempt_id": attempt.uuidString.lowercased(), "token": "t"])
        #expect(try object(.release(attempt: attempt, token: "t")) == ["operation": "release", "attempt_id": attempt.uuidString.lowercased(), "token": "t"])
        #expect(try !LeaseRequest.poll(attempt: attempt).line().contains(10))
        #expect(throws: AdmissionFailure.limit) { _ = try LeaseRequest.release(attempt: attempt, token: String(repeating: "x", count: 4096)).line() }
    }
    @Test func repliesAreDecodedStrictly() throws {
        let owner: [String: Any] = ["machine_id": "m", "execution_uid": 501, "boot_session_id": "b", "pid": 9, "process_start": "s"]
        func reply(_ changes: [String: Any?], base: [String: Any]? = nil) throws -> LeaseReply {
            var object = base ?? ["schema_version": 1, "kind": "worker_admission", "api_version": 1, "state": "queued", "owner": owner,
                                  "token": "00000000-0000-0000-0000-000000000001", "udid": "00000000-0000-0000-0000-0000000000AA", "order": 3, "position": 2]
            for (key, value) in changes { object[key] = value }
            return try LeaseReply.decode(JSONSerialization.data(withJSONObject: object))
        }
        #expect(try reply(["state": "reconciled", "token": nil, "order": nil, "position": nil]).state == .reconciled)
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["state": "reconciled", "order": nil, "position": nil]) }
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["state": "reconciled", "token": nil, "order": nil, "position": nil, "udid": nil]) }
        let queued = try reply([:])
        #expect(queued.state == .queued && queued.order == 3 && queued.position == 2 && queued.owner?.pid == 9)
        for change in [["schema_version": 2], ["api_version": 2], ["kind": "worker_resource_observation"], ["state": "ready"], ["surprise": true],
                       ["token": "00000000-0000-0000-0000-0000000000AB"], ["token": "not-a-uuid"], ["udid": "00000000-0000-0000-0000-0000000000aa"],
                       ["order": 0], ["order": nil], ["position": nil], ["owner": nil], ["token": nil], ["schema_version": true]] as [[String: Any?]] {
            #expect(throws: AdmissionFailure.invalid) { _ = try reply(change) }
        }
        #expect(try reply(["state": "granted", "order": nil, "position": nil]).state == .granted)
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["state": "granted"]) }
        #expect(try reply(["state": "blocked", "token": nil, "udid": nil, "order": nil, "position": nil, "blockers": ["a"]]).blockers == ["a"])
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["state": "blocked", "order": nil, "position": nil]) }
        let rejected: [String: Any] = ["schema_version": 1, "kind": "worker_admission", "api_version": 1, "state": "rejected", "reason": "no"]
        #expect(try reply([:], base: rejected).reason == "no")
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["owner": owner], base: rejected) }
        #expect(throws: AdmissionFailure.invalid) { _ = try reply(["reason": nil], base: rejected) }
        #expect(throws: AdmissionFailure.invalid) { _ = try LeaseReply.decode(Data("[]".utf8)) }
        #expect(throws: AdmissionFailure.limit) { _ = try LeaseReply.decode(Data(count: LeaseChild.replyLimit + 1)) }
        // Recorded replies keep their exact meaning through the replay encoder.
        for name in AdmissionFixture.names {
            for exchange in try AdmissionFixture.transcript(name).exchanges { _ = try LeaseReply.decode(JSONEncoder().encode(exchange.response)) }
        }
        let mixed = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"a":[1,1.5,true,null,"x"]}"#.utf8))
        #expect(mixed == .object(["a": .array([.number(1), .number(1.5), .bool(true), .null, .string("x")])]))
        #expect(String(decoding: try JSONEncoder().encode(mixed), as: UTF8.self) == #"{"a":[1,1.5,true,null,"x"]}"#)
    }
    private func shell(_ script: String, environment: [String: String] = [:], timeout: TimeInterval = patience) throws -> LeaseChild {
        try LeaseChild(.init(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script], environment: environment, machineID: "shell"), timeout: timeout)
    }
    @Test func ownedChildExchangesOneBoundedLineAndIsNeverReusedAfterAFailure() throws {
        let echo = try shell("while IFS= read -r line; do printf '%s\\n' \"$line\"; done")
        #expect(echo.identity.machine_id == "shell" && echo.identity.execution_uid == getuid() && echo.identity.process_id > 1)
        #expect(try echo.exchange(Data("one".utf8)) == Data("one".utf8))
        #expect(try echo.exchange(Data("two".utf8)) == Data("two".utf8))
        #expect(throws: AdmissionFailure.unavailable) { _ = try echo.exchange(Data("line\nbreak".utf8)) }
        #expect(throws: AdmissionFailure.unavailable) { _ = try echo.exchange(Data("after failure".utf8)) }
        echo.close(); echo.close()
        // The shell's own printf is line-buffered and would send these two lines as two writes;
        // the external one sends them as one, so both always arrive in the reply's own read.
        for (script, failure) in [("exit 0", AdmissionFailure.unavailable), ("IFS= read -r line; /usr/bin/printf 'one\\ntwo\\n'; exec sleep 2", .invalid),
                                  ("IFS= read -r line; head -c 70000 /dev/zero | tr '\\0' a; exec sleep 2", .limit)] {
            let child = try shell(script)
            #expect(throws: failure) { _ = try child.exchange(Data("x".utf8)) }
            #expect(throws: AdmissionFailure.unavailable) { _ = try child.exchange(Data("x".utf8)) }
        }
        let silent = try shell("exec sleep 30", timeout: 0.3)
        #expect(throws: AdmissionFailure.timeout) { _ = try silent.exchange(Data("x".utf8)) }
        #expect(throws: AdmissionFailure.unavailable) { _ = try shell("true").exchange(Data(count: LeaseChild.requestLimit)) }
        #expect(throws: AdmissionFailure.unavailable) {
            _ = try LeaseChild(.init(executable: URL(fileURLWithPath: "/nonexistent/backend"), arguments: [], environment: [:], machineID: "x"))
        }
    }
    @Test func aLineTheChildWritesLateIsRefusedBeforeTheNextRequest() throws {
        // Two marker files order the two sides, so no part of this depends on scheduling: the
        // child holds its second line until the first reply has been read, and the next
        // request is held until that second line is in the pipe.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-late-line-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let firstRead = root.appendingPathComponent("first-reply-read"), written = root.appendingPathComponent("late-line-written")
        let child = try shell("IFS= read -r line; printf 'one\\n'; until [ -e \"$FIRST_READ\" ]; do sleep 0.01; done; "
                              + "printf 'two\\n'; : > \"$LATE_WRITTEN\"; exec sleep 5",
                              environment: ["FIRST_READ": firstRead.path, "LATE_WRITTEN": written.path])
        #expect(try child.exchange(Data("x".utf8)) == Data("one".utf8))
        try Data().write(to: firstRead)
        let deadline = Date().addingTimeInterval(patience)
        while !FileManager.default.fileExists(atPath: written.path), Date() < deadline { usleep(10_000) }
        try #require(FileManager.default.fileExists(atPath: written.path))
        // The late line was never asked for. It is refused, it is not the answer to this
        // request, and the child is finished.
        #expect(throws: AdmissionFailure.invalid) { _ = try child.exchange(Data("y".utf8)) }
        #expect(throws: AdmissionFailure.unavailable) { _ = try child.exchange(Data("z".utf8)) }
    }
    @Test func productionLaunchIsFixedPinnedAndCarriesNoBorrowedEntitlement() throws {
        // The enrollment path may not pass through a link, so resolve the scratch root first.
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath()
            .appendingPathComponent("signalbox-admission-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("not the pinned backend".utf8).write(to: root.appendingPathComponent("scripts/simulator-lease.py"))
        let enrollment = root.appendingPathComponent("worker-enrollment.json")
        func enroll(_ object: [String: Any], mode: Int = 0o600) throws {
            try? FileManager.default.removeItem(at: enrollment)
            try JSONSerialization.data(withJSONObject: object).write(to: enrollment)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: enrollment.path)
        }
        let good: [String: Any] = ["machine_id": "FIXTURE-PHYSICAL-UUID", "execution_uid": Int(getuid()), "context": "worker-one-simulator-v1"]
        let pinned: (URL) throws -> String = { _ in AuthoritativeLeaseObserver.sourceHash }
        try enroll(good)
        let launch = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: pinned)
        #expect(launch.executable.path == "/usr/bin/python3" && launch.machineID == "FIXTURE-PHYSICAL-UUID")
        #expect(launch.arguments == ["-B", root.appendingPathComponent("scripts/simulator-lease.py").path, "worker-service", "--enrollment", enrollment.path])
        #expect(Set(launch.environment.keys) == ["PATH", "LC_ALL", "PYTHONDONTWRITEBYTECODE", "HOME"])
        // The actual digest of an unpinned script, a changed script and a missing one all refuse.
        #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment) }
        #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: { _ in throw AdmissionFailure.invalid }) }
        for (object, mode) in [(good, 0o644), (good.merging(["execution_uid": Int(getuid()) + 1]) { $1 }, 0o600),
                               (good.merging(["context": "studio-pool"]) { $1 }, 0o600), (good.merging(["machine_id": ""]) { $1 }, 0o600),
                               (["machine_id": "x"], 0o600), (good.merging(["padding": String(repeating: "x", count: 5000)]) { $1 }, 0o600)] {
            try enroll(object, mode: mode)
            #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: pinned) }
        }
        try FileManager.default.removeItem(at: enrollment)
        #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: pinned) }
        let real = root.appendingPathComponent("real.json")
        try JSONSerialization.data(withJSONObject: good).write(to: real)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: real.path)
        try FileManager.default.createSymbolicLink(at: enrollment, withDestinationURL: real)
        #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: pinned) }
        #expect(LeaseChild.enrollmentURL.path.hasSuffix("Library/Application Support/Signalbox/worker-enrollment.json"))
        // A child started with that environment sees none of the caller's lease entitlements. The caller holding them
        // is a shell of its own, never this test process: changing this process's environment races every other
        // suite's child start, which Foundation refuses with EFAULT when it reads the list mid-change (B-09).
        let entitled = launch.environment.merging(["BUILD_LEASE_FRONT_PID": "4242", "SIMULATOR_LEASE_SLOTS": "8",
                                                   "SIMULATOR_LEASE_SIMCTL": "/bin/echo"]) { $1 }
        let report = #"printf '%s|%s|%s|%s' "${BUILD_LEASE_FRONT_PID:-absent}" "${SIMULATOR_LEASE_SLOTS:-absent}" "${SIMULATOR_LEASE_SIMCTL:-absent}" "${LC_ALL:-absent}""#
        // The caller itself, started the way the lease child is, gets only what it was given: a variable this test
        // process holds does not reach it. The shell sets the first few names itself, and macOS sets __CF_* in every process.
        let shellOwn: Set<String> = ["_", "PWD", "OLDPWD", "SHLVL", "IFS", "PS1", "PS2", "PS4", "OPTIND", "PPID", "LINENO"]
        let held = ProcessInfo.processInfo.environment.keys.filter { key in
            entitled[key] == nil && !shellOwn.contains(key) && !key.hasPrefix("__CF")
                && key.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
        }.sorted().first
        let own = try #require(held, "this test process holds no variable of its own")
        let caller = try LeaseChild(.init(executable: URL(fileURLWithPath: "/bin/sh"), arguments: [
            "-c", "IFS= read -r line; mine=$(\(report)); child=$(/usr/bin/env -i \"$@\" /bin/sh -c \"$0\"); printf '%s|%s > %s\\n' \"${\(own)-none}\" \"$mine\" \"$child\"",
            report] + launch.environment.sorted { $0.key < $1.key }.map { $0.key + "=" + $0.value }, environment: entitled, machineID: "caller"),
            timeout: patience)
        #expect(try caller.exchange(Data("x".utf8)) == Data("none|4242|8|/bin/echo|C > absent|absent|absent|C".utf8))
    }
    /// S-43. Readiness and admission trust one reviewed script: the one installed on the MacBook. The script it
    /// replaced, and any other bytes, start neither the observation nor the backend.
    @Test func onlyTheReviewedInstalledScriptSuppliesReadinessAndAdmission() throws {
        let selected = "a19e721176e1e0c4debb037c98a14d9369e4a44dff88b51fe08a39136cdd1bce"
        let previous = "143ad3fa856239e62b35d3589c1df9f9ea5e1bd2c97062d07255192d40f7c088"
        #expect(AuthoritativeLeaseObserver.sourceHash == selected)
        #expect(AuthoritativeLeaseObserver.sourceRevision == "6067886dc4209f10345e5529ecc1978d992d3db8")
        // The enrollment path may not pass through a link, so resolve the scratch root first.
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath()
            .appendingPathComponent("signalbox-admission-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent("scripts/simulator-lease.py")
        try Data("# not the reviewed lease script\n".utf8).write(to: script)
        let enrollment = root.appendingPathComponent("worker-enrollment.json")
        try JSONSerialization.data(withJSONObject: ["machine_id": "FIXTURE-PHYSICAL-UUID", "execution_uid": Int(getuid()),
                                                   "context": "worker-one-simulator-v1"]).write(to: enrollment)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: enrollment.path)
        // The selected digest starts the backend; the replaced one, a one-character change and the real bytes here do not.
        let launch = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: { _ in selected })
        #expect(launch.arguments == ["-B", script.path, "worker-service", "--enrollment", enrollment.path])
        let near = String(selected.dropLast()) + (selected.hasSuffix("e") ? "f" : "e")
        for digest in [previous, near] {
            #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment, digest: { _ in digest }) }
        }
        #expect(throws: AdmissionFailure.unavailable) { _ = try LeaseChild.launch(toolRoot: root, enrollment: enrollment) }
        // Readiness refuses the same scripts before the producer is ever started, using the same pin.
        let machine = UUID(), session = UUID()
        for digest in [previous, near, nil] as [String?] {
            let observer = AuthoritativeLeaseObserver(root: root, machine: machine, session: session, probe: { _ in
                Issue.record("a script that is not the reviewed one was started"); throw ReadinessFailure.unavailable
            }, sourceDigest: digest.map { value in { _ in value } } ?? { root in
                SHA256.hash(data: try Data(contentsOf: root.appendingPathComponent("scripts/simulator-lease.py"))).map { String(format: "%02x", $0) }.joined()
            })
            #expect(throws: ReadinessFailure.unavailable) { _ = try observer.observe() }
        }
        let started = Recorder<UInt64>()
        let reviewed = AuthoritativeLeaseObserver(root: root, machine: machine, session: session, probe: { query in
            guard case .worker(let tools, _, _, let sequence) = query, tools == root else { throw ReadinessFailure.unavailable }
            started.add(sequence); throw ReadinessFailure.unavailable
        }, sourceDigest: { _ in selected })
        #expect(throws: ReadinessFailure.unavailable) { _ = try reviewed.observe() }
        #expect(started.all == [1])
    }
    @Test func nothingChangesTheEnvironmentOfTheProcessItRunsIn() throws {
        // Suites run side by side in one process, and a child start reads that process's environment as it stands, so
        // one test changing it can refuse another's start (B-09). The service has no reason to change its own either.
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let change = #"\b(set|unset|put)env\s*\("#
        var scanned: [String] = []
        for folder in ["Apps", "Services", "Tests"] {
            let root = repository.appendingPathComponent(folder)
            let files = try #require(FileManager.default.enumerator(atPath: root.path)).compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }
            for file in files {
                let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
                #expect(source.range(of: change, options: .regularExpression) == nil, "\(folder)/\(file) changes the process environment")
                scanned.append(folder + "/" + file)
            }
        }
        #expect(scanned.contains("Tests/WorkerTests/AdmissionTests.swift") && scanned.contains("Services/WorkerService/LeaseAdapter.swift"), "\(scanned)")
        // The pattern does find the calls it refuses.
        // Built from pieces, so that this file does not hold one.
        for call in ["set" + "env(\"X\", \"1\", 1)", "unset" + "env(\"X\")", "put" + "env (entry)"] {
            #expect(call.range(of: change, options: .regularExpression) != nil, "\(call)")
        }
    }

    // MARK: authenticated route, readiness and native output

    @Test @MainActor func pairedControllerRequestGetsACorrelatedReplyAndNothingElseIsAdmitted() async throws {
        let persistence = MemoryPairingPersistence(); let store = try PairingStore(persistence: persistence)
        try store.approve(token: store.propose(peer: PairingFixture.peer, binding: Data(repeating: 7, count: 64)).token)
        let transcript = try AdmissionFixture.transcript("competing"), step = transcript.exchanges[0].step
        let binding = AdmissionBinding(attempt: .init(run: .init(controller: PairingFixture.peer.identity, runID: step.attempt), partitionID: "unit-1", generation: 1),
            backendAttemptID: step.attempt, resource: .init(machine: AdmissionFixture.source.machine, poolKind: "simulator", localResourceID: step.udid.uuidString))
        let request = ControlFrame(version: .init(major: 1, minor: 2), requestID: UUID(), operation: .admissionRequest(.init(binding: binding, sequence: 1, action: .acquire(label: step.label))))
        let dialer = ControllerFixtureDialer()
        dialer.controlBytes = try ControlFrameCodec.encode(request) + ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 7)))
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
        let backend = try ReplayLeaseBackend(transcript)
        let service = AdmissionService(coordinator: .init(source: AdmissionFixture.source, generation: AdmissionFixture.generation, open: { backend }))
        // Until the composition supplies readiness and a channel, the answer is blocked and unsent.
        await #expect(throws: PairingFailure.closed) { try await service.handleControl(request) }
        #expect(backend.replayed == 0 && service.snapshot().records.isEmpty)
        service.blockers = { [] }; service.send = { try await connection.sendAdmission($0) }
        try await connection.reconnect(ControllerAddress(host: "fixture.invalid", port: 4433))
        var forwarded: [ControlFrame] = []
        try await service.route(try await connection.receiveControl()) { forwarded.append($0) }
        try await service.route(try await connection.receiveControl()) { forwarded.append($0) }
        #expect(forwarded.map(\.operation) == [.heartbeat(sequence: 7)])
        let frames = dialer.first().frames()
        #expect(frames.count == 1 && frames[0].version == .init(major: 1, minor: 2))
        guard case .admissionResponse(let reply) = frames[0].operation else { Issue.record("no admission reply"); return }
        #expect(reply.inReplyTo == request.requestID && reply.state == .waiting && reply.binding == binding && reply.source == AdmissionFixture.source)
        #expect(service.snapshot().waiting == 1 && backend.replayed == 1)
        // Core binds an admission request to the presented controller; an older minor has no admission meaning.
        let foreign = AdmissionBinding(attempt: .init(run: .init(controller: .init(machine: PairingFixture.peer.identity.machine, instanceID: PairingFixture.peer.identity.instanceID, epoch: 2), runID: UUID()), partitionID: "unit-1", generation: 1),
            backendAttemptID: UUID(), resource: binding.resource)
        let forged = try ControlFrameCodec.encode(.init(version: .init(major: 1, minor: 2), requestID: UUID(), operation: .admissionRequest(.init(binding: foreign, sequence: 1, action: .acquire(label: "x")))))
        #expect(throws: TrustRejection.controllerMismatch) { _ = try store.frame(forged, peer: PairingFixture.peer) }
        #expect(throws: FrameRejection.unsupportedMinor) { _ = try ControlFrameCodec.encode(.init(version: .init(major: 1, minor: 1), requestID: UUID(), operation: request.operation)) }
        await #expect(throws: PairingFailure.wrongOperation) { try await service.handleControl(.init(requestID: UUID(), operation: .heartbeat(sequence: 1))) }
        await #expect(throws: PairingFailure.wrongOperation) { try await service.handleControl(.init(version: .init(major: 1, minor: 1), requestID: UUID(), operation: request.operation)) }
        for refusedKind in [ControlOperation.drain, .pause] {
            #expect(throws: PairingFailure.wrongOperation) { _ = try store.frame(ControlFrameCodec.encode(.init(requestID: UUID(), operation: refusedKind)), peer: PairingFixture.peer) }
        }
        // The production composition blocks until readiness is known, before any backend is started.
        let production = AdmissionService.production(machine: AdmissionFixture.source.machine, holdService: { _ in true })
        let sent = Recorder<AdmissionResponse>(); production.send = { sent.add($0) }
        try await production.handleControl(request)
        #expect(sent.all.map(\.state) == [.blocked] && sent.all[0].diagnostics == ["Observation unknown"])
        // Readiness reasons gate admission; a busy simulator alone does not.
        let readiness = ReadinessService(collector: .init(host: FixtureHostReadinessObserver(value: ReadinessFixture.host(power: false)),
            leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 1, source: "fixture"))),
            clock: FixedMonotonicClock(nanoseconds: 1), source: ReadinessFixture.source, batteryAllowed: false, saveBattery: { _ in })
        #expect(readiness.admissionBlockers() == ["Observation unknown"])
        readiness.policy = ReadinessFixture.policy
        await readiness.sample(publish: false)
        #expect(readiness.admissionBlockers() == ["Connect external power"])
        #expect(NativeHostReadinessObserver().observe().capabilities.map { $0.protocolVersion == .init(major: 1, minor: 2) } != false)
    }
    @Test(.mainThreadTurn) @MainActor func waitAndCountLabelsCoverEveryLocaleAndFixturesRenderAndExport() throws {
        let labels = ["Simulator admission", "Simulators reserved", "Requests waiting", "Current reservations unknown", "Controller request", "Local request",
                      "Queue order", "Queue position", "Reservation ticket", "No reservations", "Fixture — recorded backend replay"] + AdmissionState.allCases.map(\.label)
        #expect(Set(labels).count == 19)
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label) }
            }
            for name in AdmissionFixture.names {
                let data = try NativeAdmissionCapture.png(replay: AdmissionFixture.replay(name, steps: name == "competing" ? 6 : nil), language: language, dark: language == "ja")
                let image = try #require(NSBitmapImageRep(data: data))
                #expect(image.pixelsWide == 880 && image.pixelsHigh > 200)
            }
        }
        // A fenced backend and an empty journal each have their own visible wording.
        var unknown = try AdmissionFixture.replay("competing").snapshot; unknown.current = false
        let image = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AdmissionView(snapshot: unknown).frame(width: 440))))
        #expect(image.pixelsHigh > 200)
        #expect(try WorkerOptions.parse(["--admission-fixture", "competing"]).admissionFixture == "competing")
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--admission-fixture", "live"]) }
        try WorkerOptions.parse(["--admission-fixture", "unknown", "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--admission-fixture", "cancelled", "--capture", "/dev/null"]).export()
    }
}
