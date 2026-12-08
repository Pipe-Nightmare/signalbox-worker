import Darwin

// One owner's exclusive hold on a file, for as long as that owner lives.
//
// The journal and the artifact cache each allow one owner at a time, in this process or any other, and say so
// with a whole-file lock (`flock`) on a file of their own. That lock belongs to the open file, not to the
// descriptor: it lasts until every holder of that open file has let go. A child being started holds, for a
// moment, a copy of everything its parent has open, close-on-exec descriptors included, until it becomes the
// program it was started to be. So closing the descriptor did not always free the lock: with another thread
// starting a child at that moment, the next owner was refused as "held by another lifetime" when nobody held
// it (B-08).
//
// Two things stop that, and either is enough on its own:
//
// - The lock is released before the descriptor is closed. Releasing it frees it for everyone at once, whoever
//   else still has a copy of the descriptor. This is plain `flock` on every macOS, and it is what an owner that
//   goes in an orderly way relies on.
// - The descriptor is opened close-on-fork, so a child never gets a copy at all. That covers an owner that
//   goes without letting go, which is how a service process ends: the kernel closes its descriptors, and no
//   half-made child is left holding the lock. `O_CLOFORK` is public from the macOS 27 SDK. On the deployment
//   target, macOS 14, the same bit is the kernel's own and is not in the public headers, and `F_SETFD` there
//   does not take `FD_CLOFORK`; nothing here depends on an older kernel honouring it.
final class LifetimeLock: Sendable {
    enum Refusal: Error, Equatable {
        /// The file could not be opened.
        case unopened
        /// Another owner holds it.
        case held
    }
    private let descriptor: Int32

    /// Opens `path` with `flags`, never through a link, and takes its lock without waiting.
    init(_ path: String, _ flags: Int32, mode: mode_t = 0o600) throws {
        let descriptor = open(path, flags | O_NOFOLLOW | O_CLOEXEC | O_CLOFORK, mode)
        guard descriptor >= 0 else { throw Refusal.unopened }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { close(descriptor); throw Refusal.held }
        self.descriptor = descriptor
    }
    deinit {
        flock(descriptor, LOCK_UN)
        close(descriptor)
    }
}
