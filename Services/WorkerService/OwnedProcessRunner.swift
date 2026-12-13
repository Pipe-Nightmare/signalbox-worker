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
//
// The same rule covers a process recorded by an earlier run of this service (`OwnedProcessInspector`, below):
// it is signalled only while the kernel still gives it the start time that was recorded.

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
    fileprivate static func start(_ pid: Int32) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid(), info.pbi_start_tvsec > 0 else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }
    fileprivate static func groupEmpty(_ group: Int32) -> Bool { kill(-group, 0) != 0 && errno == ESRCH }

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

/// What this Mac says now about a process this service once recorded as an attempt's own.
enum OwnedProcessState: String, Codable, Sendable, CaseIterable {
    /// No process has that number, or what is left of it runs nothing.
    case gone
    /// The recorded process, still there: same number, same start, this user's.
    case running
    /// The number now belongs to a different process. The recorded one is gone and this one is a stranger.
    case replaced
    /// This Mac would not say.
    case unknown
    var label: String {
        switch self {
        case .gone: "Owned process stopped"
        case .running: "Owned process still running"
        case .replaced: "Process number reused — nothing stopped"
        case .unknown: "Owned process state unknown"
        }
    }
}

protocol OwnedProcessInspecting: Sendable {
    func state(_ process: OwnedProcessRecord) -> OwnedProcessState
    /// A departed leader can leave an occupied group behind. Never signal it.
    func groupEmpty(_ process: OwnedProcessRecord) -> Bool
    /// Stops the group the recorded process leads, only while it is provably still that process. True when
    /// the process is gone and nothing is left in its group.
    func stopGroup(_ process: OwnedProcessRecord) -> Bool
}

/// The kernel's own answer. Nothing is found by name, and nothing is signalled that is not the recorded
/// process leading its own group.
struct OwnedProcessInspector: OwnedProcessInspecting {
    /// How long a stopped group gets to leave before the next step.
    var grace: TimeInterval = 2

    /// A running process of this user as it would be recorded.
    static func record(of pid: Int32) -> OwnedProcessRecord? {
        OwnedProcessRunner.start(pid).map { .init(processID: pid, startMicroseconds: $0) }
    }

    func state(_ process: OwnedProcessRecord) -> OwnedProcessState {
        // Numbers at or below one are the kernel and launchd, never anything this service started.
        guard process.processID > 1 else { return .unknown }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        errno = 0
        guard proc_pidinfo(process.processID, PROC_PIDTBSDINFO, 0, &info, size) == size else { return errno == ESRCH ? .gone : .unknown }
        // A zombie (status 5) has exited and only waits to be collected.
        guard info.pbi_status != 5 else { return .gone }
        guard info.pbi_uid == getuid(), info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec == process.startMicroseconds else { return .replaced }
        return .running
    }

    func groupEmpty(_ process: OwnedProcessRecord) -> Bool {
        process.processID > 1 && OwnedProcessRunner.groupEmpty(process.processID)
    }

    func stopGroup(_ process: OwnedProcessRecord) -> Bool {
        let pid = process.processID
        switch state(process) {
        case .replaced, .unknown: return false
        // Once the leader is gone its number may lead someone else's group, so nothing is signalled.
        case .gone: return OwnedProcessRunner.groupEmpty(pid)
        case .running: break
        }
        // Only a leader of its own group, and never this service or the group this service runs in.
        guard pid != getpid(), getpgid(pid) == pid, getpgid(getpid()) != pid else { return false }
        for signal in [SIGTERM, SIGKILL] {
            // Checked again before each signal: the process must still be the recorded one.
            guard state(process) == .running, getpgid(pid) == pid else { break }
            kill(-pid, signal)
            let until = Date().addingTimeInterval(grace)
            while state(process) == .running, Date() < until { Thread.sleep(forTimeInterval: 0.01) }
        }
        guard state(process) == .gone else { return false }
        let until = Date().addingTimeInterval(grace)
        var empty = OwnedProcessRunner.groupEmpty(pid)
        while !empty, Date() < until { Thread.sleep(forTimeInterval: 0.01); empty = OwnedProcessRunner.groupEmpty(pid) }
        return empty
    }
}
