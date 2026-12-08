import Foundation
import SignalboxCore

/// A labelled transcript recorded from the pinned backend (tools/record-admission-fixtures.py).
/// It answers only the exact recorded request, in order; anything else is unavailable.
final class ReplayLeaseBackend: LeaseBackend, @unchecked Sendable {
    struct Transcript: Decodable, Sendable {
        struct Backend: Codable, Equatable, Sendable { let revision: String; let sha256: String; let api_version: Int }
        struct Step: Decodable, Sendable { let origin: String; let attempt: UUID; let action: String; let udid: UUID; let label: String }
        struct Exchange: Decodable, Sendable {
            let note: String; let step: Step
            let request: [String: String]; let response: JSONValue
        }
        let fixture: String; let label: String; let backend: Backend
        let identity: LeaseBackendIdentity; let exchanges: [Exchange]
    }
    let identity: LeaseBackendIdentity
    private let exchanges: [Transcript.Exchange]
    private let lock = NSLock()
    private var next = 0
    private var failed = false
    init(_ transcript: Transcript) throws {
        guard transcript.backend.sha256 == AuthoritativeLeaseObserver.sourceHash,
              transcript.backend.revision == AuthoritativeLeaseObserver.sourceRevision,
              transcript.backend.api_version == 1 else { throw AdmissionFailure.unavailable }
        identity = transcript.identity; exchanges = transcript.exchanges
    }
    var replayed: Int { lock.lock(); defer { lock.unlock() }; return next }
    func exchange(_ line: Data) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !failed, next < exchanges.count, line.count < LeaseChild.requestLimit,
              let sent = try? JSONSerialization.jsonObject(with: line) as? [String: String],
              sent == exchanges[next].request else { failed = true; throw AdmissionFailure.unavailable }
        defer { next += 1 }
        return try JSONEncoder().encode(exchanges[next].response)
    }
    func close() { lock.lock(); failed = true; lock.unlock() }
}

/// Recorded backend JSON kept verbatim, so a replayed reply is the bytes' own meaning.
indirect enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), object([String: JSONValue]), array([JSONValue]), null
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let item = try? value.decode(Bool.self) { self = .bool(item) }
        else if let item = try? value.decode(Double.self) { self = .number(item) }
        else if let item = try? value.decode(String.self) { self = .string(item) }
        else if let item = try? value.decode([JSONValue].self) { self = .array(item) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let item): try value.encode(item)
        case .number(let item):
            if let whole = Int64(exactly: item) { try value.encode(whole) } else { try value.encode(item) }
        case .bool(let item): try value.encode(item)
        case .object(let item): try value.encode(item)
        case .array(let item): try value.encode(item)
        case .null: try value.encodeNil()
        }
    }
}

/// Labelled replays of recorded backend transcripts through the real coordinator. They
/// enroll nothing, reserve nothing on this Mac and prove no host or execution acceptance.
enum AdmissionFixture {
    enum Invalid: Error { case missing, step }
    static let names = ["competing", "unknown", "cancelled"]
    static let source = SourceIdentity(machine: .init(installationID: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!), localSourceID: "worker-admission-fixture")
    static let generation = UUID(uuidString: "00000000-0000-0000-0000-000000000015")!
    static let controller = ControllerIdentity(machine: .init(installationID: UUID(uuidString: "00000000-0000-0000-0000-000000000006")!),
                                               instanceID: UUID(uuidString: "00000000-0000-0000-0000-000000000016")!, epoch: 1)
    struct Exchange: Codable, Equatable, Sendable {
        let note: String
        let origin: AdmissionOrigin
        let response: AdmissionResponse
    }
    struct Replay: Codable, Equatable, Sendable {
        let fixture: String
        let label: String
        let backend: ReplayLeaseBackend.Transcript.Backend
        var executionEnabled = false
        let exchanges: [Exchange]
        let backendExchanges: Int
        let reserved: Int
        let waiting: Int
        /// The most reservations any step reported at once.
        let mostReservedAtOnce: Int
        let snapshot: AdmissionSnapshot
    }
    static func transcript(_ name: String, bundle: Bundle = .main) throws -> ReplayLeaseBackend.Transcript {
        guard names.contains(name), let url = bundle.url(forResource: "admission-" + name, withExtension: "json") else { throw Invalid.missing }
        return try JSONDecoder().decode(ReplayLeaseBackend.Transcript.self, from: Data(contentsOf: url))
    }
    static func identifier(_ prefix: UInt64, _ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llX", prefix + UInt64(value)))!
    }
    static func binding(_ step: ReplayLeaseBackend.Transcript.Step) -> AdmissionBinding {
        .init(attempt: .init(run: .init(controller: controller, runID: step.attempt), partitionID: step.origin + "-partition", generation: 1),
              backendAttemptID: step.attempt,
              resource: .init(machine: source.machine, poolKind: "simulator", localResourceID: step.udid.uuidString))
    }
    /// Replays the first `steps` recorded exchanges (all by default) and returns the live
    /// coordinator and backend so a caller can keep asking beyond the recording.
    static func run(_ transcript: ReplayLeaseBackend.Transcript, steps: Int? = nil,
                    holdService: @escaping @Sendable (String?) -> Bool = { _ in true }) throws -> (Replay, AdmissionCoordinator, ReplayLeaseBackend) {
        let backend = try ReplayLeaseBackend(transcript)
        let tickets = Counter()
        let coordinator = AdmissionCoordinator(source: source, generation: generation, open: { backend },
            holdService: holdService, makeTicket: { identifier(0x71C0_0000, tickets.next()) })
        var sequences: [UUID: UInt64] = [:], held: [UUID: UUID] = [:], exchanges: [Exchange] = [], most = 0
        for (index, exchange) in transcript.exchanges.prefix(steps ?? transcript.exchanges.count).enumerated() {
            let step = exchange.step
            guard let origin = AdmissionOrigin(rawValue: step.origin) else { throw Invalid.step }
            let action: AdmissionAction
            switch (step.action, held[step.attempt]) {
            case ("acquire", _): action = .acquire(label: step.label)
            case ("poll", let ticket?): action = .poll(ticket: ticket)
            case ("cancel", let ticket?): action = .cancelReservation(ticket: ticket)
            case ("release", let ticket?): action = .release(ticket: ticket)
            default: throw Invalid.step
            }
            sequences[step.attempt, default: 0] += 1
            let response = coordinator.handle(.init(binding: binding(step), sequence: sequences[step.attempt]!, action: action),
                                              requestID: identifier(0x4E00_0000, index + 1), origin: origin)
            if let ticket = response.ticket { held[step.attempt] = ticket }
            exchanges.append(.init(note: exchange.note, origin: origin, response: response))
            most = max(most, coordinator.snapshot().reserved)
        }
        let snapshot = coordinator.snapshot()
        return (.init(fixture: transcript.fixture, label: transcript.label, backend: transcript.backend, exchanges: exchanges,
                      backendExchanges: backend.replayed, reserved: snapshot.reserved, waiting: snapshot.waiting,
                      mostReservedAtOnce: most, snapshot: snapshot), coordinator, backend)
    }
    static func replay(_ name: String, steps: Int? = nil, bundle: Bundle = .main) throws -> Replay {
        try run(transcript(name, bundle: bundle), steps: steps).0
    }
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock(); private var value = 0
        func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
    }
}
