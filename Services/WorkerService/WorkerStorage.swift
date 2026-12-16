import Darwin
import Foundation

/// The only storage information exposed over the local, signed connection.
/// A missing location is unavailable. The journal never leaves the service.
struct WorkerStorageLocations: Codable, Equatable, Sendable {
    let cache: String?
    let arena: String?
    let evidence: String?
}

/// Established once per helper lifetime, independently of any menu or controller.
struct WorkerStorage: Sendable {
    let cache: URL?
    let arena: URL?
    let evidence: URL?
    let journal: URL?

    var locations: WorkerStorageLocations {
        .init(cache: cache?.path, arena: arena?.path, evidence: evidence?.path)
    }

    /// The working folder's name beneath the internal arena root.
    static let arenaName = "signalbox-worker"
    /// Where the verifier's execution adapter accepts a working folder, relative to the home folder
    /// (claude-config `UnitExecutionHost.swift`, `ownedUnitDirectory(_:internalArena:)`): canonical, private,
    /// strictly beneath this root and on the home folder's own volume. The pinned adapter refuses any other
    /// folder as `roots` before a test starts, whatever its permissions (B-22).
    static let internalArenaRoot = ["Build.noindex", "DerivedData", "adhoc"]

    /// `home` is the folder the adapter measures from: always the real one, except in tests.
    init(buildDrive: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive"),
         home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        arena = Self.arena(home: home)
        guard let path = ArtifactTree.canonical(buildDrive.path), path != "/",
              ArtifactTree.isOwnedDirectory(path) else {
            cache = nil; journal = nil; evidence = nil
            return
        }
        let drive = URL(fileURLWithPath: path, isDirectory: true)
        let service = Self.child("SignalboxWorker", under: drive, role: "service")
        cache = Self.child("cache", under: service, role: "cache")
        journal = Self.child("journal", under: service, role: "journal")
        let shared = Self.child("evidence", under: drive, role: nil)
        evidence = Self.child("SignalboxWorker", under: shared, role: "evidence")
    }

    /// The working folder: `signalbox-worker` beneath the internal arena root, created private. Each level
    /// is reached without following a link and must be this user's, and the folder must be on the home
    /// folder's volume, so the path handed to the adapter is the canonical one it checks. A missing level is
    /// made as an ordinary folder of this user; an existing one is never changed. Nil when any of that fails.
    static func arena(home: URL, name: String = WorkerStorage.arenaName) -> URL? {
        guard let path = ArtifactTree.canonical(home.path), path != "/", path == home.standardizedFileURL.path else { return nil }
        var homeInfo = stat()
        guard stat(path, &homeInfo) == 0 else { return nil }
        var parent = URL(fileURLWithPath: path, isDirectory: true)
        for level in internalArenaRoot {
            let base = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
            guard base >= 0 else { return nil }
            defer { close(base) }
            guard mkdirat(base, level, 0o755) == 0 || errno == EEXIST else { return nil }
            let fd = openat(base, level, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_dev == homeInfo.st_dev else { return nil }
            parent.appendPathComponent(level, isDirectory: true)
        }
        guard let arena = child(name, under: parent, role: "arena") else { return nil }
        var info = stat()
        guard lstat(arena.path, &info) == 0, info.st_dev == homeInfo.st_dev, ArtifactTree.canonical(arena.path) == arena.path else { return nil }
        return arena
    }

    /// Create only a direct child. Bind its role to the directory itself, leaving
    /// the cache empty for ArtifactCache's own marker, lifetime lock and pins.
    /// The shared evidence parent belongs to BuildDrive and is never marked.
    private static func child(_ name: String, under parent: URL?, role: String?) -> URL? {
        guard let parent else { return nil }
        let base = open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard base >= 0 else { return nil }
        defer { close(base) }
        let created = mkdirat(base, name, 0o700) == 0
        guard created || errno == EEXIST else { return nil }
        let fd = openat(base, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(),
              info.st_mode & 0o722 == 0o700 else { return nil }
        if let role {
            guard info.st_mode & 0o077 == 0 else { return nil }
            let attribute = "com.signalbox.worker.storage-v1"
            let expected = Array(role.utf8)
            if created && fsetxattr(fd, attribute, expected, expected.count, 0, XATTR_CREATE) != 0 { return nil }
            var actual = [UInt8](repeating: 0, count: expected.count)
            guard fgetxattr(fd, attribute, &actual, expected.count, 0, 0) == expected.count,
                  actual == expected else { return nil }
        }
        return parent.appendingPathComponent(name, isDirectory: true)
    }
}
