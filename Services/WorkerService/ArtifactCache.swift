import Foundation
import CryptoKit
import SignalboxCore

// The Worker's own store of admitted test packages, one immutable object per manifest digest.
//
// Layout under one injected, Worker-owned root:
//   owner.json                       marks the root as this cache's; a foreign directory is never adopted
//   objects/<manifest sha256>/       record.json + package/{manifest.json,seal.json,payload/}
//   staging/<uuid>/                  a transfer in progress; never read as an object
//
// An object appears only by one exclusive rename of a fully validated staging directory, so a reader
// sees either nothing or the whole object. Cleanup visits only objects carrying this cache's own record,
// skips every pinned one, and never follows a link or leaves the root. The cache launches nothing and
// reads no global DerivedData, simulator device or other product's files.

/// Bounds for one transfer and one cached object. The defaults match Control's sender.
struct ArtifactLimits: Equatable, Sendable {
    /// One product bound for both ends (B-18, with signalbox-control B-23): 256 MiB holds a real app-hosted unit
    /// product (Moon Cola's `Testing` product is 107,139,188 bytes) with 2.5x headroom.
    var maximumBytes = 256 * 1024 * 1024
    var maximumEntries = 4096
    var maximumMetadataBytes = 4 * 1024 * 1024
    var chunkBytes = 65_536
}

enum ArtifactCacheFailure: Error, Equatable { case root, storage, occupied }

/// What the cache remembers about one admitted object. It is written once, before publication.
struct ArtifactCacheRecord: Codable, Equatable, Sendable {
    static let owner = "com.signalbox.worker.artifact-cache"
    var version = 1
    var owner = ArtifactCacheRecord.owner
    let manifestDigest: ArtifactDigest
    let provenanceDigest: ArtifactDigest
    let candidateTree: String
    let plan: String
    let configuration: String
    let partitionID: String
    /// Bytes of every regular file in the package, metadata included.
    let bytes: Int
    let members: Int
    let entries: Int
    var admittedAtSeconds: UInt64 = 0
}

struct ArtifactCacheObject: Equatable, Sendable {
    let record: ArtifactCacheRecord
    /// Holds `manifest.json`, `seal.json` and `payload`.
    let package: URL
}

struct ArtifactCleanupPolicy: Equatable, Sendable {
    var maximumBytes: Int
    var maximumAgeSeconds: UInt64
}

struct ArtifactCleanupReport: Codable, Equatable, Sendable {
    var removed: [String] = []
    var keptPinned: [String] = []
    var kept: [String] = []
    /// Things under `objects/` that are not this cache's objects. They are counted and left alone.
    var skippedUnowned = 0
    var staleStaging = 0
    var remainingBytes = 0
}

struct ArtifactCacheSnapshot: Codable, Equatable, Sendable {
    var objects: [ArtifactCacheRecord] = []
    var bytes = 0
    var pinned: [String] = []
    var staging = 0
    var unowned = 0
}

/// Reads and removes trees without trusting them: `lstat` only, a link is never followed.
enum ArtifactTree {
    struct Observed: Equatable {
        var entries: [ArtifactEntry] = []
        var bytes = 0
    }

    static func canonical(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// A real directory of this user that no one else can write.
    static func isOwnedDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR && info.st_uid == getuid() && info.st_mode & 0o022 == 0
    }

    /// The actual tree beneath `root` as Core inventory entries, every regular file re-hashed.
    static func inventory(_ root: URL, limits: ArtifactLimits) throws -> Observed {
        var observed = Observed()
        try walk(root.path, relative: "", limits: limits, into: &observed)
        return observed
    }

