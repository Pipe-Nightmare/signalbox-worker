import Foundation
import Darwin
import CryptoKit
import SignalboxCore

// Gathers what one finished attempt left behind into a receipt the Studio can check for itself.
//
// The receipt names the attempt (controller and its epoch, run, partition, generation), the work that was
// admitted (candidate, plan, configuration, manifest and provenance hashes, environment), what was expected
// to run and what the adapter says ran, and lists every piece of evidence in the attempt's own directory with
// its size and hash. The adapter's Core receipt is carried word for word. Nothing is parsed again here: the
// result extraction belongs to the verifier's adapter, and the Studio validates the raw bundle itself.
//
// Collection is complete or it says exactly why it is not. A gap never leaves a pass standing, and never
// turns a failure into anything else. Evidence is read only beneath the approved evidence root, by name,
// through file calls: this file starts no process, and a file name is never anything but a name.
//
// A receipt is this Worker's observation of one partition. It is never a gate, a landing or an acceptance.

/// The bounds on what one attempt's evidence may be and on what of it travels.
struct EvidenceLimits: Equatable, Sendable {
    /// Files and bytes one raw result bundle may hold.
    var rawResultEntries = 20_000
    var rawResultBytes = 4 << 30
    /// One adapter record. The adapter bounds its own extraction at 32 MiB.
    var recordBytes = 32 << 20
    /// The adapter keeps at most 16 MiB of log, so a longer file is not its log.
    var logSourceBytes = 16 << 20
    /// How much of one log goes to the Studio, and how much of that is its beginning.
    var logKeptBytes = 256 << 10
    var logHeadBytes = 64 << 10
    /// The receipt itself, and one piece of evidence in transit.
    var headerBytes = 4 << 20
    var chunkBytes = 65_536
}

enum EvidenceDigest {
    static func hex(_ digest: SHA256.Digest) -> String { digest.map { String(format: "%02x", $0) }.joined() }
    static func hex(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
}

enum EvidenceKind: String, Codable, Sendable { case rawResult, log, record }

/// One file of an attempt's evidence, by its path inside the attempt's own directory.
struct EvidenceItem: Codable, Equatable, Sendable {
    let path: String
    let kind: EvidenceKind
    /// What is sent: the whole file, or for a log longer than its bound its beginning and end around a marker.
    let bytes: Int
    let sha256: String
    /// The file as it lies on the Worker.
    let sourceBytes: Int
    let sourceSHA256: String
    var cut: Bool { sha256 != sourceSHA256 }
}

/// A reason collection is not complete. Each one is a fact about the evidence, never a guess at a verdict.
enum EvidenceGap: String, Codable, Sendable, CaseIterable {
    /// The result is not in this attempt's own directory beneath the evidence root, so nothing was read.
    case location
    case rawResultMissing, rawResultEmpty, rawResultTooLarge
    case logMissing, logOverBound
    case recordMissing, recordTooLarge
    /// A link, a special file, a file with a second name, an unknown directory, or a file that could not be
    /// read whole as it stood. It was not followed and is not in the receipt.
    case unsafeEntry
    /// The adapter's extraction found no result, or could not read the one it found.
    case extractionMissing, extractionUnparseable
}

enum EvidenceFailure: Error, Equatable { case path, changed }

/// One attempt's own directory beneath the approved evidence root, and the only way evidence is read.
struct AttemptEvidence: Sendable {
    static let required = ["invocation.json", "selection.json"]
    let directory: String

    /// Nil unless `name` is one lower-case reservation identifier and a real, private directory of this
    /// user lies exactly there, with no link anywhere on the way.
    init?(root: URL, name: String) {
        guard UUID(uuidString: name)?.uuidString.lowercased() == name, ArtifactTree.canonical(root.path) == root.path else { return nil }
        let path = root.path + "/" + name
        guard ArtifactTree.canonical(path) == path, ArtifactTree.isOwnedDirectory(path) else { return nil }
        directory = path
    }

    /// The full path of a relative one, only when it stays inside this directory and crosses no link.
    func resolve(_ relative: String) throws -> String {
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !relative.isEmpty, !relative.utf8.contains(0), parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw EvidenceFailure.path }
        let full = directory + "/" + relative
        guard ArtifactTree.canonical(full) == full else { throw EvidenceFailure.path }
        return full
    }

    /// What of a log is sent: all of it, or its beginning and its end around one marker line.
    static func bounded(_ log: Data, limits: EvidenceLimits) -> Data {
        guard log.count > limits.logKeptBytes else { return log }
        let head = min(limits.logHeadBytes, limits.logKeptBytes / 2), tail = max(0, limits.logKeptBytes - head - 128)
        let marker = "\n[signalbox-worker: \(log.count - head - tail) bytes left out here; the whole log stays on the Worker]\n"
        return log.prefix(head) + Data(marker.utf8) + log.suffix(tail)
    }

