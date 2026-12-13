import AppKit
import SwiftUI
import Testing
@testable import SignalboxWorker

private final class StopCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func stop() { lock.lock(); count += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return count }
}
@MainActor private final class FakeRegistration: ServiceRegistering {
    var status: ServiceRegistration = .enabled
    var failInstall = false
    var failStop = false
    var stops = 0
    func register() throws {
        if failInstall { throw XPCServiceTransport.Failure.unavailable }
        status = .enabled
    }
    func unregister() async throws {
        if failStop { throw XPCServiceTransport.Failure.unavailable }
        stops += 1; status = .missing
    }
}
private final class FakeTransport: ServiceTransport {
    let supervisor: ServiceSupervisor
    var disconnected = false
    var fail = false
    var onSnapshot: (() -> Void)?
    init(_ supervisor: ServiceSupervisor) { self.supervisor = supervisor }
    func snapshot() async throws -> ServiceSessionSnapshot {
        if fail { throw XPCServiceTransport.Failure.unavailable }
        onSnapshot?(); return supervisor.state()
    }
    func stopIfIdle() async throws -> Bool {
        if fail { throw XPCServiceTransport.Failure.unavailable }
        return await withCheckedContinuation { continuation in supervisor.stopIfIdle { continuation.resume(returning: $0) } }
    }
    func close() { disconnected = true }
}

private final class StorageScratch {
    let root: URL
    let drive: URL

    init() throws {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath()
        root = base.appendingPathComponent("signalbox-storage-" + UUID().uuidString)
        drive = root.appendingPathComponent("drive")
        try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root.path) }
}

struct ServiceLifecycleTests {
    @Test @MainActor func ownedStorageSurvivesRestartAndStaysPrivate() async throws {
        let scratch = try StorageScratch()
        let link = scratch.root.appendingPathComponent("configured")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.drive)
        let storage = WorkerStorage(buildDrive: link)
        let roots = [storage.cache, storage.arena, storage.evidence, storage.journal].compactMap { $0?.path }
        #expect(Set(roots).count == 4)
        #expect(roots.allSatisfy { $0.hasPrefix(scratch.drive.path + "/") })
        let journal = try #require(storage.journal)
        let recovery = try RecoveryJournal(directory: journal)
        #expect(try recovery.load() == nil)

        let cache = try ArtifactCache(root: #require(storage.cache))
        let package = try ArtifactPackageFixture.makePackage()
        let receiver = ArtifactReceiver(cache: cache, capabilities: { ArtifactPackageFixture.capabilities })
        let digest = package.offer.manifestDigest
        _ = try #require(try ArtifactPackageFixture.send(package, to: receiver))
        #expect(cache.pin(digest, owner: "active"))
        let restarted = WorkerStorage(buildDrive: link)
        #expect(restarted.locations == storage.locations && restarted.journal == journal)
        #expect(cache.isPinned(digest) && cache.lookup(digest) != nil)

        let supervisor = ServiceSupervisor(storage: storage) {}
        let client = ServiceConnection(registrar: FakeRegistration(), transport: FakeTransport(supervisor))
        await client.refresh()
        #expect(client.storage == storage.locations)
        client.disconnect()
        #expect(client.storage == nil)
        let bytes = try JSONEncoder().encode(supervisor.state())
        let json = String(decoding: bytes, as: UTF8.self)
        #expect(!json.contains("journal"))
        print("Owned storage fixture", json)
    }

    @Test func storageNeverAdoptsForeignDirectoriesOrFollowsChildLinks() throws {
        let scratch = try StorageScratch()
        let fm = FileManager.default
        let sibling = scratch.root.appendingPathComponent("sibling")
        try fm.createDirectory(at: sibling, withIntermediateDirectories: false)
        let sentinel = sibling.appendingPathComponent("keep")
        try Data("unchanged".utf8).write(to: sentinel)
        let missing = scratch.root.appendingPathComponent("missing")
        let unavailable = WorkerStorage(buildDrive: missing)
        let snapshot = ServiceSupervisor(storage: unavailable) {}.state()
        #expect(snapshot.storage == WorkerStorageLocations(cache: nil, arena: nil, evidence: nil))
        #expect(unavailable.journal == nil && !fm.fileExists(atPath: missing.path))
        print("Absent storage fixture", String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self))

