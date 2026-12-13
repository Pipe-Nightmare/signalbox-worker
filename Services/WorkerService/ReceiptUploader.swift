import Foundation
import SignalboxCore

// Sends one collected receipt and its evidence to the paired Studio, and remembers what became of it.
//
// A receipt is known by the hash of its own bytes. Sending the same one again asks the Studio what it
// already holds and sends only the rest, so a repeat changes nothing and an interrupted upload carries on
// where it stopped. An attempt is reported once: a second, different receipt for it is refused and the first
// is kept, so a failure is never replaced by a later reading. Nothing here removes, moves or rewrites
// evidence, whatever the transport does.
//
// With a ledger (the owner of attempt authority and of the recovery journal) two more things hold. A receipt
// from an attempt that lost its authority is withheld: it is never offered to the Studio as that attempt's
// result, and its evidence stays on this Mac. And the outbox outlives the service: what was waiting when the
// service stopped is tried again from the receipt's own kept bytes, without collecting anything again.
//
// What the Studio says about the whole gate is repeated here and never worked out here.

/// What only the Studio can say. A Worker's own partition can assert its observed tests and nothing more.
struct AggregateStanding: Codable, Equatable, Sendable {
    enum State: String, Codable, Sendable, CaseIterable {
        case unknown, pending, reached, notReached
        /// A status this Worker does not know reads as unknown, never as the nearest one it does.
        init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }
    var gate = State.unknown
    var landing = State.unknown
    var acceptance = State.unknown

    static let gateLabels = ["Gate status unknown", "Gate pending", "Gate passed", "Gate not passed"]
    static let landingLabels = ["Landing status unknown", "Landing pending", "Landed", "Not landed"]
    static let acceptanceLabels = ["Acceptance status unknown", "Acceptance pending", "Accepted", "Not accepted"]
    private static func label(_ state: State, _ labels: [String]) -> String { labels[State.allCases.firstIndex(of: state) ?? 0] }
    var gateLabel: String { Self.label(gate, Self.gateLabels) }
    var landingLabel: String { Self.label(landing, Self.landingLabels) }
    var acceptanceLabel: String { Self.label(acceptance, Self.acceptanceLabels) }
}

/// What the Studio already holds of one receipt.
struct ReceiptHolding: Equatable, Sendable {
    /// The hash of every item it holds whole.
    var items: Set<String> = []
    /// It has checked the whole receipt and keeps it.
    var committed = false
    var standing = AggregateStanding()
}

/// One bounded piece of one item, named by the item's hash.
struct ReceiptChunk: Equatable, Sendable {
    let reference: String
    let item: String
    let offset: Int
    let bytes: Data
    let last: Bool
}

enum ReceiptAnswer: Equatable, Sendable {
    case held(AggregateStanding)
    /// The Studio's own code for why it will not keep this receipt.
    case refused(String)
}

/// The way to the paired Studio's receipt endpoint. Every call may fail; none may be assumed to have arrived.
protocol ReceiptTransport: Sendable {
    func deliver(_ receipt: EvidenceReceipt, reference: String, header: Data, evidenceRoot: URL,
                 limits: EvidenceLimits, report: inout UploadReport) throws -> ReceiptAnswer
}

/// The original item-by-hash fixture protocol. Core transports two ordered streams instead.
protocol ItemReceiptTransport: ReceiptTransport {
    /// Offers a receipt by its reference and bytes, and learns what the Studio already holds of it.
    func open(reference: String, header: Data) throws -> ReceiptHolding
    func send(_ chunk: ReceiptChunk) throws
    /// Asks the Studio to check everything it was sent against the receipt and keep it.
    func commit(reference: String) throws -> ReceiptAnswer
}

extension ItemReceiptTransport {
    func deliver(_ receipt: EvidenceReceipt, reference: String, header: Data, evidenceRoot: URL,
                 limits: EvidenceLimits, report: inout UploadReport) throws -> ReceiptAnswer {
        let holding = try open(reference: reference, header: header)
        if !holding.committed {
            var held = holding.items
            // Items with the same bytes are one item to the Studio.
            for item in receipt.items where held.insert(item.sha256).inserted {
                guard let name = receipt.location, let evidence = AttemptEvidence(root: evidenceRoot, name: name) else { throw EvidenceFailure.path }
                try evidence.read(item, limits: limits) { offset, bytes, last in
                    try send(.init(reference: reference, item: item.sha256, offset: offset, bytes: bytes, last: last))
                    report.bytesSent += bytes.count
                }
                report.itemsSent += 1
            }
        }
        return try holding.committed ? .held(holding.standing) : commit(reference: reference)
    }
}

enum UploadStage: String, Codable, Sendable, CaseIterable {
    case notSent, sending, held, interrupted, refused
    /// Never offered: its attempt was no longer current when it ended, so it cannot count toward a gate.
    case withheld
    var label: String {
        switch self {
        case .notSent: "Receipt not sent"
        case .sending: "Sending receipt"
        case .held: "Studio holds the receipt"
        case .interrupted: "Upload interrupted — evidence kept on this Mac"
        case .refused: "Receipt refused"
        case .withheld: "Receipt withheld — attempt no longer current"
        }
    }
}