    private static func walk(_ directory: String, relative: String, limits: ArtifactLimits, into observed: inout Observed) throws {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { throw ArtifactCacheFailure.storage }
        for name in names.sorted() {
            guard observed.entries.count < limits.maximumEntries else { throw ArtifactCacheFailure.storage }
            let path = relative.isEmpty ? name : relative + "/" + name
            let full = directory + "/" + name
            var info = stat()
            guard lstat(full, &info) == 0 else { throw ArtifactCacheFailure.storage }
            let mode = UInt16(info.st_mode & 0o777)
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                observed.entries.append(ArtifactEntry(path: path, kind: .directory, mode: mode))
                try walk(full, relative: path, limits: limits, into: &observed)
            case S_IFLNK:
                guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: full) else { throw ArtifactCacheFailure.storage }
                observed.entries.append(ArtifactEntry(path: path, kind: .symbolicLink, mode: mode, linkTarget: target))
            case S_IFREG:
                let file = try hash(full, limit: limits.maximumBytes - observed.bytes)
                observed.bytes += file.size
                observed.entries.append(ArtifactEntry(path: path, kind: .file, digest: file.digest, mode: file.mode))
            default:
                throw ArtifactCacheFailure.storage
            }
        }
    }

    /// Hashes one regular, singly linked file without following a final link.
    static func hash(_ path: String, limit: Int) throws -> (digest: ArtifactDigest, size: Int, mode: UInt16) {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ArtifactCacheFailure.storage }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1,
              info.st_mode & 0o7000 == 0, Int(info.st_size) <= limit else { throw ArtifactCacheFailure.storage }
        var hasher = SHA256()
        var size = 0
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            guard count >= 0 else { throw ArtifactCacheFailure.storage }
            if count == 0 { break }
            size += count
            guard size <= limit else { throw ArtifactCacheFailure.storage }
            hasher.update(data: Data(buffer[0..<count]))
        }
        return (try digest(hasher), size, UInt16(info.st_mode & 0o777))
    }

    static func digest(_ hasher: SHA256) throws -> ArtifactDigest {
        try ArtifactDigest(sha256: hasher.finalize().map { String(format: "%02x", $0) }.joined())
    }

    /// Reads one small regular file whole, without following a final link.
    static func bytes(_ path: String, limit: Int) throws -> Data {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw ArtifactCacheFailure.storage }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1, Int(info.st_size) <= limit
        else { throw ArtifactCacheFailure.storage }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            guard count >= 0 else { throw ArtifactCacheFailure.storage }
            if count == 0 { break }
            guard data.count + count <= limit else { throw ArtifactCacheFailure.storage }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }

    /// Removes a tree this cache created. A directory is found with `lstat` and made writable first;
    /// anything else, a link included, is unlinked where it stands.
    static func remove(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard (info.st_mode & S_IFMT) == S_IFDIR else { unlink(path); return }
        chmod(path, 0o700)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] { remove(path + "/" + name) }
        rmdir(path)
    }
}

final class ArtifactCache: @unchecked Sendable {
    let root: URL
    private let now: @Sendable () -> UInt64
    private let lock = NSLock()
    private var pins: [String: Set<String>] = [:]
    private var live: Set<String> = []
    /// Held on the marker for this instance's lifetime: references and live staging are known only
    /// here, so a second owner of the same root could clean up what this one is using.
    private var ownership: LifetimeLock?
    private struct Marker: Codable, Equatable {
        var owner = ArtifactCacheRecord.owner
        var version = 1
    }
    private var objects: String { root.path + "/objects" }
    private var staging: String { root.path + "/staging" }

