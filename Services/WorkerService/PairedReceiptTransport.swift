import CryptoKit
import Foundation
import SignalboxCore

/// Journal the accepted order, original key and stable transfer ID with the local receipt.
/// Rebuilding the offer from these and the same content gives the same canonical frame.
struct PairedReceiptContext: Codable, Equatable, Sendable {
    let order: UnitOrder
    let orderID: UUID
    let pin: PublicKeyFingerprint
    var transferID = UUID()
}

/// Core 1.6's raw stream uses the verifier's SBXR0001 representation. Hash once before
/// offering, then replay with bounded storage. File reads verify the collected hashes.
struct NativeResultStream {
    let evidence: AttemptEvidence
    let items: [EvidenceItem]
    let limits: EvidenceLimits

    func raw(_ emit: (Data) throws -> Void) throws {
        let files = items.filter { $0.kind == .rawResult }.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }
        guard !files.isEmpty else { throw EvidenceFailure.path }
        var buffer = Data("SBXR0001".utf8)
        func add(_ data: Data) throws {
            buffer.append(data)
            while buffer.count >= ProductTransfer.maximumChunkBytes {
                try emit(Data(buffer.prefix(ProductTransfer.maximumChunkBytes)))
                buffer.removeFirst(ProductTransfer.maximumChunkBytes)
            }
        }
        for file in files {
            let prefix = "test.xcresult/"
            let name = file.path.dropFirst(prefix.count)
            let parts = name.split(separator: "/", omittingEmptySubsequences: false)
            guard file.path.hasPrefix(prefix), name.utf8.count <= 1024, parts.count <= 16,
                  parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.utf8.count <= 255 }),
                  name.utf8.allSatisfy({ (32...126).contains($0) && $0 != 58 && $0 != 92 })
            else { throw EvidenceFailure.path }
            try add(withUnsafeBytes(of: UInt16(name.utf8.count).bigEndian) { Data($0) })
            try add(withUnsafeBytes(of: UInt64(file.bytes).bigEndian) { Data($0) })
            try add(Data(name.utf8))
            try evidence.read(file, limits: limits) { _, bytes, _ in try add(bytes) }
        }
        if !buffer.isEmpty { try emit(buffer) }
    }
}

/// The serial uploader runs on its own Dispatch queue. A single authenticated
/// control reader routes replies here while heartbeats and fencing stay live.
final class PairedReceiptTransport: ReceiptTransport, @unchecked Sendable {
    /// Its own refusal of a receipt it will not offer as evidence (B-28 tells the controller the attempt ended).
    static let unverified = "unverifiedEvidence"
    private let control: any ControllerByteStream
    private let bulk: any ControllerByteStream
    private let peer: PresentedController
    private let store: PairingStore
    private let paired: PairedAuthority
    private let worker: MachineIdentity
    private let supervisor: AuthoritySupervisor
    private let condition = NSCondition()
    private var closed = false
    private var awaiting = false
    private var written = false
    private var reply: ControlFrame?

    init(control: any ControllerByteStream, bulk: any ControllerByteStream, peer: PresentedController,
         store: PairingStore, paired: PairedAuthority, worker: MachineIdentity, supervisor: AuthoritySupervisor) {
        self.control = control
        self.bulk = bulk
        self.peer = peer
        self.store = store
        self.paired = paired
        self.worker = worker
        self.supervisor = supervisor
    }

    func cancel() {
        condition.withLock { closed = true; condition.signal() }
    }

    func receive(_ frame: ControlFrame) throws {
        try condition.withLock {
            guard !closed, awaiting, reply == nil else { throw PairingFailure.wrongOperation }
            reply = frame
            condition.signal()
        }
    }

    private func check(_ attempt: AttemptIdentity) throws {
        try store.authorize(peer)
        let snapshot = supervisor.snapshot
        guard supervisor.journalState == .current, supervisor.standing(of: attempt) == .completed,
              snapshot.controller == paired.controller, attempt.run.controller == paired.controller,
              !snapshot.attempts.contains(where: {
                  let other = $0.assignment.identity
                  return other.run == attempt.run && other.partitionID == attempt.partitionID &&
                      other.generation > attempt.generation
              }) else { throw EvidenceRejection.fenced }
    }

    private func request(_ data: Data, on stream: any ControllerByteStream, attempt: AttemptIdentity) throws -> ControlFrame {
        try check(attempt)
        condition.lock()
        defer { awaiting = false; condition.unlock() }
        guard !closed else { throw PairingFailure.closed }
        awaiting = true
        written = false
        reply = nil
        Task {
            do {
                try check(attempt)
                try await stream.write(data)
                condition.withLock { written = true; condition.signal() }
            } catch { cancel() }
        }
        let deadline = Date().addingTimeInterval(30)
        while !closed && (!written || reply == nil) {
            if !condition.wait(until: deadline) { closed = true }
        }
        guard !closed, let reply else { throw PairingFailure.closed }
        try check(attempt)
        return reply
    }