    /// Hands one item's bytes to `body` in order, in pieces of at most one chunk, each with its offset and
    /// whether it is the last. It fails, before the last piece is handed over, unless the bytes are exactly
    /// what the receipt says. An empty item is one empty piece.
    func read(_ item: EvidenceItem, limits: EvidenceLimits, _ body: (Int, Data, Bool) throws -> Void) throws {
        let path = try resolve(item.path)
        if item.kind == .log {
            guard let whole = try? ArtifactTree.bytes(path, limit: limits.logSourceBytes), whole.count == item.sourceBytes,
                  EvidenceDigest.hex(whole) == item.sourceSHA256 else { throw EvidenceFailure.changed }
            let kept = Self.bounded(whole, limits: limits)
            guard kept.count == item.bytes, EvidenceDigest.hex(kept) == item.sha256 else { throw EvidenceFailure.changed }
            var offset = 0
            repeat {
                let piece = Data(kept.dropFirst(offset).prefix(limits.chunkBytes))
                offset += piece.count
                try body(offset - piece.count, piece, offset == kept.count)
            } while offset < kept.count
            return
        }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw EvidenceFailure.changed }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1, Int(info.st_size) == item.bytes
        else { throw EvidenceFailure.changed }
        var hasher = SHA256(), offset = 0
        var buffer = [UInt8](repeating: 0, count: max(1, limits.chunkBytes))
        repeat {
            let count = Darwin.read(descriptor, &buffer, min(buffer.count, item.bytes - offset))
            guard count > 0 || (count == 0 && offset == item.bytes) else { throw EvidenceFailure.changed }
            let piece = Data(buffer[0..<count])
            hasher.update(data: piece)
            offset += count
            let last = offset == item.bytes
            if last, EvidenceDigest.hex(hasher.finalize()) != item.sha256 { throw EvidenceFailure.changed }
            try body(offset - count, piece, last)
        } while offset < item.bytes
    }
}

/// What the Studio is sent for one attempt. Every identity is verbatim and no path on this Mac appears:
/// evidence is named relative to the attempt's own directory.
struct EvidenceReceipt: Codable, Equatable, Sendable {
    static let currentAPI = "signalbox-worker-receipt-v1"
    let api: String
    /// The attempt Core's authority ran here: the controller with its epoch, the run, the partition and the generation.
    let attempt: AttemptIdentity
    /// The work that was admitted for it.
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let candidateTree: String
    let plan: String
    let configuration: String
    let environment: ArtifactEnvironment
    /// What was expected to run: the admitted bundles and the declared selection. A residual selection names
    /// no tests; only the Studio resolves the exact expected set.
    let expected: ArtifactPartition
    /// The adapter's own Core receipt, word for word: owner, parse state, the bundles and tests that ran.
    let result: ResultReceipt
    let failed: [ResultTestIdentity]
    let skipped: [ResultTestIdentity]
    let exitCode: Int?
    /// This Worker's reading of its own partition, and every check that reading did not meet.
    let observation: ExecutionVerdict
    let doubts: [ExecutionDoubt]
    let cleanupConfirmed: Bool
    /// The attempt's directory beneath the evidence root, when the evidence was read from it.
    let location: String?
    let complete: Bool
    let gaps: [EvidenceGap]
    let items: [EvidenceItem]
    /// Always false. One partition's receipt proves no gate.
    let fullGateProof: Bool
    /// Local outbox context only. Never part of the Core offer.
    var paired: PairedReceiptContext?

    fileprivate init(order: PartitionOrder, result: PartitionResult, observation: ExecutionVerdict, location: String?,
                     gaps: [EvidenceGap], items: [EvidenceItem]) {
        api = Self.currentAPI; attempt = order.attempt
        manifestDigest = order.offer.manifestDigest; provenanceDigest = order.offer.provenanceDigest
        candidateTree = order.offer.candidateTree; plan = order.offer.plan; configuration = order.offer.configuration
        environment = order.offer.environment; expected = order.offer.partition
        self.result = result.receipt
        failed = result.receipt.tests.filter { $0.outcome == .failed }.map(\.identity)
        skipped = result.receipt.tests.filter { $0.outcome == .skipped }.map(\.identity)
        exitCode = result.report.exitCode
        self.observation = observation; doubts = result.report.doubts; cleanupConfirmed = result.report.cleanupConfirmed == true
        self.location = location; complete = gaps.isEmpty; self.gaps = gaps; self.items = items
        fullGateProof = false
    }

    /// The receipt's bytes. The same evidence always gives the same bytes: keys are sorted and nothing is dated.
    func header() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }
    static func reference(_ header: Data) -> String { EvidenceDigest.hex(header) }
    func bytes(_ kind: EvidenceKind) -> Int { items.filter { $0.kind == kind }.reduce(0) { $0 + $1.bytes } }
}

/// Collects one finished attempt's evidence from the approved evidence root.
struct ResultCollector: Sendable {
    enum Refusal: Error, Equatable {
        /// The result is not a finished attempt of this order, so no receipt binds the two.
        case foreign
    }
    let evidenceRoot: URL
    var limits = EvidenceLimits()