/// Why a receipt was not sent or not kept, when the reason is this Worker's own.
enum UploadRefusal: String, Sendable, CaseIterable {
    /// The receipt is larger than one receipt may be.
    case headerTooLarge
    /// A different receipt for this attempt was already given to this uploader. That one is kept.
    case attemptAlreadyReported
    /// The evidence no longer matches what was collected, so it is not sent as that receipt.
    case evidenceChanged
    /// The attempt is not one this Worker finished, so nothing vouches for the receipt.
    case attemptUnknown
    /// The receipt's own kept bytes are gone or changed, so it cannot be offered again.
    case receiptLost
}

/// One receipt's way to the Studio, as a person may read it.
struct UploadReport: Codable, Equatable, Sendable {
    var stage = UploadStage.notSent
    var reference: String?
    var attempt: AttemptIdentity?
    /// Items and bytes sent by the latest try. Zero when the Studio already held everything.
    var itemsSent = 0
    var bytesSent = 0
    /// This Worker's own refusal, or the Studio's code.
    var refusal: String?
    /// The Studio's latest word on the whole gate. Unknown until it gives one.
    var standing = AggregateStanding()
}

/// One serial owner of uploads for this machine and user.
final class ReceiptUploader: @unchecked Sendable {
    private let transport: any ReceiptTransport
    private let evidenceRoot: URL
    private let limits: EvidenceLimits
    private let lock = NSLock()
    private let sending = NSLock()
    private var entries: [UploadReport] = []
    private let ledger: (any ReceiptLedger)?

    /// With a `ledger` the outbox starts as that ledger kept it, and every change is kept there.
    init(transport: any ReceiptTransport, evidenceRoot: URL, limits: EvidenceLimits = EvidenceLimits(), ledger: (any ReceiptLedger)? = nil) {
        self.transport = transport; self.evidenceRoot = evidenceRoot; self.limits = limits; self.ledger = ledger
        entries = ledger?.keptReceipts ?? []
    }

    /// Every receipt this owner was given and took, oldest first. An entry is updated by a later try for the
    /// same receipt and is never removed.
    var outbox: [UploadReport] { lock.lock(); defer { lock.unlock() }; return entries }

    private func record(_ report: UploadReport, header: Data? = nil) {
        lock.lock()
        if let index = entries.firstIndex(where: { $0.reference == report.reference }) { entries[index] = report } else { entries.append(report) }
        lock.unlock()
        ledger?.keep(report, header: header)
    }

    /// Tries again every kept receipt the Studio is not known to hold, from the receipt's own kept bytes.
    /// For a service that has just started: nothing is collected again and no attempt is run again.
    @discardableResult func resume(afterEach: (UploadReport) -> Void = { _ in }) -> [UploadReport] {
        outbox.filter { [.notSent, .sending, .interrupted].contains($0.stage) }.map { entry in
            guard let reference = entry.reference, let header = ledger?.keptHeader(reference), EvidenceReceipt.reference(header) == reference,
                  let receipt = try? JSONDecoder().decode(EvidenceReceipt.self, from: header), (try? receipt.header()) == header else {
                var lost = entry
                lost.stage = .refused; lost.refusal = UploadRefusal.receiptLost.rawValue
                record(lost)
                afterEach(lost)
                return lost
            }
            let report = upload(receipt)
            afterEach(report)
            return report
        }
    }

    /// Sends what the Studio does not yet hold and asks it to keep the receipt. Blocks for the whole upload.
    @discardableResult func upload(_ receipt: EvidenceReceipt) -> UploadReport {
        sending.lock(); defer { sending.unlock() }
        var report = UploadReport(attempt: receipt.attempt)
        let header = (try? receipt.header()) ?? Data()
        let reference = EvidenceReceipt.reference(header)
        report.reference = reference
        lock.lock()
        let other = entries.contains { $0.attempt == receipt.attempt && $0.reference != reference }
        let earlier = entries.first { $0.reference == reference }
        lock.unlock()
        // One receipt per attempt. Whatever was reported first stays, a failure above all.
        guard !other else {
            report.stage = .refused; report.refusal = UploadRefusal.attemptAlreadyReported.rawValue
            return report
        }
        guard !header.isEmpty, header.count <= limits.headerBytes else {
            report.stage = .refused; report.refusal = UploadRefusal.headerTooLarge.rawValue
            record(report)
            return report
        }
        // An attempt that lost its authority has no result to offer, whatever it went on to observe.
        if let ledger {
            let standing = ledger.standing(of: receipt.attempt)
            if standing != .completed {
                report.stage = .withheld
                if case .fenced(let reason) = standing { report.refusal = reason.rawValue } else { report.refusal = UploadRefusal.attemptUnknown.rawValue }
                record(report, header: header)
                return report
            }
        }
        report.standing = earlier?.standing ?? AggregateStanding()
        report.stage = .sending
        record(report, header: header)
        do {
            let answer = try transport.deliver(receipt, reference: reference, header: header,
                                               evidenceRoot: evidenceRoot, limits: limits, report: &report)
            switch answer {
            case .held(let standing): report.stage = .held; report.standing = standing
            case .refused(let code): report.stage = .refused; report.refusal = code
            }
        } catch is EvidenceFailure {
            report.stage = .refused; report.refusal = UploadRefusal.evidenceChanged.rawValue
        } catch {
            // Nothing is known to have arrived. The evidence is where it was and the next try asks again.
            // A receipt the Studio once said it holds is still held.
            report.stage = earlier?.stage == .held ? .held : .interrupted
        }
        record(report)
        return report
    }
}
