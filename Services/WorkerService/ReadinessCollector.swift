import Foundation
import CryptoKit
import IOKit.ps
import Darwin
import SignalboxCore

struct ReadinessPolicy: Codable, Equatable, Sendable {
    var architecture: String
    var xcodeVersion: String
    var xcodeBuild: String
    var runtimeIdentifier: String
    var runtimeBuild: String
    var modelIdentifier: String
    var minimumStorageBytes: UInt64 = 10_000_000_000
}
struct LeaseReadiness: Codable, Equatable, Sendable {
    let available: Bool
    let occupied: UInt32
    let source: String
}
/// Only the authoritative adapter may interpret claims. Unavailable is never free.
protocol LeaseReadinessObserving: Sendable { func observe() throws -> LeaseReadiness }
struct UnavailableLeaseObserver: LeaseReadinessObserving {
    func observe() throws -> LeaseReadiness { throw ReadinessFailure.unavailable }
}
enum ReadinessFailure: Error { case unavailable }
struct HostReadiness: Codable, Equatable, Sendable {
    var capabilities: WorkerCapabilities?
    var externalPower: Bool?
    var pressureNormal: Bool?
    var awake: Bool? = true
    var loggedIn: Bool? = true
    var issues: [String] = []
}
protocol HostReadinessObserving: Sendable { func observe() -> HostReadiness }
struct ReadinessReport: Codable, Equatable, Sendable {
    let host: HostReadiness
    let lease: LeaseReadiness?
    let batteryAllowed: Bool
    let blockers: [String]
    var eligible: Bool { blockers.isEmpty }
}
struct ReadinessCollector: Sendable {
    let host: any HostReadinessObserving
    let leases: any LeaseReadinessObserving
    func collect(policy: ReadinessPolicy?, batteryAllowed: Bool, awake: Bool = true, loggedIn: Bool = true) -> ReadinessReport {
        let observation = host.observe()
        let lease = try? leases.observe()
        var blockers = observation.issues
        if policy == nil { blockers.append("Required environment not configured") }
        if let capabilities = observation.capabilities, let policy {
            if capabilities.architecture != policy.architecture { blockers.append("Architecture mismatch") }
            if capabilities.xcodeVersion != policy.xcodeVersion || capabilities.xcodeBuild != policy.xcodeBuild { blockers.append("Xcode mismatch") }
            if !capabilities.simulators.contains(where: { $0.runtimeIdentifier == policy.runtimeIdentifier && $0.runtimeBuild == policy.runtimeBuild && $0.modelIdentifiers.contains(policy.modelIdentifier) }) { blockers.append("Required simulator runtime missing") }
            if capabilities.availableStorageBytes < policy.minimumStorageBytes { blockers.append("Storage too low") }
            if capabilities.verifierVersion.isEmpty { blockers.append("Required tools missing") }
        } else if observation.capabilities == nil { blockers.append("Capabilities unavailable") }
        if lease == nil || lease?.available != true { blockers.append("Lease observation unavailable") }
        else if lease!.occupied > 0 { blockers.append("Simulator capacity occupied") }
        if observation.pressureNormal != true { blockers.append("Memory pressure blocks new work") }
        if observation.externalPower == nil { blockers.append("Power state unavailable") }
        else if observation.externalPower == false && !batteryAllowed { blockers.append("Connect external power") }
        if observation.awake != true || !awake { blockers.append("Worker sleeping") }
        if observation.loggedIn != true || !loggedIn { blockers.append("Execution user unavailable") }
        return .init(host: observation, lease: lease, batteryAllowed: batteryAllowed,
                     blockers: Array(Set(blockers)).sorted())
    }
}

