import Foundation
import SignalboxCore

struct FixtureHostReadinessObserver: HostReadinessObserving {
    var value: HostReadiness
    func observe() -> HostReadiness { value }
}
struct FixtureLeaseReadinessObserver: LeaseReadinessObserving {
    var value: LeaseReadiness?
    func observe() throws -> LeaseReadiness {
        guard let value else { throw ReadinessFailure.unavailable }; return value
    }
}
enum ReadinessFixture {
    static let names = ["capabilities", "power-loss", "missing-runtime", "stale", "unavailable", "lease-unknown"]
    static let source = SourceIdentity(machine: .init(installationID: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!), localSourceID: "worker-readiness-fixture")
    static let policy = ReadinessRequirements(identifier: UUID(uuidString: "00000000-0000-0000-0000-000000000024")!,
        environment: .init(sdk: "iphonesimulator26.1", architecture: "arm64", xcodeVersion: "26.1", xcodeBuild: "17B55",
            runtimeIdentifier: "com.apple.CoreSimulator.SimRuntime.iOS-26-1", runtimeBuild: "23B74", modelIdentifier: "com.apple.CoreSimulator.SimDeviceType.iPhone-17", verifierVersion: "fixture-verifier-v1"),
        workKind: .simulatorUnit, minimumStorageBytes: 10_000_000_000)
    static func host(power: Bool = true, runtimes: Bool = true, storage: UInt64 = 50_000_000_000) -> HostReadiness {
        .init(capabilities: .init(architecture: "arm64", operatingSystemVersion: "macOS 26.1", operatingSystemBuild: "25B78",
            xcodeVersion: policy.environment.xcodeVersion, xcodeBuild: policy.environment.xcodeBuild,
            simulators: runtimes ? [.init(runtimeIdentifier: policy.environment.runtimeIdentifier!, runtimeBuild: policy.environment.runtimeBuild!, modelIdentifiers: [policy.environment.modelIdentifier!])] : [],
            verifierVersion: "fixture-verifier-v1", protocolVersion: .init(), availableStorageBytes: storage,
            capacities: [.init(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit]), externalPower: power, pressureNormal: true, sdks: [policy.environment.sdk])
    }
    static func report(_ name: String) -> ReadinessReport {
        ReadinessCollector(host: FixtureHostReadinessObserver(value: host(power: name != "power-loss", runtimes: name != "missing-runtime")),
            leases: FixtureLeaseReadinessObserver(value: name == "lease-unknown" ? nil : .init(available: true, occupied: 0, source: "authoritative-fixture")))
            .collect(policy: policy, batteryAllowed: false)
    }
    static func values() -> SnapshotValues {
        .init(resources: ["simulator": .init(identity: .init(machine: source.machine, poolKind: "simulator", localResourceID: "fixture-last-known-slot"), jobKey: "Supplied work — retain during contact gaps")])
    }
    static func publication(_ name: String) -> ReadinessPublication {
        .init(report: report(name), event: .init(source: source, generation: UUID(uuidString: "00000000-0000-0000-0000-000000000014")!, sequence: 4,
            observedAtNanoseconds: 900_000_000_000, receivedAtNanoseconds: 10_000_000_000, kind: .full, values: values()), controllerContactAgeNanoseconds: 0)
    }
    static func contact(_ name: String) -> NativeReadinessContact {
        var receiver = NativeReadinessReceiver(source: source)
        receiver.receive(publication(name), at: 10_000_000_000)
        return receiver.contact(clock: FixedMonotonicClock(nanoseconds: name == "stale" ? 45_000_000_000 : name == "unavailable" ? 75_000_000_000 : 12_000_000_000))
    }
}