        let foreign = scratch.drive.appendingPathComponent("SignalboxWorker")
        try fm.createDirectory(at: foreign, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let linked = scratch.drive.appendingPathComponent("evidence")
        try fm.createSymbolicLink(at: linked, withDestinationURL: sibling)
        let refused = WorkerStorage(buildDrive: scratch.drive)
        #expect(refused.locations == unavailable.locations && refused.journal == nil)
        #expect(try fm.contentsOfDirectory(atPath: foreign.path).isEmpty)

        let other = scratch.root.appendingPathComponent("another")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let owned = WorkerStorage(buildDrive: other)
        let arena = try #require(owned.arena)
        try fm.moveItem(at: arena, to: scratch.root.appendingPathComponent("saved"))
        try fm.createSymbolicLink(at: arena, withDestinationURL: sibling)
        let partial = WorkerStorage(buildDrive: other)
        #expect(partial.arena == nil && partial.cache != nil && partial.evidence != nil && partial.journal != nil)
        #expect(try fm.contentsOfDirectory(atPath: sibling.path) == ["keep"])
        let saved = try String(contentsOf: sentinel, encoding: .utf8)
        #expect(saved == "unchanged")
        print("Sibling sentinel", saved)
    }


    @Test func lifecycleCommandsRefuseAmbiguousOrUnsupportedInput() throws {
        #expect(try ServiceCommandOptions.parse(["--service", "probe"]).action == "probe")
        #expect(try ServiceCommandOptions.parse(["--service", "capture", "ja", "dark"]).dark)
        for args in [[], ["--service"], ["other", "status"], ["--service", "probe", "/alternate"], ["--service", "shell"], ["--service", "install", "extra"], ["--service", "capture", "xx", "light"], ["--service", "capture", "en", "other"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try ServiceCommandOptions.parse(args) }
        }
    }

