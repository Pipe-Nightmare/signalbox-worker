import Foundation
import CryptoKit
import SignalboxCore

// Receives one declared test package and admits it to the cache, or refuses it and keeps nothing.
//
// The shape is the receiving half of Control's sender: one header, then each regular file in header
// order as bounded chunks, then finish. Only `manifest.json`, `seal.json` and `payload/<file>` cross;
// directories, links and modes come from the manifest. What the package must be comes from a trusted
// offer supplied by the caller, never from the package itself.
//
// Stages are separate. Receiving spools bytes under private names, so no peer-supplied path touches the
// disk. Validation runs Core's manifest and eligibility checks twice: once on the declared shape before
// any declared path is created, and once on the tree actually built, re-hashed from disk. Admission is the
// cache's one exclusive rename. A refusal at any stage discards the staging directory.
//
// Admission proves the exact declared bytes, modes and links are present and that this Worker's reported
// toolchain matches. It runs nothing, checks no native code signature, and is no gate or host acceptance.

/// What the paired controller declared for this transfer. Trusted input: the caller vouches for it.
struct ArtifactOffer: Equatable, Sendable {
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let candidateTree: String
    let plan: String
    let configuration: String
    let partition: ArtifactPartition
    let environment: ArtifactEnvironment
    /// The Studio's claims for running away from the build host. Without them the package stays local.
    let remoteEvidence: ArtifactRemoteEvidence?
    /// A Worker is always the remote location, so Core's remote conditions always apply.
    var request: ArtifactEligibilityRequest {
        ArtifactEligibilityRequest(manifestDigest: manifestDigest, candidateTree: candidateTree, plan: plan, configuration: configuration,
                                   partition: partition, environment: environment, location: .remote, remoteEvidence: remoteEvidence)
    }
}

/// One regular file that crosses. Field names match Control's `ProductMember`.
struct ArtifactMember: Codable, Equatable, Sendable {
    let path: String
    let size: Int
    let digest: ArtifactDigest
}

struct ArtifactHeader: Codable, Equatable, Sendable {
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let members: [ArtifactMember]
    let totalBytes: Int
}

enum ArtifactRefusalReason: Equatable, Sendable {
    /// Core's concrete result for the manifest, content, paths or toolchain.
    case eligibility(ArtifactRejection)
    case header, undeclaredMember, forbiddenMember, outOfOrder, oversizedChunk, tooLarge, truncated
    case contentMismatch, provenance, signatureDeclaration, toolchainUnknown, storage, interrupted, busy, notReceiving

    /// Core's raw rejection, or this receiver's own reason name.
    var code: String {
        if case .eligibility(let rejection) = self { return rejection.rawValue }
        return String(describing: self)
    }

    /// The catalogue key a person reads. One label may cover several codes.
    var label: String {
        switch self {
        case .eligibility(let rejection):
            switch rejection {
            case .invalidDigest, .unsupportedManifestVersion, .invalidManifest, .manifestDigestMismatch: "Manifest does not match"
            case .candidateMismatch, .planMismatch, .configurationMismatch, .partitionMismatch: "Declared work does not match"
            case .unsafePath, .duplicateEntry, .invalidEntry, .undeclaredPath, .escapingLink, .linkCycle, .linkAncestor: "Path not allowed"
            case .missingEntry: "Content missing"
            case .unverifiedEntry, .entryDigestMismatch, .entryMetadataMismatch: "Content does not match"
            case .unexpectedEntry: "Undeclared content"
            case .environmentMismatch, .architectureMismatch, .xcodeMismatch, .runtimeMismatch, .modelMismatch,
                 .verifierMismatch, .protocolMismatch: "Toolchain does not match"
            case .workKindNotAllowed, .noSimulatorCapacity: "Work type not allowed"
            case .remotePointerUI, .remotePhysicalDevice, .relocationUnverified, .simulatorUIUnverified,
                 .pathSensitivityUnverified, .hardwareUnverified, .proofDigestMismatch: "Remote eligibility not proven"
            }
        case .header, .outOfOrder, .oversizedChunk, .notReceiving: "Transfer malformed"
        case .undeclaredMember: "Undeclared content"
        case .forbiddenMember: "Forbidden content"
        case .tooLarge: "Artifact too large"
        case .truncated: "Transfer incomplete"
        case .contentMismatch: "Content does not match"
        case .provenance: "Provenance does not match"
        case .signatureDeclaration: "Signature declaration invalid"
        case .toolchainUnknown: "Capabilities unavailable"
        case .storage: "Cache storage unavailable"
        case .interrupted: "Transfer interrupted"
        case .busy: "Another transfer is active"
        }
    }

