import AppKit
import Security
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxWorker

// Both endpoints of these anonymous connections run in the test host.
enum RoutePeer {
    /// The reply deadline for a peer that should answer. Every reply is made on the main actor; under a full parallel
    /// run on a hosted runner the reconnection test timed out at 2 s in two of three runs (H-02). Transports that
    /// only expect a refusal keep 2 s.
    static let timeout: TimeInterval = 10
    static func requirement(_ identifier: String) -> String {
        #if ADHOC_ROUTE_TESTS
        return "identifier \"\(identifier)\""
        #else
        return WorkerServiceIdentity.requirement(identifier)
        #endif
    }
}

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
    func permission(action: String, payload: Data) async throws -> PermissionReport {
        if fail { throw XPCServiceTransport.Failure.unavailable }
        let bytes: Data = await withCheckedContinuation { continuation in
            supervisor.permission(action: action, payload: payload) { continuation.resume(returning: $0) }
        }
        return try JSONDecoder().decode(PermissionReport.self, from: bytes)
    }
    func close() { disconnected = true }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock(); private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// One owner's permission for one pilot attempt, and the request that installs it.
private struct PermissionBench {
    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    let directory: URL
    let installation = UUID()
    let enrolled = Flag(true)
    let digest = ArtifactDigest(content: Data("moon-cola product".utf8))
    let envelope = RunEnvelope(identity: .init(controller: PairingFixture.peer.identity, runID: UUID()),
                               repository: .init(key: "moon-cola"), candidateTree: "1f2e3d", plan: "MoonCola",
                               configuration: "Debug", partitionID: "unit-a", attemptGeneration: 1)
    var store: UnitPermissionStore {
        let enrolled = enrolled
        return .init(directory: directory, installation: installation, now: { Self.now }, enrolled: { enrolled.value })
    }
    func request(for installation: UUID? = nil, until: Date = now.addingTimeInterval(3600),
                 _ change: (inout [String: Any], inout [String: Any]) -> Void = { _, _ in }) throws -> Data {
        try UnitExecutionTests.permissionRequest(envelope: envelope, digest: digest, installation: installation ?? self.installation,
                                                 notAfter: until, change: change)
    }
}

extension WorkerStorage {
    static func scratch(_ drive: URL) -> WorkerStorage {
        WorkerStorage(buildDrive: drive)
    }
}

/// Whether the pinned adapter script is installed on this Mac with the pinned bytes.
enum PinnedAdapter {
    static var installed: Bool {
        let script = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").appendingPathComponent(UnitExecutorPin.script)
        return (try? UnitExecutorChild.sha256(script)) == UnitExecutorPin.sourceHash
    }
}

/// An owner that declines every question, remembering which it was asked.
private final class DecliningOwner: UnitRunOwner, @unchecked Sendable {
    struct Declined: Error {}
    private(set) var questions: [String] = []
    func currentExecution(for binding: AdmissionBinding) throws -> UnitRunAuthorization { questions.append("currentExecution"); throw Declined() }
    func currentAdmission(for binding: AdmissionBinding) throws -> Data { questions.append("currentAdmission"); throw Declined() }
    func recordProcess(_ process: OwnedProcessRecord, for binding: AdmissionBinding) -> Bool { questions.append("recordProcess"); return false }
    func finishExecution(for binding: AdmissionBinding, processExited: Bool) throws -> Bool { questions.append("finishExecution"); throw Declined() }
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
    @Test func productionPeerRequirementsMatchSignedHostOnly() throws {
        var code: SecCode?
        let flags = SecCSFlags()
        try #require(SecCodeCopySelf(flags, &code) == errSecSuccess)
        let host = try #require(code)
        func accepts(_ rule: String) throws -> Bool {
            var value: SecRequirement?
            try #require(SecRequirementCreateWithString(rule as CFString, flags, &value) == errSecSuccess)
            let requirement = try #require(value)
            let status = SecCodeCheckValidity(host, flags, requirement)
            try #require(status == errSecSuccess || status == errSecCSReqFailed)
            return status == errSecSuccess
        }
        let client = WorkerServiceIdentity.client
        #expect(try accepts(RoutePeer.requirement(client)))
        #expect(try !accepts(WorkerServiceIdentity.requirement(WorkerServiceIdentity.helper)))
        #expect(try !accepts(WorkerServiceIdentity.requirement(client, team: "WRONGTEAM1")))
        #if ADHOC_ROUTE_TESTS
        #expect(try !accepts(WorkerServiceIdentity.requirement(client)))
        #else
        #expect(try accepts(WorkerServiceIdentity.requirement(client)))
        #endif
    }

