import Foundation
import CryptoKit
import IOKit.ps
import Darwin
import SignalboxCore

struct LeaseReadiness: Codable, Equatable, Sendable {
    let available: Bool
    let occupied: UInt32
    let source: String
    var sourceObservedAt: Double? = nil
    var sourceStatus: String = "available"
    var status: SourceStatus = .current
    var sourceStates: [String: String] = [:]
    var blockers: [String] = []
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
    var sdks: [String] = []
}
protocol HostReadinessObserving: Sendable { func observe() -> HostReadiness }
typealias ReadinessReport = SignalboxCore.ReadinessReport
extension SignalboxCore.ReadinessReport {
    var eligible: Bool { advice == .ready && blockers.isEmpty }
}
extension ReadinessBlocker {
    var label: String {
        switch self {
        case .requirementsUnknown: "Required environment not configured"
        case .environmentMismatch: "Environment mismatch"
        case .capabilitiesUnavailable: "Capabilities unavailable"
        case .runtimeInventoryIncomplete: "Runtime inventory incomplete"
        case .toolsUnavailable: "Required tools missing"
        case .storageUnavailable: "Required tools or storage unavailable"
        case .storageLow: "Storage too low"
        case .leaseUnavailable: "Lease observation unavailable"
        case .capacityOccupied: "Simulator capacity occupied"
        case .pressure, .pressureUnknown: "Memory pressure blocks new work"
        case .externalPowerRequired: "Connect external power"
        case .powerUnknown: "Power state unavailable"
        case .sleeping: "Worker sleeping"
        case .presenceUnknown, .executionUserUnavailable: "Execution user unavailable"
        case .paused: "Paused"
        case .draining: "Draining"
        }
    }
}
/// What the observers saw, before any policy is applied to it.
struct ReadinessObservation: Sendable {
    let host: HostReadiness
    let lease: LeaseReadiness?
}
struct ReadinessCollector: Sendable {
    let host: any HostReadinessObserving
    let leases: any LeaseReadinessObserving
    /// The slow half. The real observers start child processes and wait for them, so a caller
    /// with anything else to do on its thread runs this somewhere else.
    func observe() -> ReadinessObservation { .init(host: host.observe(), lease: try? leases.observe()) }
    func collect(policy: ReadinessRequirements?, batteryAllowed: Bool, awake: Bool = true, loggedIn: Bool = true, admission: AttemptAdmission = .accepting,
                 leaseObserved: ((LeaseReadiness?) -> Void)? = nil) -> ReadinessReport {
        let observed = observe()
        leaseObserved?(observed.lease)
        return report(observed, policy: policy, batteryAllowed: batteryAllowed, awake: awake, loggedIn: loggedIn, admission: admission)
    }
    /// The quick half: no probe and no I/O, only what an observation means under this policy. `admission`
    /// is what someone at this Mac asked of new work; a pause or a stop is a blocker like any other, so the
    /// Studio is told and new simulator requests are refused for it.
    func report(_ observed: ReadinessObservation, policy: ReadinessRequirements?, batteryAllowed: Bool, awake: Bool = true, loggedIn: Bool = true,
                admission: AttemptAdmission = .accepting) -> ReadinessReport {
        let observation = observed.host, lease = observed.lease
        var blockers: [ReadinessBlocker] = observation.issues.map {
            $0 == "Runtime inventory incomplete" ? .runtimeInventoryIncomplete : $0 == "Memory observation unavailable" ? .pressureUnknown : .toolsUnavailable
        }
        if policy == nil { blockers.append(.requirementsUnknown) }
        if let capabilities = observation.capabilities, let policy {
            let expected = policy.environment
            if capabilities.architecture != expected.architecture || capabilities.xcodeVersion != expected.xcodeVersion || capabilities.xcodeBuild != expected.xcodeBuild || capabilities.verifierVersion != expected.verifierVersion || capabilities.protocolVersion.major != expected.protocolMajor || !observation.sdks.contains(expected.sdk) || !capabilities.allowedWorkKinds.contains(policy.workKind) {
                blockers.append(.environmentMismatch)
            }
            if !capabilities.simulators.contains(where: { $0.runtimeIdentifier == expected.runtimeIdentifier && $0.runtimeBuild == expected.runtimeBuild && $0.modelIdentifiers.contains(expected.modelIdentifier ?? "") }) { blockers.append(.environmentMismatch) }
            if capabilities.availableStorageBytes < policy.minimumStorageBytes { blockers.append(.storageLow) }
            if capabilities.verifierVersion.isEmpty { blockers.append(.toolsUnavailable) }
        } else if observation.capabilities == nil { blockers.append(.capabilitiesUnavailable) }
        if lease?.available != true { blockers.append(.leaseUnavailable) }
        if let lease, lease.occupied > 0 { blockers.append(.capacityOccupied) }
        if observation.pressureNormal != true { blockers.append(observation.pressureNormal == nil ? .pressureUnknown : .pressure) }
        if observation.externalPower == nil { blockers.append(.powerUnknown) }
        else if observation.externalPower == false && !batteryAllowed { blockers.append(.externalPowerRequired) }
        if observation.awake != true || !awake { blockers.append(.sleeping) }
        if observation.loggedIn != true || !loggedIn { blockers.append(.executionUserUnavailable) }
        if admission == .paused { blockers.append(.paused) }
        if admission == .draining { blockers.append(.draining) }
        let unique = Array(Set(blockers)).sorted { $0.rawValue < $1.rawValue }
        return .init(requirements: policy, capabilities: observation.capabilities,
            runtimeInventoryComplete: !observation.issues.contains("Runtime inventory incomplete"),
            externalPower: observation.externalPower, pressureNormal: observation.pressureNormal,
            awake: observation.awake.map { $0 && awake }, executionUserAvailable: observation.loggedIn.map { $0 && loggedIn },
            batteryAllowed: batteryAllowed, lease: lease?.occupied ?? 0 > 0 ? .occupied : lease?.available == true ? .available : .unknown,
            advice: unique.isEmpty ? .ready : .blocked, blockers: unique)
    }
}