/// Narrow read-only filesystem adapter. Missing roots and unreadable inventories are errors,
/// never created directories or empty-success inventory. No build, simctl, lease or cleanup call.
struct NativeHostReadinessObserver: HostReadinessObserving {
    var developerDirectory: URL? = nil
    var runtimeRoots: [URL] = [URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Profiles/Runtimes"), URL(fileURLWithPath: "/Library/Developer/CoreSimulator/Volumes")]
    var storageRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive")
    var verifier = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/scripts/verify-app.sh")
    func observe() -> HostReadiness {
        var result = HostReadiness()
        result.externalPower = Self.externalPower()
        let console = try? FileManager.default.attributesOfItem(atPath: "/dev/console")
        result.loggedIn = (console?[.ownerAccountID] as? NSNumber).map { $0.uint32Value == getuid() }
        var pressure: Int32 = 0; var pressureSize = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pressureSize, nil, 0) == 0 { result.pressureNormal = pressure == 1 }
        else { result.issues.append("Memory observation unavailable") }
        do {
            let developer: URL
            if let developerDirectory { developer = developerDirectory }
            else {
                let task = Process(); let pipe = Pipe()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select"); task.arguments = ["-p"]
                task.standardOutput = pipe; task.standardError = FileHandle.nullDevice
                try task.run(); let bytes = pipe.fileHandleForReading.readDataToEndOfFile(); task.waitUntilExit()
                guard task.terminationStatus == 0, let path = String(data: bytes, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/") else { throw ReadinessFailure.unavailable }
                developer = URL(fileURLWithPath: path)
            }
            let info = try Self.plist(developer.deletingLastPathComponent().appendingPathComponent("Info.plist"))
            let version = try Self.plist(developer.deletingLastPathComponent().appendingPathComponent("version.plist"))
            guard let xcode = info["CFBundleShortVersionString"] as? String, let build = version["ProductBuildVersion"] as? String else { throw ReadinessFailure.unavailable }
            let tool = developer.appendingPathComponent("usr/bin/xctest")
            guard FileManager.default.isExecutableFile(atPath: tool.path), FileManager.default.isExecutableFile(atPath: verifier.path) else { throw ReadinessFailure.unavailable }
            let verifierHash = SHA256.hash(data: try Data(contentsOf: verifier)).map { String(format: "%02x", $0) }.joined()
            let disk = try FileManager.default.attributesOfFileSystem(forPath: storageRoot.path)
            guard let free = disk[.systemFreeSize] as? NSNumber else { throw ReadinessFailure.unavailable }
            var simulators: [SimulatorCapability] = []
            for root in runtimeRoots {
                do {
                    let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                    // Legacy standalone runtimes or modern mounted runtime volumes.
                    for entry in entries {
                        let candidates: [URL]
                        if entry.pathExtension == "simruntime" { candidates = [entry] }
                        else {
                            let nested = entry.appendingPathComponent("Library/Developer/CoreSimulator/Profiles/Runtimes")
                            candidates = try FileManager.default.contentsOfDirectory(at: nested, includingPropertiesForKeys: nil).filter { $0.pathExtension == "simruntime" }
                        }
                        for runtime in candidates {
                            let p = try Self.plist(runtime.appendingPathComponent("Contents/Info.plist"))
                            guard let identifier = p["CFBundleIdentifier"] as? String,
                                  let runtimeBuild = p["ProductBuildVersion"] as? String else { throw ReadinessFailure.unavailable }
                            let profile = try Self.plist(runtime.appendingPathComponent("Contents/Resources/profile.plist"))
                            guard let models = profile["SupportedDeviceTypes"] as? [[String: Any]] else { throw ReadinessFailure.unavailable }
                            let ids = models.compactMap { $0["identifier"] as? String }
                            guard ids.count == models.count else { throw ReadinessFailure.unavailable }
                            simulators.append(.init(runtimeIdentifier: identifier, runtimeBuild: runtimeBuild, modelIdentifiers: ids.sorted()))
                        }
                    }
                } catch { result.issues.append("Runtime inventory incomplete") }
            }
            var system = utsname(); uname(&system)
            let architecture = withUnsafePointer(to: &system.machine) { ptr in ptr.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            var osBuild = [CChar](repeating: 0, count: 256); var size = osBuild.count
            guard sysctlbyname("kern.osversion", &osBuild, &size, nil, 0) == 0 else { throw ReadinessFailure.unavailable }
            result.capabilities = .init(architecture: architecture, operatingSystemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                operatingSystemBuild: String(cString: osBuild), xcodeVersion: xcode, xcodeBuild: build,
                simulators: simulators.sorted { $0.runtimeIdentifier < $1.runtimeIdentifier }, verifierVersion: verifierHash,
                protocolVersion: .init(major: 1, minor: 0), availableStorageBytes: free.uint64Value,
                capacities: [.init(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit])
        } catch { result.issues.append("Required tools or storage unavailable") }
        return result
    }
    static func plist(_ url: URL) throws -> [String: Any] {
        guard let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any] else { throw ReadinessFailure.unavailable }
        return value
    }
    static func externalPower() -> Bool? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return nil }
        return (type as String) == kIOPSACPowerValue
    }
}
