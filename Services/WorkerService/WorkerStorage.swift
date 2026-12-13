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

    init(buildDrive: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive")) {
        guard let path = ArtifactTree.canonical(buildDrive.path), path != "/",
              ArtifactTree.isOwnedDirectory(path) else {
            cache = nil; arena = nil; journal = nil; evidence = nil
            return
        }
        let drive = URL(fileURLWithPath: path, isDirectory: true)
        let service = Self.child("SignalboxWorker", under: drive, role: "service")
        cache = Self.child("cache", under: service, role: "cache")
        arena = Self.child("arena", under: service, role: "arena")
        journal = Self.child("journal", under: service, role: "journal")
        let shared = Self.child("evidence", under: drive, role: nil)
        evidence = Self.child("SignalboxWorker", under: shared, role: "evidence")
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