    func collect(_ result: PartitionResult, order: PartitionOrder) throws -> EvidenceReceipt {
        guard result.report.stage == .finished, result.report.attempt == order.attempt else { throw Refusal.foreign }
        var gathering = Gathering(limits: limits)
        var location: String?
        let name = result.directory.lastPathComponent
        // The executor already doubts a result that lies anywhere but the attempt's own directory.
        if !result.report.doubts.contains(.location), result.directory.deletingLastPathComponent().path == evidenceRoot.path,
           let evidence = AttemptEvidence(root: evidenceRoot, name: name) {
            location = name
            gathering.gather(evidence)
        } else {
            gathering.note(.location)
        }
        switch result.receipt.parseState {
        case .missing: gathering.note(.extractionMissing)
        case .unparseable: gathering.note(.extractionUnparseable)
        case .parsed: break
        }
        // A gap never leaves a pass standing. A failure stays a failure, and unable to verify stays that.
        var observation = result.report.verdict ?? .unableToVerify
        if !gathering.gaps.isEmpty, observation == .testsPassed { observation = .unableToVerify }
        return EvidenceReceipt(order: order, result: result, observation: observation, location: location,
                               gaps: gathering.gaps, items: gathering.items)
    }
}

/// One walk of an attempt's directory. `lstat` only: a link is noted and never followed.
private struct Gathering {
    let limits: EvidenceLimits
    var items: [EvidenceItem] = []
    var gaps: [EvidenceGap] = []
    private var entries = 0, rawBytes = 0

    init(limits: EvidenceLimits) { self.limits = limits }
    mutating func note(_ gap: EvidenceGap) { if !gaps.contains(gap) { gaps.append(gap) } }
    private mutating func keep(_ path: String, _ kind: EvidenceKind, _ bytes: Int, _ sha256: String, source: (Int, String)? = nil) {
        items.append(.init(path: path, kind: kind, bytes: bytes, sha256: sha256, sourceBytes: source?.0 ?? bytes, sourceSHA256: source?.1 ?? sha256))
    }

    mutating func gather(_ evidence: AttemptEvidence) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: evidence.directory) else { note(.unsafeEntry); return }
        for name in names.sorted() {
            let full = evidence.directory + "/" + name
            var info = stat()
            guard lstat(full, &info) == 0 else { note(.unsafeEntry); continue }
            let kind = info.st_mode & S_IFMT, size = Int(info.st_size)
            if name == "test.xcresult", kind == S_IFDIR {
                raw(full, relative: name)
                if !items.contains(where: { $0.kind == .rawResult }), !gaps.contains(.rawResultTooLarge) { note(.rawResultEmpty) }
            } else if kind == S_IFREG, info.st_nlink == 1, name.hasSuffix(".log") {
                guard size <= limits.logSourceBytes else { note(.logOverBound); continue }
                guard let whole = try? ArtifactTree.bytes(full, limit: limits.logSourceBytes) else { note(.unsafeEntry); continue }
                let kept = AttemptEvidence.bounded(whole, limits: limits)
                keep(name, .log, kept.count, EvidenceDigest.hex(kept), source: (whole.count, EvidenceDigest.hex(whole)))
            } else if kind == S_IFREG, info.st_nlink == 1 {
                guard size <= limits.recordBytes else { note(.recordTooLarge); continue }
                guard let file = try? ArtifactTree.hash(full, limit: size), file.size == size else { note(.unsafeEntry); continue }
                keep(name, .record, size, file.digest.sha256)
            } else {
                note(.unsafeEntry)
            }
        }
        if !names.contains("test.xcresult") { note(.rawResultMissing) }
        if !names.contains("test.log") { note(.logMissing) }
        if !AttemptEvidence.required.allSatisfy(names.contains) { note(.recordMissing) }
    }

    /// The raw result bundle, every regular file hashed where it lies.
    private mutating func raw(_ directory: String, relative: String) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { note(.unsafeEntry); return }
        for name in names.sorted() {
            guard !gaps.contains(.rawResultTooLarge) else { return }
            let full = directory + "/" + name, path = relative + "/" + name
            var info = stat()
            guard lstat(full, &info) == 0 else { note(.unsafeEntry); continue }
            entries += 1
            guard entries <= limits.rawResultEntries else { note(.rawResultTooLarge); return }
            let kind = info.st_mode & S_IFMT, size = Int(info.st_size)
            if kind == S_IFDIR {
                raw(full, relative: path)
            } else if kind == S_IFREG, info.st_nlink == 1 {
                guard size <= limits.rawResultBytes - rawBytes else { note(.rawResultTooLarge); return }
                guard let file = try? ArtifactTree.hash(full, limit: size), file.size == size else { note(.unsafeEntry); continue }
                rawBytes += size
                keep(path, .rawResult, size, file.digest.sha256)
            } else {
                note(.unsafeEntry)
            }
        }
    }
}