    /// Tells the controller that an ordered attempt ended before any test ran, and why (B-24, Core B-04). It goes on
    /// the control lane once, in place of evidence, and nothing answers it. A detail Core would not carry is left out.
    func refuse(_ report: AttemptRefusalReport) throws {
        try store.authorize(peer)
        guard !condition.withLock({ closed }), report.attempt.run.controller == paired.controller,
              supervisor.standing(of: report.attempt) == .completed else { throw EvidenceRejection.fenced }
        func frame(_ value: AttemptRefusalReport) throws -> Data {
            try ControlFrameCodec.encode(.init(version: .init(minor: 7), requestID: UUID(), operation: .attemptRefused(value)))
        }
        let data = try (try? frame(report)) ?? frame(.init(orderID: report.orderID, attempt: report.attempt,
            refusal: report.refusal, adapterRefusal: report.adapterRefusal, cleanupConfirmed: report.cleanupConfirmed))
        let stream = control
        Task { try? await stream.write(data) }
    }

    func deliver(_ receipt: EvidenceReceipt, reference: String, header: Data, evidenceRoot: URL,
                 limits: EvidenceLimits, report: inout UploadReport) throws -> ReceiptAnswer {
        guard let context = receipt.paired, context.pin == peer.fingerprint,
              let entry = supervisor.journaled.first(where: { $0.identity == receipt.attempt }),
              entry.binding == context.order.binding, entry.orderID == context.orderID,
              entry.owner == receipt.result.owner, entry.manifestDigest == receipt.manifestDigest.sha256,
              supervisor.keptHeader(reference) == header,
              receipt.complete, receipt.cleanupConfirmed, receipt.observation != .unableToVerify,
              receipt.doubts.isEmpty, !receipt.result.tests.isEmpty,
              (receipt.observation == .testsFailed) == !receipt.failed.isEmpty,
              let name = receipt.location, name == entry.binding.backendAttemptID.uuidString.lowercased(),
              let evidence = AttemptEvidence(root: evidenceRoot, name: name),
              let log = receipt.items.first(where: { $0.path == "test.log" && $0.kind == .log })
        else { return .refused(Self.unverified) }
        try check(receipt.attempt)
        let source = NativeResultStream(evidence: evidence, items: receipt.items, limits: limits)
        var hash = SHA256(), size: UInt64 = 0
        try source.raw { bytes in
            size += UInt64(bytes.count)
            guard size <= 4 << 30 else { throw EvidenceFailure.changed }
            hash.update(data: bytes)
        }
        let raw = EvidenceStream(path: "test.xcresult", byteCount: size,
                                 digest: try ArtifactDigest(sha256: EvidenceDigest.hex(hash.finalize())))
        let retained = EvidenceStream(path: log.path, byteCount: UInt64(log.bytes),
                                      digest: try ArtifactDigest(sha256: log.sha256))
        let offer = EvidenceOffer(orderID: context.orderID, receipt: receipt.result, result: raw, log: retained)
        let frame = try ControlFrameCodec.encode(.init(version: .init(minor: 6), requestID: context.transferID,
                                                        operation: .evidenceOffer(offer)))
        var exchange = try EvidenceExchange(request: frame, orderID: context.orderID, order: context.order,
                                            environment: receipt.environment)
        let session = ProductSession(controller: paired.controller, presentationID: paired.presentationID, worker: worker)
        func confirm(_ response: ControlFrame) throws {
            _ = try exchange.confirm(ControlFrameCodec.encode(response), paired: paired, worker: worker,
                                     approval: .approved(store.pin()), peer: peer)
        }

        do {
            let initial = try request(frame, on: control, attempt: receipt.attempt)
            guard case .evidenceAcknowledgement(let checkpoint) = initial.operation,
                  checkpoint.offset <= exchange.totalBytes else { throw EvidenceRejection.mismatch }
            if checkpoint.offset == 0 { try confirm(initial) }

            // Replay through the Studio's claimed position locally. No byte leaves
            // before Core has verified the exact offer, session and prefix there.
            func send(_ data: Data, path: String) throws {
                let skip = exchange.offset < checkpoint.offset
                    ? min(data.count, Int(checkpoint.offset - exchange.offset)) : 0
                if skip > 0 {
                    try exchange.append(path: path, at: exchange.offset, bytes: Data(data.prefix(skip)), session: session)
                    if exchange.offset == checkpoint.offset { try confirm(initial) }
                }
                let remaining = Data(data.dropFirst(skip))
                guard !remaining.isEmpty else { return }
                try exchange.append(path: path, at: exchange.offset, bytes: remaining, session: session)
                let count = withUnsafeBytes(of: UInt32(remaining.count).bigEndian) { Data($0) }
                try confirm(request(count + remaining, on: bulk, attempt: receipt.attempt))
                report.bytesSent += remaining.count
            }
            try source.raw { try send($0, path: raw.path) }
            if checkpoint.offset < size { report.itemsSent += 1 }
            try evidence.read(log, limits: limits) { _, bytes, _ in try send(bytes, path: log.path) }
            if checkpoint.offset < exchange.totalBytes { report.itemsSent += 1 }
            guard exchange.offset == exchange.totalBytes else { throw EvidenceRejection.mismatch }
            try check(receipt.attempt)
            return .held(AggregateStanding())
        } catch {
            cancel()
            control.close()
            bulk.close()
            throw error
        }
    }
}