    /// B-30. The service starts the unit's `xcodebuild`, which inherits its launchd process type. As `Background`
    /// (spawn type background) the simulator boot, install and launch took 154 s against 37 s over ssh, and on
    /// 2026-12-17 (pilot run 38752cdd) Xcode's simulator instruments hub was gone after 240 s and no test ran.
    /// `Standard` measured 37.6 s with 7/7 passing. It stays in the user's Aqua session.
    @Test func theServiceAgentRunsAsAStandardProcessInTheAquaSession() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repo.appendingPathComponent("Resources/com.signalbox.worker.service.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["ProcessType"] as? String == "Standard")
        #expect(plist["LimitLoadToSessionType"] as? String == "Aqua")
        #expect(plist["Label"] as? String == "com.signalbox.worker.service")
        #expect(Set(plist.keys) == ["Label", "BundleProgram", "MachServices", "RunAtLoad", "LimitLoadToSessionType", "ProcessType"])
    }
    @Test @MainActor func ownedStorageSurvivesRestartAndStaysPrivate() async throws {
        let scratch = try StorageScratch()
        let link = scratch.root.appendingPathComponent("configured")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.drive)
        let storage = WorkerStorage.scratch(link)
        let roots = [storage.cache, storage.arena, storage.evidence, storage.journal].compactMap { $0?.path }
        #expect(Set(roots).count == 4)
        #expect(roots.allSatisfy { $0.hasPrefix(scratch.drive.path + "/") })
        #expect(storage.arena?.path == scratch.drive.path + "/DerivedData/adhoc/signalbox-worker")
        let journal = try #require(storage.journal)
        let recovery = try RecoveryJournal(directory: journal)
        #expect(try recovery.load() == nil)

        let cache = try ArtifactCache(root: #require(storage.cache))
        let package = try ArtifactPackageFixture.makePackage()
        let receiver = ArtifactReceiver(cache: cache, capabilities: { ArtifactPackageFixture.capabilities })
        let digest = package.offer.manifestDigest
        _ = try #require(try ArtifactPackageFixture.send(package, to: receiver))
        #expect(cache.pin(digest, owner: "active"))
        let restarted = WorkerStorage.scratch(link)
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
        let unavailable = WorkerStorage.scratch(missing)
        let snapshot = ServiceSupervisor(storage: unavailable) {}.state()
        #expect(snapshot.storage == WorkerStorageLocations(cache: nil, arena: nil, evidence: nil))
        #expect(unavailable.journal == nil && !fm.fileExists(atPath: missing.path))
        print("Absent storage fixture", String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self))

        let foreign = scratch.drive.appendingPathComponent("SignalboxWorker")
        try fm.createDirectory(at: foreign, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let linked = scratch.drive.appendingPathComponent("evidence")
        try fm.createSymbolicLink(at: linked, withDestinationURL: sibling)
        let refused = WorkerStorage.scratch(scratch.drive)
        // The working folder is not beneath the drive's SignalboxWorker folder, so only the drive's own roots are refused.
        #expect(refused.cache == nil && refused.evidence == nil && refused.journal == nil && refused.arena != nil)
        #expect(try fm.contentsOfDirectory(atPath: foreign.path).isEmpty)

        let redirected = scratch.root.appendingPathComponent("redirected")
        try fm.createDirectory(at: redirected, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: redirected.appendingPathComponent("DerivedData"), withDestinationURL: sibling)
        #expect(WorkerStorage.scratch(redirected).arena == nil)

        let other = scratch.root.appendingPathComponent("another")
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let owned = WorkerStorage.scratch(other)
        let arena = try #require(owned.arena)
        try fm.moveItem(at: arena, to: scratch.root.appendingPathComponent("saved"))
        try fm.createSymbolicLink(at: arena, withDestinationURL: sibling)
        let partial = WorkerStorage.scratch(other)
        #expect(partial.arena == nil && partial.cache != nil && partial.evidence != nil && partial.journal != nil)
        #expect(try fm.contentsOfDirectory(atPath: sibling.path) == ["keep"])
        let saved = try String(contentsOf: sentinel, encoding: .utf8)
        #expect(saved == "unchanged")
        print("Sibling sentinel", saved)
    }