    @Test @MainActor func closingAndSecondClientPreserveServiceSessionAndActiveWork() async {
        let counter = StopCounter()
        let supervisor = ServiceSupervisor(processID: 123) { counter.stop() }
        #expect(supervisor.setActiveWork("attempt-one"))
        let transport = FakeTransport(supervisor)
        let first = ServiceConnection(registrar: FakeRegistration(), transport: transport)
        await first.refresh()
        let before = first.session
        first.disconnect()
        #expect(first.session == nil && transport.disconnected)
        let second = ServiceConnection(registrar: FakeRegistration(), transport: FakeTransport(supervisor))
        await second.refresh(); await first.refresh()
        #expect(first.session == before && second.session == before)
        #expect(before?.activeWorkID == "attempt-one" && before?.processID == 123)
        #expect(counter.value == 0)
    }
    @Test @MainActor func absentRevokedAndUnavailableNeverBecomeConnected() async {
        let registration = FakeRegistration()
        let transport = FakeTransport(ServiceSupervisor {})
        let client = ServiceConnection(registrar: registration, transport: transport)
        await client.refresh(); #expect(client.session != nil)
        for status in [ServiceRegistration.missing, .approvalRequired, .unavailable] {
            registration.status = status; await client.refresh()
            #expect(client.session == nil && client.registration == status && client.label == status.label)
        }
        registration.status = .enabled
        transport.onSnapshot = { registration.status = .approvalRequired }
        await client.refresh()
        #expect(client.session == nil && client.registration == .approvalRequired)
        await client.stop(); #expect(registration.stops == 0)
    }
    @Test @MainActor func connectionAndRegistrationFailuresAreVisible() async {
        let registration = FakeRegistration()
        let transport = FakeTransport(ServiceSupervisor {})
        let client = ServiceConnection(registrar: registration, transport: transport)
        transport.fail = true; await client.refresh()
        #expect(client.label == "Service connection unavailable" && client.session == nil)
        registration.status = .approvalRequired
        await client.refresh(); #expect(client.label == "Service approval required")
        registration.failInstall = true; await client.install()
        #expect(client.label == "Service registration failed")
        registration.failInstall = false; transport.fail = false; await client.install()
        #expect(client.label == "Service connected")
    }
    @Test @MainActor func idleStopExitsOnlyOwnedSupervisorAndActiveWorkRefuses() async {
        let owned = StopCounter(); let other = StopCounter()
        let supervisor = ServiceSupervisor { owned.stop() }
        let unrelated = ServiceSupervisor { other.stop() }
        let registration = FakeRegistration()
        let client = ServiceConnection(registrar: registration, transport: FakeTransport(supervisor))
        #expect(supervisor.setActiveWork("work")); await client.stop()
        #expect(client.issue == "Active work prevents stopping" && owned.value == 0 && registration.stops == 0)
        #expect(supervisor.setActiveWork(nil)); await client.stop()
        #expect(owned.value == 1 && other.value == 0 && !unrelated.state().stopping)
        #expect(client.registration == .missing && client.session == nil && registration.stops == 1)
        #expect(!supervisor.setActiveWork("late"))
        var repeated = true; supervisor.stopIfIdle { repeated = $0 }
        #expect(!repeated && owned.value == 1)
    }
    @Test @MainActor func failedStopNeverInventsUnregisteredState() async {
        let registration = FakeRegistration()
        let transport = FakeTransport(ServiceSupervisor {})
        let client = ServiceConnection(registrar: registration, transport: transport)
        transport.fail = true; await client.stop()
        #expect(client.label == "Service stop failed" && registration.stops == 0)
        transport.fail = false; registration.failStop = true; await client.stop()
        #expect(client.registration == .enabled && client.label == "Service stop failed")
    }
    @Test @MainActor func genuineAuthenticatedXPCSharesSupervisorAcrossReconnections() async throws {
        let scratch = try StorageScratch()
        let storage = WorkerStorage(buildDrive: scratch.drive)
        let supervisor = ServiceSupervisor(storage: storage) {}
        #expect(supervisor.setActiveWork("native-xpc-work"))
        let delegate = WorkerServiceListener(supervisor: supervisor)
        let listener = NSXPCListener.anonymous()
        listener.setConnectionCodeSigningRequirement(WorkerServiceIdentity.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate; listener.resume(); defer { listener.invalidate() }
        func client() -> XPCServiceTransport {
            XPCServiceTransport(serverIdentifier: WorkerServiceIdentity.client, timeout: 2) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        }
        let first = client(); defer { first.close() }
        let before = try await first.snapshot(); first.close()
        let second = client(); defer { second.close() }
        #expect(try await second.snapshot() == before)
        #expect(try await first.snapshot() == before)
        #expect(before.storage == storage.locations && before.storage?.cache != nil)
        print("Signed storage fixture", String(decoding: try JSONEncoder().encode(before), as: UTF8.self))
        #expect(before.activeWorkID == "native-xpc-work")
        #expect(try await !second.stopIfIdle())
        withExtendedLifetime(delegate) {}
    }
    @Test @MainActor func genuineXPCRefusesWrongClientAndWrongServerIdentity() async throws {
        let scratch = try StorageScratch()
        let delegate = WorkerServiceListener(supervisor: ServiceSupervisor(storage: WorkerStorage(buildDrive: scratch.drive)) {})
        for wrongClient in [true, false] {
            let listener = NSXPCListener.anonymous()
            listener.setConnectionCodeSigningRequirement(WorkerServiceIdentity.requirement(wrongClient ? WorkerServiceIdentity.helper : WorkerServiceIdentity.client))
            listener.delegate = delegate; listener.resume()
            let client = XPCServiceTransport(serverIdentifier: wrongClient ? WorkerServiceIdentity.client : WorkerServiceIdentity.helper, timeout: 2) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
            do { _ = try await client.snapshot(); Issue.record("Wrong signed peer was accepted") } catch { }
            client.close(); listener.invalidate()
        }
        withExtendedLifetime(delegate) {}
    }
    @Test @MainActor func lifecycleStatesRenderWithFiveLocaleAccessibilityNames() async throws {
        let registration = FakeRegistration()
        let client = ServiceConnection(registrar: registration, transport: FakeTransport(ServiceSupervisor {}))
        let keys = ServiceRegistration.allCases.map(\.label) + ["Service connected", "Service connection unavailable", "Service registration failed", "Active work prevents stopping", "Service stop failed", "Service session", "Install service", "Refresh service", "Stop idle service", "Quitting closes only this menu"]
        for language in WorkerStrings.languages {
            for key in keys {
                let translated = WorkerStrings.text(key, language)
                #expect(!translated.isEmpty)
                if language != "en" { #expect(translated != key) }
            }
            for status in ServiceRegistration.allCases {
                registration.status = status; await client.refresh()
                let data = try NativePairingCapture.render(WorkerServiceMenu(connection: client, language: language))
                #expect(NSBitmapImageRep(data: data) != nil)
            }
        }
    }
}