    /// `root` must already be canonical, with an existing parent: resolve a linked storage root
    /// (BuildDrive is one) before passing it. An existing directory is used only if it is empty or
    /// carries this cache's marker, and only while no other cache instance, in this process or
    /// another, has it open.
    init(root: URL, now: @escaping @Sendable () -> UInt64 = { UInt64(Date().timeIntervalSince1970) }) throws {
        let path = root.path
        guard path.hasPrefix("/"), path != "/", root.standardizedFileURL.path == path else { throw ArtifactCacheFailure.root }
        var info = stat()
        if lstat(path, &info) != 0 {
            // Only the last component is created, and only beneath a parent that is itself canonical,
            // so a linked path can never make this cache write somewhere else.
            let parent = root.deletingLastPathComponent().path
            guard ArtifactTree.canonical(parent) == parent, mkdir(path, 0o700) == 0 else { throw ArtifactCacheFailure.root }
        }
        guard ArtifactTree.canonical(path) == path, ArtifactTree.isOwnedDirectory(path) else { throw ArtifactCacheFailure.root }
        let marker = path + "/owner.json"
        if lstat(marker, &info) == 0 {
            guard let bytes = try? ArtifactTree.bytes(marker, limit: 4096),
                  (try? JSONDecoder().decode(Marker.self, from: bytes)) == Marker() else { throw ArtifactCacheFailure.root }
        } else {
            guard (try? FileManager.default.contentsOfDirectory(atPath: path)) == [],
                  let bytes = try? JSONEncoder().encode(Marker()), Self.create(marker, bytes, mode: 0o600) else { throw ArtifactCacheFailure.root }
        }
        self.root = root; self.now = now
        for directory in [objects, staging] {
            if lstat(directory, &info) != 0 { guard mkdir(directory, 0o700) == 0 else { throw ArtifactCacheFailure.root } }
            guard ArtifactTree.isOwnedDirectory(directory) else { throw ArtifactCacheFailure.root }
        }
        do { ownership = try LifetimeLock(marker, O_RDONLY) }
        catch LifetimeLock.Refusal.held { throw ArtifactCacheFailure.occupied }
        catch { throw ArtifactCacheFailure.root }
    }