    /// B-22: the working folder this service hands the verifier's execution adapter is one the adapter
    /// accepts. This asks the pinned adapter itself (claude-config `worker-unit-executor.py` at
    /// `UnitExecutorPin.sourceHash`, run from the prepared engine), not a copy of its rule, so it runs only
    /// where that adapter is installed; elsewhere it is skipped. The folder the service used before,
    /// `SignalboxWorker/arena` under the canonical BuildDrive, is refused as `roots` before anything is
    /// asked. The folder `WorkerStorage.arena` now selects passes that check, and the adapter goes on to ask
    /// the owner for the run, which this owner declines.
    @Test(.enabled(if: PinnedAdapter.installed)) @MainActor func theWorkingFolderIsOneThePinnedAdapterAccepts() throws {
        let path = try #require(ArtifactTree.canonical(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive").path))
        let name = "signalbox-worker-test-" + UUID().uuidString.lowercased()
        let arena = try #require(WorkerStorage.arena(drive: URL(fileURLWithPath: path), name: name), "no BuildDrive arena root on this Mac")
        defer { ArtifactTree.remove(arena.path) }
        #expect(arena.path == path + "/DerivedData/adhoc/" + name)
        var info = stat()
        #expect(lstat(arena.path, &info) == 0 && info.st_mode & 0o777 == 0o700 && info.st_uid == getuid())
        let scratch = try StorageScratch()
        let earlier = scratch.drive.appendingPathComponent("SignalboxWorker/arena", isDirectory: true)
        try FileManager.default.createDirectory(at: earlier, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let evidence = try #require(WorkerStorage.scratch(scratch.drive).evidence)
        let owner = try ServiceAuthority.localOwner(UnitExecutionFixture.localOwner.machine)
        let child = UnitExecutorChild(open: { try UnitExecutorChild.launch(owner: { .enrolled }) }, timeout: 60, exitGrace: 5)
        defer { child.close() }
        let binding = UnitExecutionFixture.binding(), asked = DecliningOwner()
        func outcome(_ folder: URL) -> UnitAdapterFailure? {
            do { _ = try child.run(binding, owner: asked, localOwner: owner, roots: .init(arena: folder, evidence: evidence)); return nil }
            catch { return error as? UnitAdapterFailure }
        }
        let before = outcome(earlier)
        try #require(before != .unavailable(.notPrepared), "no engine prepared: run worker-unit-executor.py prepare")
        #expect(before == .refused(.init(reason: .roots, detail: nil)) && asked.questions.isEmpty)
        let now = outcome(arena)
        guard case .refused(let refusal) = now else { Issue.record("expected a refusal after the roots check, got \(String(describing: now))"); return }
        #expect(refusal.reason == .adapter && asked.questions == ["currentExecution"])
        // Declined before anything was made: the folder is still empty.
        #expect(try FileManager.default.contentsOfDirectory(atPath: arena.path).isEmpty)
        print("Pinned adapter:", "earlier folder", String(describing: before), "selected folder", refusal.reason.rawValue, refusal.detail ?? "")
    }


    @Test func lifecycleCommandsRefuseAmbiguousOrUnsupportedInput() throws {
        #expect(try ServiceCommandOptions.parse(["--service", "probe"]).action == "probe")
        #expect(try ServiceCommandOptions.parse(["--service", "capture", "ja", "dark"]).dark)
        #expect(try ServiceCommandOptions.parse(["--service", "permit", "/owner/request.json"]) == .init(action: "permit", file: "/owner/request.json"))
        #expect(try ServiceCommandOptions.parse(["--service", "revoke"]).file == nil)
        #expect(try ServiceCommandOptions.parse(["--service", "permission"]).action == "permission")
        for args in [[], ["--service"], ["other", "status"], ["--service", "probe", "/alternate"], ["--service", "shell"], ["--service", "install", "extra"], ["--service", "capture", "xx", "light"], ["--service", "capture", "en", "other"],
                     ["--service", "permit"], ["--service", "permit", "relative.json"], ["--service", "revoke", "/x"], ["--service", "permission", "/x"], ["--service", "status", "/x"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try ServiceCommandOptions.parse(args) }
        }
    }

    @Test func anOwnersPermissionIsCheckedAgainstThisInstallationAndKeptPrivate() throws {
        let scratch = try StorageScratch()
        let bench = PermissionBench(directory: scratch.root.appendingPathComponent("owner"))
        let store = bench.store
        #expect(try store.current() == nil && store.revoke() == nil)

        bench.enrolled.value = false
        #expect(throws: UnitPermission.Refusal.notEnrolled) { try store.permit(bench.request()) }
        #expect(!FileManager.default.fileExists(atPath: bench.directory.path))
        bench.enrolled.value = true
        let refused: [(Data, UnitPermission.Refusal)] = [
            (try bench.request(for: UUID()), .wrongWorker),
            (try bench.request { _, record in record["kind"] = WorkKind.simulatorUI.rawValue }, .wrongKind),
            (try bench.request { envelope, _ in envelope["repository"] = ["key": ""] }, .wrongRepository),
            (try bench.request(until: PermissionBench.now), .expired),
            (try bench.request(until: PermissionBench.now.addingTimeInterval(UnitPermission.longest + 1)), .malformed),
            (try bench.request { _, record in record["consumedBy"] = UUID().uuidString }, .malformed),
            (try bench.request { _, record in record["note"] = "trust me" }, .malformed),
            (try bench.request { _, record in record["api"] = "signalbox-worker-unit-permission-v0" }, .malformed),
            (try bench.request { _, record in record["manifestDigest"] = "not-a-digest" }, .malformed),
            (try bench.request { envelope, _ in envelope["attemptGeneration"] = nil }, .malformed),
            (try bench.request { envelope, _ in envelope["candidateTree"] = "" }, .malformed),
            (try bench.request { _, record in record["notAfter"] = nil }, .malformed),
            (Data("not json".utf8), .malformed),
            (Data(repeating: 32, count: UnitPermission.byteLimit + 1), .malformed)
        ]
        for (request, refusal) in refused {
            #expect(throws: refusal) { try store.permit(request) }
        }
        #expect(!FileManager.default.fileExists(atPath: bench.directory.path))

        let first = try store.permit(bench.request())
        let file = bench.directory.appendingPathComponent(UnitPermission.fileName)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try store.current() == first && first.consumedBy == nil)
        let second = try store.permit(bench.request())
        #expect(second.grant != first.grant)
        #expect(try store.current() == second)

        // Spent once; a stale copy cannot be spent again or given back over another order.
        let order = UUID()
        try store.consume(second, by: order)
        #expect(try store.current()?.consumedBy == order)
        #expect(throws: UnitPermission.Refusal.consumed) { try store.consume(second, by: UUID()) }
        store.restore(second, from: UUID())
        #expect(try store.current()?.consumedBy == order)
        store.restore(second, from: order)
        #expect(try store.current() == second)
        #expect(try store.revoke() == second && store.current() == nil)

        // Something else in its place is never read as a permission, replaced or removed.
        for unsafe in [{ try FileManager.default.createSymbolicLink(at: file, withDestinationURL: scratch.drive) },
                       { try Data("{}".utf8).write(to: file); _ = chmod(file.path, 0o600) }] as [() throws -> Void] {
            try unsafe()
            #expect(throws: UnitPermission.Refusal.unsafe) { try store.current() }
            #expect(throws: UnitPermission.Refusal.unsafe) { try store.permit(bench.request()) }
            #expect(throws: UnitPermission.Refusal.unsafe) { try store.revoke() }
            #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil
                    || (try? Data(contentsOf: file)) == Data("{}".utf8))
            try FileManager.default.removeItem(at: file)
        }
        // A directory others can write, or a path that is not a directory, holds no permission.
        _ = chmod(bench.directory.path, 0o777)
        #expect(throws: UnitPermission.Refusal.unsafe) { try store.current() }
        _ = chmod(bench.directory.path, 0o700)
        let blocked = UnitPermissionStore(directory: file, installation: bench.installation, now: { PermissionBench.now }, enrolled: { true })
        try Data().write(to: file)
        #expect(throws: UnitPermission.Refusal.unsafe) { try blocked.permit(bench.request()) }
    }

    @Test @MainActor func theOwnerAsksThroughTheSignedClientAndTheReplyNamesNothingPrivate() async throws {
        let scratch = try StorageScratch()
        let bench = PermissionBench(directory: scratch.root.appendingPathComponent("owner"))
        let storage = WorkerStorage.scratch(scratch.drive)
        let authority = try ServiceAuthority(storage: storage, owner: UnitExecutionFixture.localOwner, permissions: bench.store)
        let supervisor = ServiceSupervisor(storage: storage) {}
        let registrar = FakeRegistration()
        let client = ServiceConnection(registrar: registrar, transport: FakeTransport(supervisor))
        #expect(await client.permit("status") == PermissionReport(state: .none, refusal: .storage))
        supervisor.authority = authority
        #expect(await client.permit("status") == PermissionReport(state: .none))
        let permitted = try #require(await client.permit("permit", payload: bench.request()))
        #expect(permitted.outcome == .permitted && permitted.state == .ready && permitted.refusal == nil)
        let reply = String(decoding: try JSONEncoder().encode(permitted), as: UTF8.self)
        for secret in ["moon-cola", "1f2e3d", bench.digest.sha256, bench.directory.path, bench.installation.uuidString] {
            #expect(!reply.contains(secret))
        }
        #expect(await client.permit("grant")?.refusal == .malformed)
        #expect(await client.permit("permit", payload: Data("{}".utf8))?.refusal == .malformed)
        #expect(await client.permit("status")?.state == .ready)
        let revoked = await client.permit("revoke")
        #expect(revoked == PermissionReport(state: .none, outcome: .revoked))
        // A link in the record's place is reported, never followed or removed.
        let file = bench.directory.appendingPathComponent(UnitPermission.fileName)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: scratch.drive)
        #expect(await client.permit("status") == PermissionReport(state: .none, refusal: .unsafe))
        #expect(await client.permit("revoke") == PermissionReport(state: .none, refusal: .unsafe))
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil)
        try FileManager.default.removeItem(at: file)
        registrar.status = .missing
        #expect(await client.permit("status") == nil)
        // The owner's request file is read only when it is a regular file within the contract's size.
        let requestFile = scratch.root.appendingPathComponent("request.json")
        let bytes = try bench.request()
        try bytes.write(to: requestFile)
        #expect(ServiceCommandOptions.request(requestFile.path) == bytes)
        try Data(repeating: 32, count: UnitPermission.byteLimit + 1).write(to: requestFile)
        #expect(ServiceCommandOptions.request(requestFile.path) == nil && ServiceCommandOptions.request(scratch.root.path) == nil)
        let other = try StorageScratch()
        let unconfigured = try ServiceAuthority(storage: WorkerStorage.scratch(other.drive), owner: UnitExecutionFixture.localOwner)
        #expect(unconfigured.permission("status") == PermissionReport(state: .none, refusal: .storage))
        print("PERMISSION_CLIENT", reply)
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
    @Test @MainActor func onlyAnExplicitInstallResumesARegisteredDrain() async throws {
        let registration = FakeRegistration()
        let preview = PreviewServiceTransport(pairing: try PairingFixture.record(mode: "approved").snapshot)
        preview.value.mode = .draining
        let menu = ServiceConnection(registrar: registration, transport: preview)
        await menu.refresh()
        #expect(menu.controls == [.resume] && preview.replies.isEmpty)
        registration.failInstall = true
        await menu.install()
        #expect(preview.replies.isEmpty)
        registration.failInstall = false
        await menu.install()
        #expect(preview.replies.map(\.action) == ["resume"] && menu.session?.mode == .accepting)
    }

    @Test @MainActor func genuineAuthenticatedXPCSharesSupervisorAcrossReconnections() async throws {
        let scratch = try StorageScratch()
        let storage = WorkerStorage.scratch(scratch.drive)
        let fixture = try LocalControlFixture(storage)
        let supervisor = fixture.local
        let binding = UnitExecutionFixture.binding()
        let authority = try #require(fixture.owner.supervisor)
        try #require(authority.begin(binding.attempt, binding: binding, manifestDigest: String(repeating: "a", count: 64)) == nil)
        #expect(supervisor.setActiveWork("native-xpc-work"))
        let delegate = WorkerServiceListener(supervisor: supervisor, clientRequirement: RoutePeer.requirement(WorkerServiceIdentity.client))
        let listener = NSXPCListener.anonymous()
        listener.setConnectionCodeSigningRequirement(RoutePeer.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate; listener.resume(); defer { listener.invalidate() }
        func client() -> XPCServiceTransport {
            XPCServiceTransport(serverRequirement: RoutePeer.requirement(WorkerServiceIdentity.client), timeout: RoutePeer.timeout) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        }
        let first = client(); defer { first.close() }
        let before = try await first.snapshot()
        let paused = try await first.localControl("pause")
        try #require(paused.recorded && paused.activeAttempt == binding.attempt && paused.phase == .paused)
        first.close()
        let second = client(); defer { second.close() }
        var expected = before
        #expect(before.mode == .accepting)
        expected.mode = .paused
        #expect(try await second.snapshot() == expected)
        await #expect(throws: (any Error).self) { try await second.localControl("resume", expected: UUID()) }
        let reconnected = try await second.localControl("status")
        #expect(reconnected == paused)
        let next = UnitExecutionFixture.binding(2, run: 2)
        let refused = try await fixture.acquire(next)
        #expect(refused.state == .blocked && refused.diagnostics == ["Paused"])
        await #expect(throws: (any Error).self) { try await second.localControl("stopCurrentWork") }
        await fixture.readiness.sample()
        let resumed = try await second.localControl("resume")
        #expect(resumed.phase == .accepting && resumed.recorded && resumed.activeAttempt == binding.attempt)
        let allowed = try await fixture.acquire(next)
        #expect(allowed.state == .admitted)
        #expect(fixture.admission.coordinator.finish(next) == .released)
        print("LOCAL_CONTROL signed paused", refused.state, "reconnected", reconnected.phase,
              "resumed", allowed.state, "retained", resumed.activeAttempt == paused.activeAttempt)
        #expect(try await first.snapshot() == before)
        #expect(before.storage == storage.locations && before.storage?.cache != nil)
        print("Signed storage fixture", String(decoding: try JSONEncoder().encode(before), as: UTF8.self))
        #expect(before.activeWorkID == "native-xpc-work")
        #expect(try await !second.stopIfIdle())
        let menu = ServiceConnection(registrar: FakeRegistration(), transport: second)
        await menu.refresh()
        try #require(menu.admissionAction == .pause)
        await menu.request(.pause)
        let pauseReply = try await first.localControl("status")
        #expect(menu.admissionAction == .resume && pauseReply.phase == .paused && pauseReply.recorded)
        #expect(MenuBarStatus.of(menu) == .paused)
        await menu.request(.resume)
        let resumeReply = try await first.localControl("status")
        #expect(menu.admissionAction == .pause && resumeReply.phase == .accepting && resumeReply.recorded)
        #expect(MenuBarStatus.of(menu) == .unavailable)
        print("MENU signed pause", pauseReply.phase, "resume", resumeReply.phase,
              "active retained", resumeReply.activeAttempt == binding.attempt)
        // A later attempt in the same session cannot be stopped by an old menu.
        let stale = try #require(WorkerControl.stopCurrentWork.request(for: next.attempt))
        await #expect(throws: (any Error).self) { try await second.localControl(stale) }
        await menu.request(.stopAfterCurrentWork)
        #expect(menu.session?.mode == .draining && menu.session?.activeAttempt == binding.attempt)
        #expect(menu.controls == [.resume, .stopCurrentWork])
        #expect(try await first.snapshot().mode == .draining)
        await menu.request(.stopCurrentWork)
        #expect(menu.session?.mode == .draining && menu.session?.activeAttempt == nil)
        #expect(authority.journaled.last?.fence == .operatorStopped)
        #expect(!supervisor.state().stopping)
        print("SIGNED_STOPS draining, old target refused, exact attempt fenced, cleanup outstanding")
        withExtendedLifetime(delegate) {}
    }
    @Test @MainActor func genuineXPCRefusesWrongClientAndWrongServerIdentity() async throws {
        let scratch = try StorageScratch()
        let fixture = try LocalControlFixture(WorkerStorage.scratch(scratch.drive))
        let delegate = WorkerServiceListener(supervisor: fixture.local, clientRequirement: RoutePeer.requirement(WorkerServiceIdentity.client))
        #expect(fixture.owner.localControl("pause")?.phase == .paused)
        for wrongClient in [true, false] {
            let listener = NSXPCListener.anonymous()
            listener.setConnectionCodeSigningRequirement(RoutePeer.requirement(wrongClient ? WorkerServiceIdentity.helper : WorkerServiceIdentity.client))
            listener.delegate = delegate; listener.resume()
            let client = XPCServiceTransport(serverRequirement: RoutePeer.requirement(wrongClient ? WorkerServiceIdentity.client : WorkerServiceIdentity.helper), timeout: 2) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
            do { _ = try await client.snapshot(); Issue.record("Wrong signed peer was accepted") } catch { }
            await #expect(throws: (any Error).self) { try await client.localControl("resume") }
            #expect(fixture.owner.localControl("status")?.phase == .paused)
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
/// B-37. When recovery cannot start, the snapshot the menu reads says why: a journal that cannot be read, one another
/// lifetime holds, or a folder that is not there. Each is made in scratch storage; nothing here touches the real journal.
@Suite(.serialized) @MainActor struct RecoveryReasonTests {
    private func snapshot(_ supervisor: ServiceSupervisor) async throws -> (ServiceSessionSnapshot, [String: Any]) {
        let bytes: Data = await withCheckedContinuation { result in supervisor.snapshot { result.resume(returning: $0) } }
        return (try JSONDecoder().decode(ServiceSessionSnapshot.self, from: bytes),
                try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any]))
    }
    /// The service's start as `WorkerServiceMain` makes it. The authority is returned so it outlives the weak slot.
    private func start(_ storage: WorkerStorage) throws -> (ServiceSupervisor, ServiceAuthority?) {
        let supervisor = ServiceSupervisor(storage: storage, terminateSelf: {})
        let started = ServiceAuthority.start(storage: storage, owner: { try ServiceAuthority.localOwner(AdmissionFixture.source.machine) })
        supervisor.authority = started.authority
        supervisor.recoveryProblem = started.problem
        #expect((started.authority == nil) == (started.problem != nil))
        return (supervisor, started.authority)
    }
    private func drive(_ scratch: StorageScratch, _ name: String) throws -> WorkerStorage {
        let folder = scratch.drive.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return WorkerStorage.scratch(folder)
    }
    @Test func theSnapshotSaysWhyRecoveryCouldNotStart() async throws {
        let scratch = try StorageScratch()
        // Unreadable: something is there and it is not a journal. It is left exactly as it was.
        let storage = try drive(scratch, "damaged")
        let folder = try #require(storage.journal)
        let file = folder.appendingPathComponent(RecoveryJournal.fileName)
        let damage = Data("{\"not\":\"a journal\"}".utf8)
        try damage.write(to: file)
        #expect(chmod(file.path, 0o600) == 0)
        let (unreadable, unreadableJSON) = try await snapshot(try start(storage).0)
        #expect(unreadableJSON["recoveryProblem"] as? String == "unreadable", "\(unreadableJSON)")
        #expect(unreadable.recoveryProblem == .unreadable && unreadable.mode == nil && unreadable.activeAttempt == nil)
        #expect(try Data(contentsOf: file) == damage)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == [RecoveryJournal.fileName, RecoveryJournal.lockName])
        // Locked: another lifetime holds the journal. Once it lets go, a new start has its recovery.
        let heldStorage = try drive(scratch, "held")
        var holder: RecoveryJournal? = try RecoveryJournal(directory: try #require(heldStorage.journal))
        #expect(holder != nil)
        let (locked, lockedJSON) = try await snapshot(try start(heldStorage).0)
        #expect(lockedJSON["recoveryProblem"] as? String == "locked" && locked.recoveryProblem == .locked, "\(lockedJSON)")
        holder = nil
        let (healthy, kept) = try start(heldStorage)
        let (fresh, freshJSON) = try await snapshot(healthy)
        #expect(kept != nil && fresh.recoveryProblem == nil && freshJSON["recoveryProblem"] == nil, "\(freshJSON)")
        // Missing: no build storage, so no journal folder.
        let missing = WorkerStorage.scratch(scratch.drive.appendingPathComponent("absent", isDirectory: true))
        #expect(missing.journal == nil)
        let (absent, absentJSON) = try await snapshot(try start(missing).0)
        #expect(absentJSON["recoveryProblem"] as? String == "folder" && absent.recoveryProblem == .folder, "\(absentJSON)")
        // An owner this process cannot name is not a journal problem.
        let unnamed = ServiceAuthority.start(storage: heldStorage, owner: { throw JournalFailure.storage })
        #expect(unnamed.authority == nil && unnamed.problem == .unknown)
        #expect(RecoveryProblem.of(JournalFailure.full) == .unknown && RecoveryProblem.of(CocoaError(.fileNoSuchFile)) == .unknown)
    }
    /// The menu and the running service may be different builds after an update. Each decodes the other's snapshot.
    @Test func snapshotsDecodeAcrossServiceAndMenuVersions() throws {
        // An older service sends no reason: a newer menu reads none.
        let older = #"{"sessionID":"00000000-0000-0000-0000-0000005E5510","processID":7,"stopping":false,"mode":"accepting"}"#
        let read = try JSONDecoder().decode(ServiceSessionSnapshot.self, from: Data(older.utf8))
        #expect(read.recoveryProblem == nil && read.mode == .accepting)
        // A newer service's reason this menu does not know still decodes, as unknown, with the rest of the snapshot.
        let newer = #"{"sessionID":"00000000-0000-0000-0000-0000005E5510","processID":7,"stopping":false,"recoveryProblem":"somethingLater"}"#
        let later = try JSONDecoder().decode(ServiceSessionSnapshot.self, from: Data(newer.utf8))
        #expect(later.recoveryProblem == .unknown && later.processID == 7)
        // An older menu, which has no such field, decodes a newer snapshot as it always did.
        struct OlderMenuSnapshot: Decodable { let sessionID: UUID; let processID: Int32; let activeWorkID: String?; let stopping: Bool; var mode: DrainPhase? }
        var current = ServiceSessionSnapshot(sessionID: UUID(), processID: 9, activeWorkID: nil, stopping: false)
        for problem in RecoveryProblem.allCases {
            current.recoveryProblem = problem
            let bytes = try JSONEncoder().encode(current)
            #expect(try JSONDecoder().decode(OlderMenuSnapshot.self, from: bytes).processID == 9)
            #expect(try JSONDecoder().decode(ServiceSessionSnapshot.self, from: bytes) == current)
        }
    }
}
