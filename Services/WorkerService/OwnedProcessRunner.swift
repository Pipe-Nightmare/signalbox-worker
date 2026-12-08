import Foundation
import Darwin

// Runs one fixed command in its own process group and keeps what it printed.
//
// The Worker starts very little itself. The test run belongs to the verifier's execution adapter, which
// owns that process group. What is left to the native owner is stopping the one simulator an attempt
// reserved, so the lease backend can confirm it is down and free the place. This file is that and
// nothing wider: no shell, no caller-supplied executable or argument, no inherited environment.
//
// Stopping is limited to what this runner can prove is its own. While the leader it started is still
// alive with the start time it recorded, its group is signalled. Once the leader is gone its number
// may belong to something else, so nothing more is signalled and anything left is reported instead.
// The log is created new, kept whatever happens, and never removed here.

/// The whole vocabulary. Only this file can make one.
struct OwnedCommand: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    fileprivate init(executable: String, arguments: [String]) { self.executable = executable; self.arguments = arguments }
    /// Shut down the one simulator an attempt reserved, named by its exact identifier.
    static func simulatorShutdown(_ udid: UUID) -> OwnedCommand {
        .init(executable: "/usr/bin/xcrun", arguments: ["simctl", "shutdown", udid.uuidString])
    }
#if DEBUG
    /// Debug builds only, for exercising group ownership with a harmless stand-in process.
    static func standIn(_ executable: String, _ arguments: [String]) -> OwnedCommand { .init(executable: executable, arguments: arguments) }
#endif
}

enum OwnedProcessFailure: Error, Equatable { case evidence, launch, group }

struct OwnedProcessOutcome: Equatable, Sendable {
    /// The command's own exit status, or nil when it was stopped or killed by a signal.
    let exitStatus: Int32?
    /// It passed its bound and this runner stopped it.
    let stopped: Bool
    /// Nothing is left running in the group it started.
    let groupGone: Bool
    /// It printed more than the log keeps.
    let truncated: Bool
}

final class OwnedProcessRunner: Sendable {
    static let outputLimit = 1024 * 1024
    private let grace: TimeInterval
    /// `grace` is how long a stopped group gets to leave before the next step.
    init(grace: TimeInterval = 2) { self.grace = grace }

    private final class Output: @unchecked Sendable {
        private let lock = NSLock(); private var over = false
        var truncated: Bool { lock.lock(); defer { lock.unlock() }; return over }
        func overflow() { lock.lock(); over = true; lock.unlock() }
    }
    private static func start(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(), info.pbi_start_tvsec > 0 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
    private static func groupEmpty(_ group: Int32) -> Bool { kill(-group, 0) != 0 && errno == ESRCH }

    /// Blocks until the command ends or `timeout` passes. `log` must not exist; it is created private
    /// and receives at most `outputLimit` bytes of the command's output.
    func run(_ command: OwnedCommand, log: URL, timeout: TimeInterval) throws -> OwnedProcessOutcome {
        let descriptor = open(log.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw OwnedProcessFailure.evidence }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: command.executable)
        process.arguments = command.arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C",
                               "HOME": FileManager.default.homeDirectoryForCurrentUser.path]
        process.standardInput = FileHandle.nullDevice; process.standardOutput = pipe; process.standardError = pipe
        do { try process.run() } catch { throw OwnedProcessFailure.launch }
        let pid = process.processIdentifier, started = Self.start(pid)
        let output = Output(), drained = DispatchGroup()
        drained.enter()
        DispatchQueue.global(qos: .utility).async {
            defer { drained.leave() }
            var kept = 0
            while let block = try? pipe.fileHandleForReading.read(upToCount: 65_536), !block.isEmpty {
                let room = max(0, Self.outputLimit - kept)
                if room > 0, (try? handle.write(contentsOf: block.prefix(room))) != nil { kept += min(room, block.count) }
                if block.count > room { output.overflow() }
            }
        }
        // Foundation gives a child its own group on macOS. Wait for that to be visible, and never
        // treat the group this service itself runs in as the child's.
        var owned = false
        for _ in 0..<200 where process.isRunning {
            if getpgid(pid) == pid, getpgid(getpid()) != pid { owned = true; break }
            Thread.sleep(forTimeInterval: 0.005)
        }
        if process.isRunning, !owned {
            // Only the exact process this runner started; its group is not known to be its own.
            if started != nil, Self.start(pid) == started { kill(pid, SIGKILL) }
            process.waitUntilExit(); _ = drained.wait(timeout: .now() + grace)
            throw OwnedProcessFailure.group
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        var stopped = false
        if process.isRunning {
            stopped = true
            for signal in [SIGTERM, SIGKILL] {
                // Signalled only while the leader is provably the one started here.
                guard process.isRunning, started != nil, Self.start(pid) == started, getpgid(pid) == pid else { break }
                kill(-pid, signal)
                let until = Date().addingTimeInterval(grace)
                while process.isRunning, Date() < until { Thread.sleep(forTimeInterval: 0.01) }
            }
        }
        if !process.isRunning { _ = drained.wait(timeout: .now() + grace) }
        let exited = !process.isRunning
        var gone = false
        if exited {
            let until = Date().addingTimeInterval(grace)
            repeat { gone = Self.groupEmpty(pid); if !gone { Thread.sleep(forTimeInterval: 0.01) } } while !gone && Date() < until
        }
        let clean = exited && !stopped && process.terminationReason == .exit
        return .init(exitStatus: clean ? process.terminationStatus : nil, stopped: stopped, groupGone: gone, truncated: output.truncated)
    }
}

/// Stops the one simulator an attempt reserved. Nothing else on this Mac is ever stopped through it.
protocol OwnedSimulatorStopping: Sendable {
    /// True when the stop command ran to its own end. Whether the simulator is really down is the
    /// lease backend's to confirm, not this answer's.
    func shutdown(_ udid: UUID, log: URL) -> Bool
}

struct SimulatorShutdown: OwnedSimulatorStopping {
    var timeout: TimeInterval = 60
    func shutdown(_ udid: UUID, log: URL) -> Bool {
        guard let outcome = try? OwnedProcessRunner().run(.simulatorShutdown(udid), log: log, timeout: timeout) else { return false }
        return outcome.exitStatus != nil && outcome.groupGone
    }
}