    private static func create(_ path: String, _ bytes: Data, mode: mode_t) -> Bool {
        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard descriptor >= 0 else { return false }
        defer { close(descriptor) }
        return bytes.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) } == bytes.count
    }

    // MARK: Objects

    func lookup(_ digest: ArtifactDigest) -> ArtifactCacheObject? {
        lock.lock(); defer { lock.unlock() }
        return owned(digest.sha256)
    }

    /// Only a directory named by a digest, holding this cache's own record for that digest, is an object.
    private func owned(_ name: String) -> ArtifactCacheObject? {
        let directory = objects + "/" + name
        guard let digest = try? ArtifactDigest(sha256: name), ArtifactTree.isOwnedDirectory(directory),
              ArtifactTree.isOwnedDirectory(directory + "/package"),
              let bytes = try? ArtifactTree.bytes(directory + "/record.json", limit: 65_536),
              let record = try? JSONDecoder().decode(ArtifactCacheRecord.self, from: bytes),
              record.version == 1, record.owner == ArtifactCacheRecord.owner, record.manifestDigest == digest else { return nil }
        return ArtifactCacheObject(record: record, package: URL(fileURLWithPath: directory + "/package", isDirectory: true))
    }

    private func names(_ directory: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []).sorted()
    }

    // MARK: Staging and publication

    /// A private directory for one transfer, with an `incoming` spool. Nothing in it is an object.
    func openStaging() throws -> URL {
        lock.lock(); defer { lock.unlock() }
        let name = UUID().uuidString
        let directory = staging + "/" + name
        guard mkdir(directory, 0o700) == 0, mkdir(directory + "/incoming", 0o700) == 0 else {
            ArtifactTree.remove(directory)
            throw ArtifactCacheFailure.storage
        }
        live.insert(name)
        return URL(fileURLWithPath: directory, isDirectory: true)
    }

    func discard(_ directory: URL) {
        lock.lock(); defer { lock.unlock() }
        guard live.remove(directory.lastPathComponent) != nil else { return }
        ArtifactTree.remove(staging + "/" + directory.lastPathComponent)
    }

    /// Moves a validated staging directory into place in one exclusive rename. If the object already
    /// exists the staged copy is discarded and the existing record is returned.
    func publish(_ directory: URL, record: ArtifactCacheRecord) throws -> (record: ArtifactCacheRecord, existed: Bool) {
        lock.lock(); defer { lock.unlock() }
        let name = directory.lastPathComponent
        let source = staging + "/" + name
        guard live.contains(name), directory.path == source else { throw ArtifactCacheFailure.storage }
        var stored = record
        stored.admittedAtSeconds = now()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let bytes = try? encoder.encode(stored), Self.create(source + "/record.json", bytes, mode: 0o400) else {
            throw ArtifactCacheFailure.storage
        }
        let destination = objects + "/" + record.manifestDigest.sha256
        guard renamex_np(source, destination, UInt32(RENAME_EXCL)) == 0 else {
            let existing = errno == EEXIST ? owned(record.manifestDigest.sha256) : nil
            live.remove(name)
            ArtifactTree.remove(source)
            guard let existing else { throw ArtifactCacheFailure.occupied }
            return (existing.record, true)
        }
        live.remove(name)
        chmod(destination, 0o500)
        return (stored, false)
    }

    // MARK: Active references

    /// An active reference keeps an object out of cleanup. References live for this service lifetime.
    func pin(_ digest: ArtifactDigest, owner: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !owner.isEmpty, owned(digest.sha256) != nil else { return false }
        pins[digest.sha256, default: []].insert(owner)
        return true
    }

    func unpin(_ digest: ArtifactDigest, owner: String) {
        lock.lock(); defer { lock.unlock() }
        pins[digest.sha256]?.remove(owner)
        if pins[digest.sha256]?.isEmpty == true { pins[digest.sha256] = nil }
    }

    func isPinned(_ digest: ArtifactDigest) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return pins[digest.sha256] != nil
    }

    /// Removes one owned, unreferenced object. A pinned or foreign entry is left alone.
    func evict(_ digest: ArtifactDigest) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard pins[digest.sha256] == nil, owned(digest.sha256) != nil else { return false }
        return removeOwned(digest.sha256)
    }

    /// The object leaves `objects/` in one rename before any of it is deleted.
    private func removeOwned(_ name: String) -> Bool {
        let source = objects + "/" + name
        let trash = staging + "/removing-" + UUID().uuidString
        chmod(source, 0o700)
        guard rename(source, trash) == 0 else { chmod(source, 0o500); return false }
        ArtifactTree.remove(trash)
        return true
    }

    // MARK: Cleanup

    /// Age first, then size, oldest first. Only this cache's unreferenced objects and its own
    /// abandoned staging directories are removed.
    func cleanup(_ policy: ArtifactCleanupPolicy) -> ArtifactCleanupReport {
        lock.lock(); defer { lock.unlock() }
        var report = ArtifactCleanupReport()
        for name in names(staging) where !live.contains(name) {
            ArtifactTree.remove(staging + "/" + name)
            report.staleStaging += 1
        }
        var records: [ArtifactCacheRecord] = []
        for name in names(objects) {
            if let object = owned(name) { records.append(object.record) } else { report.skippedUnowned += 1 }
        }
        records.sort { ($0.admittedAtSeconds, $0.manifestDigest.sha256) < ($1.admittedAtSeconds, $1.manifestDigest.sha256) }
        let time = now()
        var total = records.reduce(0) { $0 + $1.bytes }
        for record in records {
            let name = record.manifestDigest.sha256
            if pins[name] != nil { report.keptPinned.append(name); continue }
            let expired = time >= record.admittedAtSeconds && time - record.admittedAtSeconds > policy.maximumAgeSeconds
            if (expired || total > policy.maximumBytes) && removeOwned(name) {
                report.removed.append(name)
                total -= record.bytes
            } else { report.kept.append(name) }
        }
        report.remainingBytes = total
        return report
    }

    func snapshot() -> ArtifactCacheSnapshot {
        lock.lock(); defer { lock.unlock() }
        var snapshot = ArtifactCacheSnapshot()
        for name in names(objects) {
            if let object = owned(name) { snapshot.objects.append(object.record) } else { snapshot.unowned += 1 }
        }
        snapshot.bytes = snapshot.objects.reduce(0) { $0 + $1.bytes }
        snapshot.pinned = pins.keys.sorted()
        snapshot.staging = names(staging).count
        return snapshot
    }
}