    static let labels = ["Manifest does not match", "Declared work does not match", "Path not allowed", "Content missing",
                         "Content does not match", "Undeclared content", "Toolchain does not match", "Work type not allowed",
                         "Remote eligibility not proven", "Transfer malformed", "Forbidden content", "Artifact too large",
                         "Transfer incomplete", "Provenance does not match", "Signature declaration invalid", "Capabilities unavailable",
                         "Cache storage unavailable", "Transfer interrupted", "Another transfer is active"]
}

struct ArtifactRefusal: Error, Equatable, Sendable {
    let reason: ArtifactRefusalReason
    /// A package-relative name as the peer or manifest gave it, shortened and stripped of control characters.
    let path: String?
    init(_ reason: ArtifactRefusalReason, path: String? = nil) {
        self.reason = reason
        self.path = path.map { String(String.UnicodeScalarView($0.unicodeScalars.prefix(160).map { $0.value < 32 || $0.value == 127 ? "?" : $0 })) }
    }
}

enum ArtifactStage: String, Codable, Sendable, CaseIterable {
    case idle, receiving, validating, admitted, cached, refused
    var label: String {
        switch self {
        case .idle: "No transfer"
        case .receiving: "Receiving artifact"
        case .validating: "Validating artifact"
        case .admitted: "Artifact admitted"
        case .cached: "Artifact already cached"
        case .refused: "Artifact refused"
        }
    }
}

/// The latest transfer as a person may read it. Declared values are verbatim; no absolute path appears.
struct ArtifactTransferStatus: Codable, Equatable, Sendable {
    var stage = ArtifactStage.idle
    var candidateTree: String?
    var plan: String?
    var configuration: String?
    var partitionID: String?
    var manifestDigest: String?
    var provenanceDigest: String?
    var receivedBytes = 0
    var totalBytes = 0
    var receivedMembers = 0
    var members = 0
    var refusal: String?
    var refusalLabel: String?
    var refusalPath: String?
}

struct ArtifactAdmission: Codable, Equatable, Sendable {
    let record: ArtifactCacheRecord
    /// True when the exact object was already in the cache and nothing new was stored.
    let alreadyCached: Bool
}

/// Names and bytes that never travel, applied again here so a sender cannot widen its own list.
enum ArtifactContentPolicy {
    static func isForbidden(_ path: String) -> Bool {
        let names: Set<String> = [".git", ".secrets", ".ssh", ".env", ".netrc", ".npmrc", ".pypirc", ".git-credentials", "credentials.json",
                                  "embedded.mobileprovision", "embedded.provisionprofile", "sourcepackages", "modulecache.noindex",
                                  "deriveddata", "intermediates.noindex", "id_rsa", "id_ed25519"]
        let extensions: Set<String> = ["p8", "p12", "pfx", "pem", "key", "mobileprovision", "provisionprofile", "keychain", "keychain-db"]
        for part in path.split(separator: "/").map({ $0.lowercased() }) {
            if names.contains(part) || part.hasPrefix(".env.") || part.hasPrefix("id_rsa") || part.hasPrefix("id_ed25519") { return true }
            if let dot = part.lastIndex(of: "."), extensions.contains(String(part[part.index(after: dot)...])) { return true }
        }
        return false
    }
}

