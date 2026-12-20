import Foundation
import Darwin

// Replacing a record so that a power loss cannot take it back (B-38).
//
// The recovery journal must be on disk before the effect it records happens (docs/RECOVERY.md). Writing a
// temporary file, `fsync` and a rename is not enough for that on macOS: `fsync` hands the bytes to the drive,
// which may still hold them in its own cache when the power goes, and the rename lives in the folder, which
// nothing flushed. A record written that way can come back after a power loss as the old one, or not at all.
// `fcntl(F_FULLFSYNC)` asks the drive to write its cache out, and the folder is flushed after the rename.

/// Replaces one file in a folder whole. When `replace` returns true the new bytes and the new name survive a
/// power loss; until the rename, the old file is untouched.
struct DurableFile: Sendable {
    /// The calls whose order makes a replacement durable. Production uses the system's own; tests record them.
    struct Calls: Sendable {
        /// `fcntl(descriptor, F_FULLFSYNC)`: writes the data out of the drive's own cache.
        var fullSync: @Sendable (_ descriptor: Int32) -> Int32
        /// `fsync(descriptor)`, for a file system that refuses `F_FULLFSYNC`.
        var sync: @Sendable (_ descriptor: Int32) -> Int32
        /// `renameat` within one folder.
        var rename: @Sendable (_ folder: Int32, _ from: String, _ to: String) -> Int32
    }

    static let system = DurableFile(calls: .init(fullSync: { fcntl($0, F_FULLFSYNC) }, sync: { fsync($0) },
                                                 rename: { renameat($0, $1, $0, $2) }))
    let calls: Calls

    /// Flushes a file or folder through to the drive: `F_FULLFSYNC`, or `fsync` when that fails.
    func flush(_ descriptor: Int32) -> Bool {
        calls.fullSync(descriptor) == 0 || calls.sync(descriptor) == 0
    }

    /// Writes `bytes` to a new private (0600) file named `temporary` in `folder`, flushes it, renames it over
    /// `name` and flushes `folder`. False when any step fails. A failure before the rename removes the temporary
    /// file and leaves `name` as it was. A failure flushing the folder comes after the rename: `name` then holds
    /// the new bytes, but they may not survive a power loss, so the caller must not act on them.
    func replace(in folder: Int32, _ name: String, temporary: String, with bytes: Data) -> Bool {
        let descriptor = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let flushed = Self.write(descriptor, bytes) && fchmod(descriptor, 0o600) == 0 && flush(descriptor)
        close(descriptor)
        guard flushed, calls.rename(folder, temporary, name) == 0 else { unlinkat(folder, temporary, 0); return false }
        return flush(folder)
    }

    private static func write(_ descriptor: Int32, _ bytes: Data) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + offset, bytes.count - offset) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}