/// Narrow read-only filesystem adapter. Missing roots and unreadable inventories are errors,
/// never created directories or empty-success inventory. No build, simctl, lease or cleanup call.
struct NativeHostReadinessObserver: HostReadinessObserving {
    var developerDirectory: URL? = nil
    var runtimeRoots: [URL]? = nil
    var runtimeProbe: @Sendable () throws -> Data = { try ReadOnlyProbe.run(.runtimes) }
    /// The selected developer directory, asked of `xcode-select` under the same time limit as the
    /// other probes, so one that never returns cannot stop every later observation (B-07).
    var developerProbe: @Sendable () throws -> Data = { try ReadOnlyProbe.run(.developerDirectory) }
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
                guard let path = String(data: try developerProbe(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), path.hasPrefix("/") else { throw ReadinessFailure.unavailable }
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
            if let runtimeRoots {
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
            } else {
                do { simulators = try Self.runtimeCapabilities(runtimeProbe()) }
                catch { result.issues.append("Runtime inventory incomplete") }
            }
            let sdkRoot = developer.appendingPathComponent("Platforms/iPhoneSimulator.platform/Developer/SDKs")
            if let sdks = try? FileManager.default.contentsOfDirectory(at: sdkRoot, includingPropertiesForKeys: nil) {
                result.sdks = sdks.compactMap { sdk in
                    guard let metadata = try? Self.plist(sdk.appendingPathComponent("SDKSettings.plist")) else { return nil }
                    return metadata["CanonicalName"] as? String
                }
            }
            var system = utsname(); uname(&system)
            let architecture = withUnsafePointer(to: &system.machine) { ptr in ptr.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) } }
            var osBuild = [CChar](repeating: 0, count: 256); var size = osBuild.count
            guard sysctlbyname("kern.osversion", &osBuild, &size, nil, 0) == 0 else { throw ReadinessFailure.unavailable }
            result.capabilities = .init(architecture: architecture, operatingSystemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                operatingSystemBuild: String(cString: osBuild), xcodeVersion: xcode, xcodeBuild: build,
                simulators: simulators.sorted { $0.runtimeIdentifier < $1.runtimeIdentifier }, verifierVersion: verifierHash,
                protocolVersion: .init(major: 1, minor: 2), availableStorageBytes: free.uint64Value,
                capacities: [.init(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit])
        } catch { result.issues.append("Required tools or storage unavailable") }
        return result
    }
    static func runtimeCapabilities(_ bytes: Data) throws -> [SimulatorCapability] {
        struct Inventory: Decodable { let runtimes: [Runtime] }
        struct Runtime: Decodable {
            struct Model: Decodable { let identifier: String }
            let identifier: String
            let buildversion: String
            let isAvailable: Bool
            let supportedDeviceTypes: [Model]?
        }
        let inventory = try JSONDecoder().decode(Inventory.self, from: bytes)
        var seen = Set<String>()
        return try inventory.runtimes.filter(\.isAvailable).map { runtime in
            guard !runtime.identifier.isEmpty, !runtime.buildversion.isEmpty,
                  seen.insert(runtime.identifier).inserted, let models = runtime.supportedDeviceTypes,
                  !models.isEmpty, models.allSatisfy({ !$0.identifier.isEmpty }) else { throw ReadinessFailure.unavailable }
            return .init(runtimeIdentifier: runtime.identifier, runtimeBuild: runtime.buildversion, modelIdentifiers: models.map(\.identifier).sorted())
        }.sorted { $0.runtimeIdentifier < $1.runtimeIdentifier }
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

/// Closed read-only command vocabulary. No caller shell, boot, build or mutable lease API.
enum ReadOnlyProbe {
    enum Query {
        case platformIdentity, bootSession
        case developerDirectory
        case runtimes
        case worker(root: URL, machine: UUID?, session: UUID?, sequence: UInt64)
    }
    private final class Child: @unchecked Sendable {
        let process = Process()
        let lock = NSLock()
        var expired = false
        func expire() {
            lock.lock(); defer { lock.unlock() }
            guard process.isRunning else { return }
            expired = true
            // Only this probe's direct child; never a shared command-name signal.
            kill(process.processIdentifier, SIGKILL)
        }
        var timedOut: Bool { lock.lock(); defer { lock.unlock() }; return expired }
    }
    /// How long any probe may run before its child is killed and the probe fails.
    static let deadline: TimeInterval = 25
    static func run(_ query: Query) throws -> Data {
        switch query {
        case .platformIdentity:
            return try run("/usr/sbin/ioreg", ["-a", "-rd1", "-c", "IOPlatformExpertDevice"])
        case .bootSession:
            return try run("/usr/sbin/sysctl", ["-n", "kern.bootsessionuuid"])
        case .developerDirectory:
            return try run("/usr/bin/xcode-select", ["-p"])
        case .runtimes:
            return try run("/usr/bin/xcrun", ["simctl", "list", "runtimes", "--json"])
        case .worker(let root, let machine, let session, let sequence):
            var args = ["-B", root.appendingPathComponent("scripts/verification-fleet.py").path, "--mode", "worker", "--sequence", String(sequence)]
            if let machine, let session { args += ["--machine-id", machine.uuidString, "--boot-id", session.uuidString] }
            return try run("/usr/bin/python3", args)
        }
    }
    /// The one bounded child run behind every query. The service reaches it only through `Query`;
    /// tests start another executable here only to stand in for a probe that never returns.
    static func run(_ executable: String, _ arguments: [String], deadline: TimeInterval = deadline) throws -> Data {
        let child = Child(); let pipe = Pipe()
        child.process.executableURL = URL(fileURLWithPath: executable)
        child.process.arguments = arguments
        child.process.environment = ProcessInfo.processInfo.environment.merging(["LC_ALL": "C", "PYTHONDONTWRITEBYTECODE": "1"]) { _, new in new }
        child.process.standardOutput = pipe; child.process.standardError = FileHandle.nullDevice
        try child.process.run()
        let timeout = DispatchWorkItem { child.expire() }
        DispatchQueue.global().asyncAfter(deadline: .now() + deadline, execute: timeout)
        defer { timeout.cancel(); if child.process.isRunning { child.expire() }; child.process.waitUntilExit() }
        var data = Data()
        while let chunk = try pipe.fileHandleForReading.read(upToCount: min(65_536, 1_048_577 - data.count)), !chunk.isEmpty {
            data += chunk
            guard data.count <= 1_048_576 else { throw ReadinessFailure.unavailable }
        }
        child.process.waitUntilExit()
        guard !child.timedOut, child.process.terminationStatus == 0 else { throw ReadinessFailure.unavailable }
        return data
    }
}

/// Consumes the mature owner's versioned observation; never parses its private state or derives policy.
final class AuthoritativeLeaseObserver: LeaseReadinessObserving, @unchecked Sendable {
    static let sourceRevision = "8980eb8986f345fbf4f10a272e82b7bc41b8f12e"
    static let sourceHash = "396a97357bdc76ff6f2f56679d20184d7fd20ad82319a5c02352df46ea5f140d"
    let root: URL
    private struct Identity: Equatable {
        let machine: UUID
        let session: UUID
    }
    private let enrollment: URL?
    private let fixtureIdentity: Identity?
    private var lastIdentity: Identity?
    // The backend uses kern.boottime text for ownership. This observation needs a UUID.
    private func identity() -> Identity? {
        guard let enrollment else { return fixtureIdentity }
        guard let record = try? WorkerEnrollment.read(enrollment),
              let platform = try? PropertyListSerialization.propertyList(
                from: probe(.platformIdentity), format: nil) as? [[String: Any]],
              let name = platform.first?["IOPlatformUUID"] as? String, name == record.machine_id,
              let machine = UUID(uuidString: name),
              let boot = try? probe(.bootSession),
              let session = UUID(uuidString: String(decoding: boot, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Identity(machine: machine, session: session)
    }

    private let probe: @Sendable (ReadOnlyProbe.Query) throws -> Data
    private let sourceDigest: @Sendable (URL) throws -> String
    private let lock = NSLock()
    private var sequence: UInt64 = 0
    private var lastGood: LeaseReadiness?
    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"),
         enrollment: URL? = nil, machine: UUID? = nil, session: UUID? = nil,
         probe: @escaping @Sendable (ReadOnlyProbe.Query) throws -> Data = { try ReadOnlyProbe.run($0) },
         sourceDigest: @escaping @Sendable (URL) throws -> String = { root in
             SHA256.hash(data: try Data(contentsOf: root.appendingPathComponent("scripts/simulator-lease.py"))).map { String(format: "%02x", $0) }.joined()
         }) {
        self.root = root; self.enrollment = enrollment
        if let machine, let session { fixtureIdentity = Identity(machine: machine, session: session) }
        else { fixtureIdentity = nil }
        self.probe = probe; self.sourceDigest = sourceDigest
    }
    func observe() throws -> LeaseReadiness {
        lock.lock(); defer { lock.unlock() }
        let current = identity()
        if current != lastIdentity { lastGood = nil; lastIdentity = current }
        let machine = current?.machine, session = current?.session
        do {
            guard try sourceDigest(root) == Self.sourceHash,
                  sequence < UInt64.max else { throw ReadinessFailure.unavailable }
            sequence += 1
            let bytes = try probe(.worker(root: root, machine: machine, session: session, sequence: sequence))
            let value = try Self.map(bytes, expectedMachine: machine, expectedSession: session, expectedSequence: sequence)
            if value.sourceStatus == "available" { lastGood = value }
            return value
        } catch {
            // Failure keeps the original last-good age and count, but never its availability.
            if let lastGood { return .init(available: false, occupied: lastGood.occupied, source: lastGood.source,
                sourceObservedAt: lastGood.sourceObservedAt, sourceStatus: "unavailable", status: .unavailable, sourceStates: lastGood.sourceStates, blockers: ["observation failed; retained last known"]) }
            throw error
        }
    }
    static func map(_ bytes: Data, expectedMachine: UUID?, expectedSession: UUID?, expectedSequence: UInt64, now: Double = Date().timeIntervalSince1970) throws -> LeaseReadiness {
        struct Observation: Decodable {
            struct Producer: Decodable { let api: String; let api_version: Int; let source_sha256: String }
            struct Machine: Decodable { let installation_id: String?; let boot_session_id: String?; let identity_provenance: String }
            struct Source: Decodable { let status: String }
            struct Pool: Decodable {
                let source: Source; let inventory_source: Source; let capacity_source: Source
                let complete: Bool; let state: String; let blockers: [String]
                let occupied_observed_minimum: UInt32
                let unoccupied_observed: UInt32?
            }
            let schema_version: Int; let kind: String; let producer: Producer
            let machine: Machine; let observed_at: Double; let sequence: String
            let process_source: Source; let simulator_pool: Pool
        }
        guard bytes.count <= 1_048_576 else { throw ReadinessFailure.unavailable }
        let value = try JSONDecoder().decode(Observation.self, from: bytes)
        guard value.schema_version == 1, value.kind == "worker_resource_observation",
              value.producer.api == "simulator-lease.observe_resources", value.producer.api_version == 1,
              value.producer.source_sha256 == sourceHash, value.sequence == String(expectedSequence),
              value.observed_at.isFinite, value.observed_at >= 0 else { throw ReadinessFailure.unavailable }
        let identityMatches = expectedMachine != nil && expectedSession != nil && value.machine.identity_provenance == "supplied" && UUID(uuidString: value.machine.installation_id ?? "") == expectedMachine && UUID(uuidString: value.machine.boot_session_id ?? "") == expectedSession
        let pool = value.simulator_pool
        let statuses = [pool.source.status, pool.inventory_source.status, pool.capacity_source.status, value.process_source.status]
        let fresh = value.observed_at <= now && now - value.observed_at <= 30
        let complete = identityMatches && fresh && pool.complete && pool.blockers.isEmpty && statuses.allSatisfy { $0 == "available" }
        // The producer already computed conservative remainder and every occupied claim/device.
        // The Worker's one-product budget is additional to the mature local admission policy.
        let available = complete && (pool.occupied_observed_minimum > 0 || pool.state == "idle" && pool.unoccupied_observed.map { $0 > 0 } == true)
        let sourceStates = ["lease": pool.source.status, "inventory": pool.inventory_source.status,
                            "capacity": pool.capacity_source.status, "process": value.process_source.status]
        let state: SourceStatus = complete ? .current : statuses.contains("partial") ? .partial : statuses.contains("stale") || !fresh ? .stale : statuses.contains(where: { ["missing", "unavailable"].contains($0) }) ? .unavailable : .unknown
        // The producer names a missing identity itself when it is given none. The Worker adds the
        // same words only when the producer's list lacks them: an identity that was supplied and
        // is not this Worker's is something only the Worker can see (B-01).
        let identityBlocker = "machine/session identity unavailable"
        let ownBlockers = identityMatches || pool.blockers.contains(identityBlocker) ? [] : [identityBlocker]
        return .init(available: available, occupied: identityMatches ? pool.occupied_observed_minimum : 0, source: "simulator-lease.observe_resources/v1",
                     sourceObservedAt: value.observed_at, sourceStatus: complete ? "available" : state.rawValue, status: state, sourceStates: sourceStates,
                     blockers: pool.blockers + ownBlockers)
    }
}