/// Finds private-key armour across chunk boundaries without holding the file.
struct PrivateKeyScanner {
    private static let markers = ["-----BEGIN PRIVATE KEY-----", "-----BEGIN RSA PRIVATE KEY-----", "-----BEGIN EC PRIVATE KEY-----",
                                  "-----BEGIN OPENSSH PRIVATE KEY-----", "-----BEGIN ENCRYPTED PRIVATE KEY-----"].map { Data($0.utf8) }
    private var tail = Data()
    private(set) var found = false
    mutating func feed(_ bytes: Data) {
        guard !found, !bytes.isEmpty else { return }
        let window = tail + bytes
        found = Self.markers.contains { window.range(of: $0) != nil }
        tail = Data(window.suffix(40))
    }
}

final class ArtifactReceiver: @unchecked Sendable {
    private struct Transfer {
        let offer: ArtifactOffer
        let header: ArtifactHeader
        let staging: URL
        /// The member being received, its bytes so far, and whether its spool file is open.
        var index = 0
        var received = 0
        var descriptor: Int32 = -1
        var hasher = SHA256()
        var scanner = PrivateKeyScanner()
        func spool(_ member: Int) -> String { staging.path + "/incoming/" + String(member) }
    }
    private struct Validated {
        let manifest: ArtifactManifest
        let bytes: Int
    }
    private struct SealDeclaration: Decodable {
        let manifestDigest: ArtifactDigest
        let signatures: [String: String]
    }

    let limits: ArtifactLimits
    private let cache: ArtifactCache
    private let capabilities: @Sendable () -> WorkerCapabilities?
    private let lock = NSLock()
    private var transfer: Transfer?
    private let statusLock = NSLock()
    private var current = ArtifactTransferStatus()

    /// `capabilities` is this Worker's own observed toolchain; nil means unknown and refuses admission.
    init(cache: ArtifactCache, capabilities: @escaping @Sendable () -> WorkerCapabilities?, limits: ArtifactLimits = ArtifactLimits()) {
        self.cache = cache; self.capabilities = capabilities; self.limits = limits
    }
    deinit {
        if let transfer {
            if transfer.descriptor >= 0 { close(transfer.descriptor) }
            cache.discard(transfer.staging)
        }
    }

    /// Readable while a transfer is being validated.
    var status: ArtifactTransferStatus {
        statusLock.lock(); defer { statusLock.unlock() }
        return current
    }
    private func update(_ change: (inout ArtifactTransferStatus) -> Void) {
        statusLock.lock(); defer { statusLock.unlock() }
        change(&current)
    }

    // MARK: Transfer

    /// Opens one transfer. A returned admission means the exact object is already cached and no bytes
    /// are wanted. Only one transfer is active; a second is refused without disturbing the first.
    func begin(_ header: ArtifactHeader, offer: ArtifactOffer, alwaysStream: Bool = false) throws -> ArtifactAdmission? {
        lock.lock(); defer { lock.unlock() }
        guard transfer == nil else { throw ArtifactRefusal(.busy) }
        update {
            $0 = ArtifactTransferStatus(stage: .receiving, candidateTree: offer.candidateTree, plan: offer.plan, configuration: offer.configuration,
                                        partitionID: offer.partition.identifier, manifestDigest: offer.manifestDigest.sha256,
                                        provenanceDigest: offer.provenanceDigest.sha256, totalBytes: max(0, header.totalBytes), members: header.members.count)
        }
        do {
            try check(header, offer)
            if !alwaysStream, let admission = try cached(offer) {
                update { $0.stage = .cached }
                return admission
            }
            transfer = Transfer(offer: offer, header: header, staging: try cache.openStaging())
            return nil
        } catch { throw refuse(error) }
    }

    func chunk(member: String, offset: Int, bytes: Data) throws {
        lock.lock(); defer { lock.unlock() }
        guard var active = transfer else { throw ArtifactRefusal(.notReceiving) }
        do {
            defer { transfer = active }
            guard bytes.count <= limits.chunkBytes else { throw ArtifactRefusal(.oversizedChunk, path: member) }
            guard active.index < active.header.members.count, member == active.header.members[active.index].path else {
                throw ArtifactRefusal(active.header.members.contains { $0.path == member } ? .outOfOrder : .undeclaredMember, path: member)
            }
            let expected = active.header.members[active.index]
            let opened = active.descriptor >= 0
            // An empty chunk is only ever the single chunk of an empty file.
            guard offset == active.received, !bytes.isEmpty || (expected.size == 0 && !opened) else { throw ArtifactRefusal(.outOfOrder, path: member) }
            guard bytes.count <= expected.size - active.received else { throw ArtifactRefusal(.tooLarge, path: member) }
            if !opened {
                active.descriptor = open(active.spool(active.index), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard active.descriptor >= 0 else { throw ArtifactRefusal(.storage) }
                active.hasher = SHA256(); active.scanner = PrivateKeyScanner()
            }
            let written = bytes.withUnsafeBytes { write(active.descriptor, $0.baseAddress, $0.count) }
            guard written == bytes.count else { throw ArtifactRefusal(.storage) }
            active.hasher.update(data: bytes); active.scanner.feed(bytes)
            active.received += bytes.count
            update { $0.receivedBytes += bytes.count }
            guard active.received == expected.size else { return }
            close(active.descriptor); active.descriptor = -1
            guard (try? ArtifactTree.digest(active.hasher)) == expected.digest else { throw ArtifactRefusal(.contentMismatch, path: member) }
            guard !active.scanner.found else { throw ArtifactRefusal(.forbiddenMember, path: member) }
            active.index += 1; active.received = 0
            update { $0.receivedMembers += 1 }
        } catch { throw refuse(error) }
    }

    /// Validates everything received and admits it, or refuses and discards it.
    func finish() throws -> ArtifactAdmission {
        lock.lock(); defer { lock.unlock() }
        guard let active = transfer else { throw ArtifactRefusal(.notReceiving) }
        do {
            guard active.index == active.header.members.count else {
                throw ArtifactRefusal(.truncated, path: active.header.members[active.index].path)
            }
            update { $0.stage = .validating }
            let admission = try admit(active)
            transfer = nil
            update { $0.stage = admission.alreadyCached ? .cached : .admitted }
            return admission
        } catch { throw refuse(error) }
    }

    /// The sender gave up or the link dropped. Whatever arrived is discarded.
    func abort() {
        lock.lock(); defer { lock.unlock() }
        guard transfer != nil else { return }
        _ = refuse(ArtifactRefusal(.interrupted))
    }

    private func refuse(_ error: Error) -> ArtifactRefusal {
        let refusal = error as? ArtifactRefusal ?? ArtifactRefusal(.storage)
        if let transfer {
            if transfer.descriptor >= 0 { close(transfer.descriptor) }
            cache.discard(transfer.staging)
        }
        transfer = nil
        update { $0.stage = .refused; $0.refusal = refusal.reason.code; $0.refusalLabel = refusal.reason.label; $0.refusalPath = refusal.path }
        return refusal
    }

    // MARK: Checks before any byte is accepted

    private func check(_ header: ArtifactHeader, _ offer: ArtifactOffer) throws {
        guard header.manifestDigest == offer.manifestDigest else { throw ArtifactRefusal(.eligibility(.manifestDigestMismatch)) }
        guard header.provenanceDigest == offer.provenanceDigest else { throw ArtifactRefusal(.provenance) }
        guard header.members.count <= limits.maximumEntries + 2 else { throw ArtifactRefusal(.tooLarge) }
        var seen: Set<String> = []
        var total = 0
        for member in header.members {
            guard member.size >= 0, seen.insert(member.path).inserted else { throw ArtifactRefusal(.header, path: member.path) }
            if member.path == "manifest.json" || member.path == "seal.json" {
                guard member.size <= limits.maximumMetadataBytes else { throw ArtifactRefusal(.tooLarge, path: member.path) }
            } else {
                let relative = String(member.path.dropFirst("payload/".count))
                guard member.path.hasPrefix("payload/"), ArtifactPathPolicy.isDeclaredRelativePath(relative) else {
                    throw ArtifactRefusal(.undeclaredMember, path: member.path)
                }
                guard !ArtifactContentPolicy.isForbidden(relative) else { throw ArtifactRefusal(.forbiddenMember, path: member.path) }
            }
            let (sum, overflow) = total.addingReportingOverflow(member.size)
            guard !overflow, sum <= limits.maximumBytes else { throw ArtifactRefusal(.tooLarge, path: member.path) }
            total = sum
        }
        guard seen.contains("manifest.json"), total == header.totalBytes,
              let seal = header.members.first(where: { $0.path == "seal.json" }) else { throw ArtifactRefusal(.header) }
        guard seal.digest == offer.provenanceDigest else { throw ArtifactRefusal(.provenance) }
    }

    /// A cache hit is re-validated from disk. An object that no longer matches its own manifest is
    /// evicted and received again, unless something is using it.
    private func cached(_ offer: ArtifactOffer) throws -> ArtifactAdmission? {
        guard let object = cache.lookup(offer.manifestDigest) else { return nil }
        guard object.record.provenanceDigest == offer.provenanceDigest else { throw ArtifactRefusal(.provenance) }
        do {
            _ = try validate(package: object.package.path, offer: offer)
            return ArtifactAdmission(record: object.record, alreadyCached: true)
        } catch {
            let refusal = error as? ArtifactRefusal ?? ArtifactRefusal(.storage)
            let damaged: Bool
            switch refusal.reason {
            case .eligibility(let rejection):
                damaged = [.invalidManifest, .manifestDigestMismatch, .missingEntry, .unverifiedEntry, .entryDigestMismatch,
                           .entryMetadataMismatch, .unexpectedEntry].contains(rejection)
            case .provenance, .signatureDeclaration, .storage: damaged = true
            default: damaged = false
            }
            guard damaged, cache.evict(offer.manifestDigest) else { throw refusal }
            return nil
        }
    }

    // MARK: Validation and admission

    private func decodeManifest(_ bytes: Data, _ offer: ArtifactOffer) throws -> ArtifactManifest {
        guard let manifest = try? JSONDecoder().decode(ArtifactManifest.self, from: bytes), let digest = try? manifest.digest()
        else { throw ArtifactRefusal(.eligibility(.invalidManifest)) }
        // The trusted offer decides what the package must be; the package never vouches for itself.
        guard digest == offer.manifestDigest else { throw ArtifactRefusal(.eligibility(.manifestDigestMismatch)) }
        return manifest
    }

    /// The seal's bytes are bound by the trusted provenance digest and must name this manifest. Its
    /// signature declarations ride unchanged; each must name a declared member that is not a link.
    private func checkSeal(_ bytes: Data, _ manifest: ArtifactManifest, _ offer: ArtifactOffer) throws {
        guard ArtifactDigest(content: bytes) == offer.provenanceDigest,
              let seal = try? JSONDecoder().decode(SealDeclaration.self, from: bytes), seal.manifestDigest == offer.manifestDigest
        else { throw ArtifactRefusal(.provenance) }
        let declared = Dictionary(manifest.entries.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        for path in seal.signatures.keys.sorted() {
            guard let entry = declared[path], entry.kind != .symbolicLink else { throw ArtifactRefusal(.signatureDeclaration, path: path) }
        }
    }

    private func evaluate(_ manifest: ArtifactManifest, _ inventory: [ArtifactEntry], _ offer: ArtifactOffer) throws {
        guard let capabilities = capabilities() else { throw ArtifactRefusal(.toolchainUnknown) }
        guard let verdict = try? ArtifactEligibilityPolicy.evaluate(manifest: manifest, inventory: inventory, request: offer.request,
                                                                    capabilities: capabilities)
        else { throw ArtifactRefusal(.eligibility(.invalidManifest)) }
        guard verdict.eligible else { throw ArtifactRefusal(.eligibility(verdict.rejection ?? .invalidManifest), path: verdict.path) }
    }

    /// Judges a package as it actually is on disk: manifest, seal, then every entry observed with `lstat`.
    private func validate(package: String, offer: ArtifactOffer) throws -> Validated {
        do {
            guard Set((try? FileManager.default.contentsOfDirectory(atPath: package)) ?? []) == ["manifest.json", "seal.json", "payload"]
            else { throw ArtifactRefusal(.storage) }
            let manifestBytes = try ArtifactTree.bytes(package + "/manifest.json", limit: limits.maximumMetadataBytes)
            let sealBytes = try ArtifactTree.bytes(package + "/seal.json", limit: limits.maximumMetadataBytes)
            let manifest = try decodeManifest(manifestBytes, offer)
            try checkSeal(sealBytes, manifest, offer)
            let observed = try ArtifactTree.inventory(URL(fileURLWithPath: package + "/payload", isDirectory: true), limits: limits)
            try evaluate(manifest, observed.entries, offer)
            return Validated(manifest: manifest, bytes: observed.bytes + manifestBytes.count + sealBytes.count)
        } catch is ArtifactCacheFailure { throw ArtifactRefusal(.storage) }
    }

    private func admit(_ active: Transfer) throws -> ArtifactAdmission {
        let offer = active.offer, members = active.header.members
        var spools: [String: String] = [:]
        for (index, member) in members.enumerated() { spools[member.path] = active.spool(index) }
        guard let manifestSpool = spools["manifest.json"], let sealSpool = spools["seal.json"],
              let manifestBytes = try? ArtifactTree.bytes(manifestSpool, limit: limits.maximumMetadataBytes),
              let sealBytes = try? ArtifactTree.bytes(sealSpool, limit: limits.maximumMetadataBytes) else { throw ArtifactRefusal(.storage) }
        let manifest = try decodeManifest(manifestBytes, offer)
        try checkSeal(sealBytes, manifest, offer)
        guard manifest.entries.count <= limits.maximumEntries else { throw ArtifactRefusal(.tooLarge) }
        var declared: [String: ArtifactEntry] = [:]
        for entry in manifest.entries {
            guard !ArtifactContentPolicy.isForbidden(entry.path) else { throw ArtifactRefusal(.forbiddenMember, path: entry.path) }
            if declared[entry.path] == nil { declared[entry.path] = entry }
        }
        // The declared shape, with the files that actually arrived, judged before any declared path exists.
        var logical = manifest.entries.filter { $0.kind != .file }
        for member in members where member.path.hasPrefix("payload/") {
            let path = String(member.path.dropFirst("payload/".count))
            let mode = declared[path].flatMap { $0.kind == .file ? $0.mode : nil } ?? 0o644
            logical.append(ArtifactEntry(path: path, kind: .file, digest: member.digest, mode: mode))
        }
        try evaluate(manifest, logical, offer)
        for entry in manifest.entries {
            // A real tree always holds a member's parents, and the Worker must be able to read what it admits.
            let parent = entry.path.split(separator: "/").dropLast().joined(separator: "/")
            guard parent.isEmpty || declared[parent]?.kind == .directory else { throw ArtifactRefusal(.eligibility(.undeclaredPath), path: parent) }
            let readable: Bool
            switch entry.kind {
            case .directory: readable = entry.mode & 0o500 == 0o500
            case .file: readable = entry.mode & 0o400 != 0
            case .symbolicLink: readable = true
            }
            guard readable else { throw ArtifactRefusal(.eligibility(.invalidEntry), path: entry.path) }
        }
        let package = active.staging.path + "/package", payload = package + "/payload"
        try build(manifest, spools: spools, package: package, payload: payload)
        guard rename(manifestSpool, package + "/manifest.json") == 0, chmod(package + "/manifest.json", 0o400) == 0,
              rename(sealSpool, package + "/seal.json") == 0, chmod(package + "/seal.json", 0o400) == 0,
              rmdir(active.staging.path + "/incoming") == 0, chmod(payload, 0o500) == 0, chmod(package, 0o500) == 0
        else { throw ArtifactRefusal(.storage) }
        let validated = try validate(package: package, offer: offer)
        // Control has already sent the full package, even on a hit. Check both
        // the staged bytes and the existing object before returning that object.
        try Task.checkCancellation()
        if let existing = cache.lookup(offer.manifestDigest), existing.record.provenanceDigest != offer.provenanceDigest {
            // B-25: every export seals the product with its own intake registration, so a later run of the same
            // tree arrives with a new seal for a manifest already held. The bytes and the new seal have just been
            // validated in full against the authenticated offer, so they replace the older object. One an attempt
            // is using is never replaced under it. Without bytes (`begin`) another seal is still refused.
            guard cache.evict(offer.manifestDigest) else { throw ArtifactRefusal(.provenance) }
        } else if let hit = try cached(offer) {
            cache.discard(active.staging)
            return hit
        }
        let record = ArtifactCacheRecord(manifestDigest: offer.manifestDigest, provenanceDigest: offer.provenanceDigest,
                                         candidateTree: validated.manifest.candidateTree, plan: validated.manifest.plan,
                                         configuration: validated.manifest.configuration, partitionID: validated.manifest.partition.identifier,
                                         bytes: validated.bytes, members: members.count, entries: validated.manifest.entries.count)
        let published: (record: ArtifactCacheRecord, existed: Bool)
        do { published = try cache.publish(active.staging, record: record) } catch { throw ArtifactRefusal(.storage) }
        // Another transfer may have published the same manifest first; only the offered seal is ever returned.
        guard published.record.provenanceDigest == offer.provenanceDigest else { throw ArtifactRefusal(.provenance) }
        return ArtifactAdmission(record: published.record, alreadyCached: published.existed)
    }

    /// Creates the declared tree inside the staging directory: directories, then the received files,
    /// then links, then the declared directory modes deepest first. Core has already refused any path
    /// that is unsafe, duplicated or beneath a link, so nothing here can name a place outside `payload`.
    private func build(_ manifest: ArtifactManifest, spools: [String: String], package: String, payload: String) throws {
        func depth(_ path: String) -> Int { path.split(separator: "/").count }
        let ordered = manifest.entries.sorted { (depth($0.path), $0.path) < (depth($1.path), $1.path) }
        guard mkdir(package, 0o700) == 0, mkdir(payload, 0o700) == 0 else { throw ArtifactRefusal(.storage) }
        for entry in ordered where entry.kind == .directory {
            guard mkdir(payload + "/" + entry.path, 0o700) == 0 else { throw ArtifactRefusal(.storage, path: entry.path) }
        }
        for entry in ordered where entry.kind == .file {
            let destination = payload + "/" + entry.path
            guard let spool = spools["payload/" + entry.path], rename(spool, destination) == 0, chmod(destination, mode_t(entry.mode)) == 0
            else { throw ArtifactRefusal(.storage, path: entry.path) }
        }
        for entry in ordered where entry.kind == .symbolicLink {
            let destination = payload + "/" + entry.path
            guard let target = entry.linkTarget, symlink(target, destination) == 0, lchmod(destination, mode_t(entry.mode)) == 0
            else { throw ArtifactRefusal(.storage, path: entry.path) }
        }
        for entry in ordered.reversed() where entry.kind == .directory {
            guard chmod(payload + "/" + entry.path, mode_t(entry.mode)) == 0 else { throw ArtifactRefusal(.storage, path: entry.path) }
        }
    }
}

/// Bulk records and package members have independent boundaries. Retain at
/// most one record between reads. The inner header can span several records.
private struct ProductReader {
    let stream: any ControllerByteStream
    var transfer: ProductTransfer
    private var pending = Data()

    init(_ stream: any ControllerByteStream, _ transfer: ProductTransfer) {
        self.stream = stream; self.transfer = transfer
    }

    mutating func read(_ count: Int) async throws -> Data {
        var result = Data()
        while result.count < count {
            if pending.isEmpty {
                try Task.checkCancellation()
                // One bulk record is one chunk, checked before allocating (not the control frame's bound).
                let length = try ArtifactReceiver.length(await stream.read(4))
                guard length <= ProductTransfer.maximumChunkBytes,
                      UInt64(length) <= transfer.offer.byteCount - transfer.offset else {
                    throw ProductTransferRejection.invalidChunk
                }
                pending = try await stream.read(length)
                try transfer.append(at: transfer.offset, bytes: pending)
            }
            let take = min(count - result.count, pending.count)
            result.append(pending.prefix(take))
            pending.removeFirst(take)
        }
        return result
    }
}

extension ArtifactReceiver {
    /// A four-byte big-endian length.
    static func length(_ bytes: Data) throws -> Int {
        guard bytes.count == 4 else { throw ProductTransferRejection.invalidChunk }
        return Int(bytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
    }

    /// The package header has its own bound (B-19, with signalbox-control B-24): the metadata bound, never the
    /// control frame's. A real unit product's header (695 members, one path, size and SHA-256 each) is about 167 KB.
    func headerLength(_ bytes: Data) throws -> Int {
        let length = try Self.length(bytes)
        guard length > 0 else { throw ArtifactRefusal(.header, path: "header") }
        guard length <= limits.maximumMetadataBytes else { throw ArtifactRefusal(.tooLarge, path: "header") }
        return length
    }

    func receive(_ request: ProductTransfer, from stream: any ControllerByteStream,
                 authorize: @Sendable () throws -> Void) async throws -> (ArtifactAdmission, ProductAcknowledgement) {
        var reader = ProductReader(stream, request)
        let product = request.offer, manifest = product.manifest
        let length = try headerLength(await reader.read(4))
        let header = try JSONDecoder().decode(ArtifactHeader.self, from: await reader.read(length))
        guard (0...limits.maximumBytes).contains(header.totalBytes),
              UInt64(4 + length + header.totalBytes) == product.byteCount else { throw ArtifactRefusal(.header) }
        // The offered package hash binds the header (including the seal digest).
        // Only the authenticated offer supplies the manifest and relocation proof.
        let offer = ArtifactOffer(manifestDigest: product.evidence.manifestDigest, provenanceDigest: header.provenanceDigest,
                                  candidateTree: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
                                  partition: manifest.partition, environment: manifest.environment, remoteEvidence: product.evidence)
        try authorize()
        _ = try begin(header, offer: offer, alwaysStream: true)
        defer { abort() }
        for member in header.members {
            var offset = 0
            repeat {
                let bytes = try await reader.read(min(member.size - offset, limits.chunkBytes))
                try chunk(member: member.path, offset: offset, bytes: bytes)
                offset += bytes.count
            } while offset < member.size
        }
        try Task.checkCancellation()
        try authorize()
        let admission = try finish()
        return (admission, try reader.transfer.acknowledgement(for: admission.record.manifestDigest, source: .received))
    }
}
