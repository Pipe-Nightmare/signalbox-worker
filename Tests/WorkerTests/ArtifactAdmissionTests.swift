import Foundation
import AppKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

/// An owned scratch area: the cache root goes in `cache`, and `outside` is a sentinel directory
/// beside it, so "nothing left the cache" is something a test can look at.
private final class Scratch {
    let root: String
    let outside: String
    let cacheRoot: URL
    init() throws {
        // The cache refuses a linked root and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-artifact-tests-" + UUID().uuidString
        outside = root + "/outside"
        cacheRoot = URL(fileURLWithPath: root + "/cache", isDirectory: true)
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Data("sentinel".utf8).write(to: URL(fileURLWithPath: outside + "/sentinel"))
    }
    deinit { ArtifactTree.remove(root) }
    func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
    var outsideIntact: Bool {
        names(outside) == ["sentinel"] && (try? Data(contentsOf: URL(fileURLWithPath: outside + "/sentinel"))) == Data("sentinel".utf8)
    }
    /// Only the cache and the untouched sentinel exist beneath the scratch root.
    var untouched: Bool { names(root) == ["cache", "outside"] && outsideIntact }
}
private final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Serialized so this suite's file work does not crowd the timed checks in the suites beside it.
@Suite(.serialized) struct ArtifactAdmissionTests {
    private typealias Package = ArtifactPackageFixture.Package
    private func receiver(_ cache: ArtifactCache, capabilities: WorkerCapabilities? = ArtifactPackageFixture.capabilities,
                          limits: ArtifactLimits = ArtifactLimits()) -> ArtifactReceiver {
        ArtifactReceiver(cache: cache, capabilities: { capabilities }, limits: limits)
    }
    private func refusal<T>(_ body: () throws -> T) -> ArtifactRefusal? {
        do { _ = try body(); return nil } catch { return error as? ArtifactRefusal }
    }
    /// A full transfer through a fresh receiver, reported as its refusal.
    private func refused(_ package: Package, _ cache: ArtifactCache, capabilities: WorkerCapabilities? = ArtifactPackageFixture.capabilities,
                         limits: ArtifactLimits = ArtifactLimits(), chunk: Int = 16) -> ArtifactRefusal? {
        refusal { try ArtifactPackageFixture.send(package, to: receiver(cache, capabilities: capabilities, limits: limits), chunk: chunk) }
    }
    private func empty(_ cache: ArtifactCache) -> Bool {
        let snapshot = cache.snapshot()
        return snapshot.objects.isEmpty && snapshot.staging == 0 && snapshot.unowned == 0
    }
    private func stream(_ package: Package, to receiver: ArtifactReceiver, members: Range<Int>, chunk: Int = 16) throws {
        for member in package.header.members[members] {
            let data = try #require(package.bytes(member.path))
            var offset = 0
            repeat {
                let end = min(data.count, offset + chunk)
                try receiver.chunk(member: member.path, offset: offset, bytes: data.subdata(in: offset..<end))
                offset = end
            } while offset < data.count
        }
    }
    private func mode(_ path: String) -> Int {
        var info = stat()
        return lstat(path, &info) == 0 ? Int(info.st_mode & 0o777) : -1
    }
    private func isLink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }
    private func header(_ package: Package, adding members: [ArtifactMember] = [], dropping: Set<String> = [], totalDelta: Int = 0) -> ArtifactHeader {
        let kept = package.header.members.filter { !dropping.contains($0.path) } + members
        return ArtifactHeader(manifestDigest: package.header.manifestDigest, provenanceDigest: package.header.provenanceDigest,
                              members: kept, totalBytes: kept.reduce(0) { $0 + $1.size } + totalDelta)
    }
    private func offer(_ base: ArtifactOffer, candidate: String? = nil, plan: String? = nil, configuration: String? = nil,
                       partition: ArtifactPartition? = nil, environment: ArtifactEnvironment? = nil,
                       evidence: ArtifactRemoteEvidence?? = nil) -> ArtifactOffer {
        ArtifactOffer(manifestDigest: base.manifestDigest, provenanceDigest: base.provenanceDigest, candidateTree: candidate ?? base.candidateTree,
                      plan: plan ?? base.plan, configuration: configuration ?? base.configuration, partition: partition ?? base.partition,
                      environment: environment ?? base.environment, remoteEvidence: evidence ?? base.remoteEvidence)
    }
    private func capabilities(architecture: String = "arm64", xcodeVersion: String = "27.2", xcodeBuild: String = "18C99",
                              runtimeBuild: String = "24C101", models: [String] = ["iPhone-17"], verifier: String = "fixture-verifier",
                              major: UInt16 = 1, capacity: UInt32 = 1, kinds: [WorkKind] = [.simulatorUnit]) -> WorkerCapabilities {
        WorkerCapabilities(architecture: architecture, operatingSystemVersion: "27.2", operatingSystemBuild: "24C101", xcodeVersion: xcodeVersion,
            xcodeBuild: xcodeBuild, simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: runtimeBuild, modelIdentifiers: models)],
            verifierVersion: verifier, protocolVersion: ProtocolVersion(major: major, minor: 2), availableStorageBytes: 1_000_000_000,
            capacities: [ResourceCapacity(poolKind: "simulator", count: capacity)], allowedWorkKinds: kinds)
    }

    @Test func completeMatchingChunksPublishExactlyOneImmutableObject() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot, now: { 42 })
        let package = try ArtifactPackageFixture.makePackage()
        // The toolchain is read only while the transfer is being validated.
        let stages = Box<[ArtifactStage]>([]), holder = Box<ArtifactReceiver?>(nil)
        let first = ArtifactReceiver(cache: cache, capabilities: {
            if let receiver = holder.value { stages.value = stages.value + [receiver.status.stage] }
            return ArtifactPackageFixture.capabilities
        })
        holder.value = first
        defer { holder.value = nil }
        #expect(first.status == ArtifactTransferStatus())
        let admission = try #require(try ArtifactPackageFixture.send(package, to: first, chunk: 7))
        #expect(stages.value == [.validating, .validating])
        let record = admission.record
        #expect(!admission.alreadyCached && first.status.stage == .admitted && first.status.refusal == nil)
        #expect(first.status.receivedMembers == 7 && first.status.members == 7 && first.status.receivedBytes == package.header.totalBytes)
        #expect(first.status.manifestDigest == package.offer.manifestDigest.sha256 && first.status.candidateTree == "fixture-tree-0001")
        #expect(record.manifestDigest == package.offer.manifestDigest && record.provenanceDigest == package.offer.provenanceDigest)
        #expect(record.candidateTree == "fixture-tree-0001" && record.plan == "Unit" && record.configuration == "Debug" && record.partitionID == "unit-residual")
        #expect(record.bytes == package.header.totalBytes && record.members == 7 && record.entries == package.manifest.entries.count)
        #expect(record.admittedAtSeconds == 42 && record.owner == ArtifactCacheRecord.owner)
        // The object is named by the manifest digest and is exactly the declared tree.
        let object = try #require(cache.lookup(package.offer.manifestDigest))
        let directory = scratch.cacheRoot.path + "/objects/" + package.offer.manifestDigest.sha256
        #expect(object.record == record && object.package.path == directory + "/package")
        #expect(scratch.names(scratch.cacheRoot.path + "/objects") == [package.offer.manifestDigest.sha256])
        #expect(scratch.names(directory) == ["package", "record.json"] && scratch.names(directory + "/package") == ["manifest.json", "payload", "seal.json"])
        let observed = try ArtifactTree.inventory(object.package.appendingPathComponent("payload"), limits: ArtifactLimits())
        #expect(observed.entries.sorted { $0.path < $1.path } == package.manifest.entries)
        // Nothing of it is left writable by the cache itself.
        #expect(mode(directory) == 0o500 && mode(directory + "/package") == 0o500 && mode(directory + "/package/payload") == 0o500)
        #expect(mode(directory + "/record.json") == 0o400 && mode(directory + "/package/manifest.json") == 0o400)
        var snapshot = cache.snapshot()
        #expect(snapshot.objects == [record] && snapshot.bytes == record.bytes && snapshot.staging == 0 && snapshot.unowned == 0 && snapshot.pinned.isEmpty)
        // Offered again, the exact object is already there: nothing is sent or stored.
        let again = try #require(try first.begin(package.header, offer: package.offer))
        #expect(again.alreadyCached && again.record == record && first.status.stage == .cached)
        // Two transfers of one package still make one object; the later one keeps the earlier record.
        let other = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0002")
        let one = receiver(cache), two = receiver(cache)
        #expect(try ArtifactPackageFixture.send(other, to: one, stopAfter: 7) == nil)
        #expect(try ArtifactPackageFixture.send(other, to: two, stopAfter: 7) == nil)
        let won = try one.finish(), lost = try two.finish()
        #expect(!won.alreadyCached && lost.alreadyCached && lost.record == won.record && two.status.stage == .cached)
        snapshot = cache.snapshot()
        #expect(snapshot.objects.count == 2 && snapshot.staging == 0 && scratch.untouched)
    }

    @Test func declaredModesLinksAndSignatureBytesSurviveUnchanged() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        _ = try #require(try ArtifactPackageFixture.send(package, to: receiver(cache)))
        let object = try #require(cache.lookup(package.offer.manifestDigest))
        let payload = object.package.path + "/payload"
        #expect(mode(payload + "/Fixture.app/Fixture") == 0o555 && mode(payload + "/Dep.framework/Dep") == 0o555)
        #expect(mode(payload + "/Fixture.app/Info.plist") == 0o444 && mode(payload + "/Fixture.app") == 0o555)
        // The link is still a link with its declared target and mode, and it resolves inside the object.
        let link = payload + "/Fixture.app/DepLink"
        #expect(isLink(link) && mode(link) == 0o755)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "../Dep.framework")
        #expect(try Data(contentsOf: URL(fileURLWithPath: link + "/Dep")) == Data("synthetic dependency\n".utf8))
        // Signature resources and the producer's signature declarations are the bytes that were sent.
        #expect(try Data(contentsOf: URL(fileURLWithPath: payload + "/Fixture.app/_CodeSignature/CodeResources")) == Data("synthetic signature resource\n".utf8))
        let seal = try Data(contentsOf: object.package.appendingPathComponent("seal.json"))
        #expect(seal == package.sealBytes && ArtifactDigest(content: seal) == object.record.provenanceDigest)
        #expect(try Data(contentsOf: object.package.appendingPathComponent("manifest.json")) == package.manifestBytes)
        // Other declared modes, a wide-open link mode and an empty file are kept as declared too.
        let files = [ArtifactPackageFixture.File(path: "Fixture.xctestrun", data: Data("run\n".utf8), mode: 0o644),
                     ArtifactPackageFixture.File(path: "Fixture.app/Fixture", data: Data("exec\n".utf8), mode: 0o755),
                     ArtifactPackageFixture.File(path: "Fixture.app/empty", data: Data(), mode: 0o400),
                     ArtifactPackageFixture.File(path: "Dep.framework/Dep", data: Data("dep\n".utf8), mode: 0o500)]
        let varied = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0003", files: files, mutate: { entries in
            entries = entries.map {
                switch $0.path {
                case "Fixture.app/DepLink": ArtifactEntry(path: $0.path, kind: .symbolicLink, mode: 0o777, linkTarget: "../Dep.framework/Dep")
                case "Dep.framework": ArtifactEntry(path: $0.path, kind: .directory, mode: 0o755)
                default: $0
                }
            }
        })
        _ = try #require(try ArtifactPackageFixture.send(varied, to: receiver(cache), chunk: 3))
        let second = try #require(cache.lookup(varied.offer.manifestDigest)).package.path + "/payload"
        #expect(mode(second + "/Fixture.xctestrun") == 0o644 && mode(second + "/Fixture.app/Fixture") == 0o755 && mode(second + "/Dep.framework/Dep") == 0o500)
        #expect(mode(second + "/Fixture.app/empty") == 0o400 && mode(second + "/Dep.framework") == 0o755 && mode(second + "/Fixture.app/DepLink") == 0o777)
        #expect(try Data(contentsOf: URL(fileURLWithPath: second + "/Fixture.app/empty")).isEmpty)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: second + "/Fixture.app/DepLink") == "../Dep.framework/Dep")
        #expect(scratch.untouched)
    }

    @Test func corruptionTruncationAndOverrunAreRefusedAndLeaveNothing() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        // One byte changes in transit.
        var active = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(package, to: active, transit: ["payload/Dep.framework/Dep": Data("synthetic dependencY\n".utf8)]) }
                == ArtifactRefusal(.contentMismatch, path: "payload/Dep.framework/Dep"))
        #expect(active.status.stage == .refused && active.status.refusal == "contentMismatch" && active.status.refusalLabel == "Content does not match")
        #expect(active.status.refusalPath == "payload/Dep.framework/Dep" && empty(cache))
        // A refused transfer is over: later chunks and a finish belong to nothing.
        #expect(refusal { try active.chunk(member: "seal.json", offset: 0, bytes: Data([1])) } == ArtifactRefusal(.notReceiving))
        #expect(refusal { try active.finish() } == ArtifactRefusal(.notReceiving))
        // Finishing before every file arrived, between files and inside one.
        active = receiver(cache)
        #expect(try ArtifactPackageFixture.send(package, to: active, stopAfter: 3) == nil)
        #expect(refusal { try active.finish() } == ArtifactRefusal(.truncated, path: package.header.members[3].path))
        #expect(active.status.refusalLabel == "Transfer incomplete" && empty(cache))
        active = receiver(cache)
        #expect(try active.begin(package.header, offer: package.offer) == nil)
        try active.chunk(member: "manifest.json", offset: 0, bytes: package.manifestBytes.prefix(10))
        #expect(refusal { try active.finish() } == ArtifactRefusal(.truncated, path: "manifest.json") && empty(cache))
        // More bytes than the file was announced to have.
        active = receiver(cache)
        #expect(try active.begin(package.header, offer: package.offer) == nil)
        try stream(package, to: active, members: 0..<1)
        #expect(refusal { try active.chunk(member: "seal.json", offset: 0, bytes: package.sealBytes + Data([0])) } == ArtifactRefusal(.tooLarge, path: "seal.json"))
        #expect(active.status.refusalLabel == "Artifact too large" && empty(cache))
        // The sender announces the altered bytes honestly, but the manifest declares the original.
        var altered = package
        altered.files = altered.files.map { $0.path == "Dep.framework/Dep" ? .init(path: $0.path, data: Data("another dependency\n".utf8), mode: $0.mode) : $0 }
        altered.header = ArtifactPackageFixture.header(for: altered)
        #expect(refused(altered, cache) == ArtifactRefusal(.eligibility(.entryDigestMismatch), path: "Dep.framework/Dep"))
        #expect(empty(cache) && scratch.untouched)
    }

    @Test func incompatibleOrUnknownToolchainIsRefused() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let mismatches: [(WorkerCapabilities, ArtifactRejection, String)] = [
            (capabilities(architecture: "x86_64"), .architectureMismatch, "Toolchain does not match"),
            (capabilities(xcodeBuild: "18C100"), .xcodeMismatch, "Toolchain does not match"),
            (capabilities(xcodeVersion: "27.3"), .xcodeMismatch, "Toolchain does not match"),
            (capabilities(runtimeBuild: "24C102"), .runtimeMismatch, "Toolchain does not match"),
            (capabilities(models: ["iPhone-16"]), .modelMismatch, "Toolchain does not match"),
            (capabilities(verifier: "another-verifier"), .verifierMismatch, "Toolchain does not match"),
            (capabilities(major: 2), .protocolMismatch, "Toolchain does not match"),
            (capabilities(capacity: 0), .noSimulatorCapacity, "Work type not allowed"),
            (capabilities(kinds: [.simulatorUI]), .workKindNotAllowed, "Work type not allowed"),
        ]
        for (observed, rejection, label) in mismatches {
            let active = receiver(cache, capabilities: observed)
            #expect(refusal { try ArtifactPackageFixture.send(package, to: active) } == ArtifactRefusal(.eligibility(rejection)))
            #expect(active.status.stage == .refused && active.status.refusal == rejection.rawValue && active.status.refusalLabel == label && empty(cache))
        }
        // An unobserved toolchain is not assumed compatible.
        let unknown = receiver(cache, capabilities: nil)
        #expect(refusal { try ArtifactPackageFixture.send(package, to: unknown) } == ArtifactRefusal(.toolchainUnknown))
        #expect(unknown.status.refusal == "toolchainUnknown" && unknown.status.refusalLabel == "Capabilities unavailable" && empty(cache))
        // The controller's declared environment must be the manifest's own.
        var declared = package
        declared.offer = offer(package.offer, environment: ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2",
            xcodeBuild: "18C100", runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier"))
        #expect(refused(declared, cache) == ArtifactRefusal(.eligibility(.environmentMismatch)))
        // A Worker is a remote location: without the Studio's relocation evidence the package stays local.
        #expect(refused(try ArtifactPackageFixture.makePackage(relocationVerified: false), cache) == ArtifactRefusal(.eligibility(.relocationUnverified)))
        var foreign = package
        foreign.offer = offer(package.offer, evidence: .some(ArtifactRemoteEvidence(manifestDigest: ArtifactDigest(content: Data("other".utf8)), relocationVerified: true)))
        let proof = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(foreign, to: proof) } == ArtifactRefusal(.eligibility(.proofDigestMismatch)))
        #expect(proof.status.refusalLabel == "Remote eligibility not proven")
        #expect(empty(cache) && scratch.untouched)
    }

    @Test func undeclaredMissingAndParentlessContentIsRefused() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        // A file the manifest never declared travels with the rest.
        var extra = package
        extra.files.append(.init(path: "Fixture.app/Extra", data: Data("extra\n".utf8), mode: 0o444))
        extra.header = ArtifactPackageFixture.header(for: extra)
        #expect(refused(extra, cache) == ArtifactRefusal(.eligibility(.unexpectedEntry), path: "Fixture.app/Extra"))
        // A declared file never travels.
        var missing = package
        missing.files.removeAll { $0.path == "Fixture.app/Info.plist" }
        missing.header = ArtifactPackageFixture.header(for: missing)
        #expect(refused(missing, cache) == ArtifactRefusal(.eligibility(.missingEntry), path: "Fixture.app/Info.plist"))
        // A required dependency the manifest does not declare.
        #expect(refused(try ArtifactPackageFixture.makePackage(requiredPaths: ["Fixture.app", "Missing.framework"]), cache)
                == ArtifactRefusal(.eligibility(.undeclaredPath), path: "Missing.framework"))
        // A member whose parent directory is not declared: a real tree always holds its parents.
        let loose = ArtifactPackageFixture.baseFiles + [.init(path: "Loose/inner/file", data: Data("loose\n".utf8), mode: 0o444)]
        #expect(refused(try ArtifactPackageFixture.makePackage(files: loose, mutate: { $0.removeAll { $0.path == "Loose/inner" } }), cache)
                == ArtifactRefusal(.eligibility(.undeclaredPath), path: "Loose/inner"))
        // A path declared as a directory arrives as a file.
        let member = ArtifactMember(path: "payload/Fixture.app", size: 1, digest: ArtifactDigest(content: Data([7])))
        var clash = package
        clash.header = header(package, adding: [member])
        let clashing = receiver(cache)
        #expect(try clashing.begin(clash.header, offer: clash.offer) == nil)
        try stream(package, to: clashing, members: 0..<7)
        try clashing.chunk(member: member.path, offset: 0, bytes: Data([7]))
        #expect(refusal { try clashing.finish() } == ArtifactRefusal(.eligibility(.duplicateEntry), path: "Fixture.app"))
        // A chunk for a file the header never announced, and a header member outside the payload.
        let active = receiver(cache)
        #expect(try active.begin(package.header, offer: package.offer) == nil)
        #expect(refusal { try active.chunk(member: "payload/Fixture.app/Unknown", offset: 0, bytes: Data([1])) }
                == ArtifactRefusal(.undeclaredMember, path: "payload/Fixture.app/Unknown"))
        #expect(active.status.refusalLabel == "Undeclared content")
        for path in ["notes.txt", "payload/", "payload"] {
            let stray = ArtifactMember(path: path, size: 1, digest: ArtifactDigest(content: Data([0])))
            #expect(refusal { try receiver(cache).begin(header(package, adding: [stray]), offer: package.offer) } == ArtifactRefusal(.undeclaredMember, path: path))
        }
        // An unreadable declared entry could never be checked again, so it is not admitted.
        #expect(refused(try ArtifactPackageFixture.makePackage(mutate: { entries in
            entries = entries.map { $0.path == "Dep.framework" ? ArtifactEntry(path: $0.path, kind: .directory, mode: 0o300) : $0 }
        }), cache) == ArtifactRefusal(.eligibility(.invalidEntry), path: "Dep.framework"))
        let unreadable = ArtifactPackageFixture.baseFiles.map { $0.path == "Fixture.app/Info.plist" ? ArtifactPackageFixture.File(path: $0.path, data: $0.data, mode: 0o200) : $0 }
        #expect(refused(try ArtifactPackageFixture.makePackage(files: unreadable), cache) == ArtifactRefusal(.eligibility(.invalidEntry), path: "Fixture.app/Info.plist"))
        #expect(empty(cache) && scratch.untouched)
    }

    @Test func traversalLinkEscapeAndAbsolutePathsNeverLeaveTheCache() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let bytes = Data("escaped\n".utf8), digest = ArtifactDigest(content: bytes)
        // Names a sender might announce or send. None is ever used as a place on disk.
        let names = ["payload/../outside/x", "payload/../../outside/x", "payload/Fixture.app/../../../outside/x", "../outside/x", "/etc/passwd",
                     scratch.outside + "/x", "payload/" + scratch.outside + "/x", "payload//x", "payload/./x", "payload/a\\b", "payload/a\u{0}b"]
        for name in names {
            let announced = receiver(cache)
            #expect(refusal { try announced.begin(header(package, adding: [ArtifactMember(path: name, size: bytes.count, digest: digest)]), offer: package.offer) }?.reason
                    == .undeclaredMember)
            let sent = receiver(cache)
            #expect(try sent.begin(package.header, offer: package.offer) == nil)
            #expect(refusal { try sent.chunk(member: name, offset: 0, bytes: bytes) }?.reason == .undeclaredMember)
            #expect(empty(cache) && scratch.untouched)
        }
        // What a manifest might declare. Each is refused before any declared path is created.
        func link(_ path: String, _ target: String) -> ArtifactEntry { ArtifactEntry(path: path, kind: .symbolicLink, mode: 0o755, linkTarget: target) }
        func file(_ path: String) -> ArtifactEntry { ArtifactEntry(path: path, kind: .file, digest: digest, mode: 0o444) }
        let outside = scratch.outside
        let declarations: [(String, ArtifactRejection, (inout [ArtifactEntry]) -> Void)] = [
            ("traversing file", .unsafePath, { $0.append(file("../outside/x")) }),
            ("nested traversal", .unsafePath, { $0.append(file("Fixture.app/../../outside/x")) }),
            ("absolute file", .unsafePath, { $0.append(file(outside + "/x")) }),
            ("escaping link", .escapingLink, { $0.append(link("Fixture.app/Out", "../../outside")) }),
            ("deep escaping link", .escapingLink, { $0.append(link("Fixture.app/Out", "../Dep.framework/../../../outside")) }),
            ("absolute link", .escapingLink, { $0.append(link("Fixture.app/Out", outside)) }),
            ("absolute system link", .escapingLink, { $0.append(link("Fixture.app/Out", "/etc/passwd")) }),
            ("link to nothing declared", .undeclaredPath, { $0.append(link("Fixture.app/Out", "Missing")) }),
            ("link cycle", .linkCycle, { $0.append(link("Fixture.app/A", "B")); $0.append(link("Fixture.app/B", "A")) }),
        ]
        for (name, rejection, mutate) in declarations {
            let active = receiver(cache)
            let lying = try ArtifactPackageFixture.makePackage(mutate: mutate)
            #expect(refusal { try ArtifactPackageFixture.send(lying, to: active) }?.reason == .eligibility(rejection), "\(name)")
            #expect(active.status.refusalLabel == "Path not allowed", "\(name)")
            #expect(empty(cache) && scratch.untouched, "\(name)")
        }
        // Bytes sent for a path that runs through a declared link are never written through it.
        let through = ArtifactPackageFixture.baseFiles + [.init(path: "Fixture.app/DepLink/Injected", data: bytes, mode: 0o444)]
        let injected = try ArtifactPackageFixture.makePackage(files: through, mutate: { $0.removeAll { $0.path == "Fixture.app/DepLink" && $0.kind == .directory } })
        #expect(injected.header.members.contains { $0.path == "payload/Fixture.app/DepLink/Injected" })
        #expect(refused(injected, cache) == ArtifactRefusal(.eligibility(.linkAncestor), path: "Fixture.app/DepLink/Injected"))
        // An absolute dependency outside the declared roots.
        #expect(refused(try ArtifactPackageFixture.makePackage(requiredPaths: ["Fixture.app", "/Applications/Xcode.app"]), cache)
                == ArtifactRefusal(.eligibility(.unsafePath), path: "/Applications/Xcode.app"))
        #expect(refused(try ArtifactPackageFixture.makePackage(requiredPaths: ["Fixture.app", "../outside"]), cache)?.reason == .eligibility(.unsafePath))
        #expect(empty(cache) && scratch.untouched)
        // A refused name is reported shortened and without control characters.
        let reported = ArtifactRefusal(.header, path: "a\u{7}b\n" + String(repeating: "x", count: 400))
        #expect(reported.path?.hasPrefix("a?b?x") == true && reported.path?.unicodeScalars.count == 160)
    }

    @Test func interruptionNeverExposesAPartialObject() throws {
        let scratch = try Scratch()
        let package = try ArtifactPackageFixture.makePackage()
        let digest = package.offer.manifestDigest
        try interruptedTransfersLeaveNothing(scratch, package)
        // A process that died mid-transfer leaves staging behind. It is never an object, and the
        // next cleanup removes it.
        let dead = scratch.cacheRoot.path + "/staging/DEAD"
        try FileManager.default.createDirectory(atPath: dead + "/package/payload", withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: URL(fileURLWithPath: dead + "/package/payload/Fixture"))
        let reopened = try ArtifactCache(root: scratch.cacheRoot)
        #expect(reopened.lookup(digest) == nil && reopened.snapshot().objects.isEmpty && reopened.snapshot().staging == 1)
        // Cleanup leaves a live transfer's staging alone and removes only the abandoned one.
        let active = receiver(reopened)
        #expect(try ArtifactPackageFixture.send(package, to: active, stopAfter: 3) == nil)
        let report = reopened.cleanup(ArtifactCleanupPolicy(maximumBytes: 0, maximumAgeSeconds: 0))
        #expect(report.staleStaging == 1 && report.removed.isEmpty && reopened.snapshot().staging == 1)
        try stream(package, to: active, members: 3..<7)
        #expect(try !active.finish().alreadyCached && reopened.lookup(digest) != nil && reopened.snapshot().staging == 0)
        #expect(scratch.untouched)
    }

    /// The first owner of the cache root, gone by the time this returns.
    private func interruptedTransfersLeaveNothing(_ scratch: Scratch, _ package: Package) throws {
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let digest = package.offer.manifestDigest
        let active = receiver(cache)
        #expect(try ArtifactPackageFixture.send(package, to: active, chunk: 5, stopAfter: 5) == nil)
        // Bytes have arrived, but there is no object to find, pin or run.
        #expect(active.status.stage == .receiving && active.status.receivedMembers == 5 && active.status.receivedBytes > 0)
        #expect(cache.lookup(digest) == nil && !cache.pin(digest, owner: "attempt") && scratch.names(scratch.cacheRoot.path + "/objects").isEmpty)
        #expect(cache.snapshot().objects.isEmpty && cache.snapshot().staging == 1)
        // A second transfer is refused without disturbing the first.
        let other = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0002")
        #expect(refusal { try active.begin(other.header, offer: other.offer) } == ArtifactRefusal(.busy))
        #expect(active.status.stage == .receiving && active.status.candidateTree == "fixture-tree-0001" && cache.snapshot().staging == 1)
        // The link drops.
        active.abort()
        #expect(active.status.stage == .refused && active.status.refusal == "interrupted" && active.status.refusalLabel == "Transfer interrupted")
        #expect(empty(cache))
        active.abort()
        #expect(active.status.refusal == "interrupted")
        // A receiver that simply goes away takes what it had staged with it.
        do {
            let dropped = receiver(cache)
            #expect(try ArtifactPackageFixture.send(package, to: dropped, stopAfter: 2) == nil)
            withExtendedLifetime(dropped) { #expect(cache.snapshot().staging == 1) }
        }
        #expect(empty(cache))
    }

    @Test func pinnedObjectsSurviveAndCleanupVisitsOnlyOwnedUnreferencedObjects() throws {
        let scratch = try Scratch()
        let clock = Box<UInt64>(0)
        let cache = try ArtifactCache(root: scratch.cacheRoot, now: { clock.value })
        var digests: [ArtifactDigest] = [], sizes: Set<Int> = []
        for (index, time) in [UInt64(100), 200, 300, 400].enumerated() {
            clock.value = time
            let package = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-100\(index)")
            sizes.insert(try #require(try ArtifactPackageFixture.send(package, to: receiver(cache))).record.bytes)
            digests.append(package.offer.manifestDigest)
        }
        let names = digests.map(\.sha256)
        let each = try #require(sizes.count == 1 ? sizes.first : nil)
        // Things in and beside the cache that are not its objects.
        let objects = scratch.cacheRoot.path + "/objects"
        let recordless = String(repeating: "f", count: 64), misnamed = String(repeating: "e", count: 64), linked = String(repeating: "d", count: 64)
        try FileManager.default.createDirectory(atPath: objects + "/not-ours", withIntermediateDirectories: false)
        try Data("keep".utf8).write(to: URL(fileURLWithPath: objects + "/not-ours/keep"))
        try FileManager.default.createDirectory(atPath: objects + "/" + recordless + "/package", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: objects + "/" + misnamed + "/package", withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: objects + "/" + names[0] + "/record.json", toPath: objects + "/" + misnamed + "/record.json")
        #expect(symlink(scratch.outside, objects + "/" + linked) == 0)
        try Data("stray".utf8).write(to: URL(fileURLWithPath: scratch.cacheRoot.path + "/stray.txt"))
        func foreignIntact() -> Bool {
            scratch.names(objects + "/not-ours") == ["keep"] && scratch.names(objects + "/" + recordless) == ["package"]
                && scratch.names(objects + "/" + misnamed) == ["package", "record.json"] && isLink(objects + "/" + linked)
                && FileManager.default.fileExists(atPath: scratch.cacheRoot.path + "/stray.txt") && scratch.outsideIntact
        }
        #expect(cache.snapshot().unowned == 4 && cache.snapshot().objects.count == 4)
        // Only a real object can be referenced, and a referenced object cannot be evicted.
        #expect(cache.pin(digests[0], owner: "attempt-1") && cache.pin(digests[0], owner: "attempt-2") && !cache.pin(digests[0], owner: ""))
        for name in [recordless, misnamed, linked] { #expect(try !cache.pin(ArtifactDigest(sha256: name), owner: "attempt-1")) }
        #expect(cache.isPinned(digests[0]) && !cache.isPinned(digests[1]) && cache.snapshot().pinned == [names[0]])
        #expect(try !cache.evict(digests[0]) && !cache.evict(ArtifactDigest(sha256: recordless)))
        // A clock that reads earlier than an admission expires nothing.
        clock.value = 50
        var report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: .max, maximumAgeSeconds: 0))
        #expect(report.removed.isEmpty && report.skippedUnowned == 4)
        // Age: at 500 with a 250 second limit the two oldest are past it; the referenced one stays.
        clock.value = 500
        report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: .max, maximumAgeSeconds: 250))
        #expect(report.removed == [names[1]] && report.keptPinned == [names[0]] && report.kept == [names[2], names[3]])
        #expect(report.skippedUnowned == 4 && report.staleStaging == 0 && report.remainingBytes == 3 * each)
        #expect(cache.lookup(digests[1]) == nil && cache.lookup(digests[0]) != nil && foreignIntact())
        // Size: oldest unreferenced first, and only until the cache fits.
        report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: 2 * each, maximumAgeSeconds: .max))
        #expect(report.removed == [names[2]] && report.keptPinned == [names[0]] && report.kept == [names[3]] && report.remainingBytes == 2 * each)
        // A limit that cannot be met without the referenced object still leaves it.
        report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: 0, maximumAgeSeconds: 0))
        #expect(report.removed == [names[3]] && report.keptPinned == [names[0]] && report.remainingBytes == each)
        // One reference released is not all of them.
        cache.unpin(digests[0], owner: "attempt-1")
        #expect(cache.isPinned(digests[0]) && cache.cleanup(ArtifactCleanupPolicy(maximumBytes: 0, maximumAgeSeconds: 0)).removed.isEmpty)
        cache.unpin(digests[0], owner: "attempt-2"); cache.unpin(digests[0], owner: "attempt-2")
        #expect(!cache.isPinned(digests[0]) && cache.snapshot().pinned.isEmpty)
        report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: each, maximumAgeSeconds: .max))
        #expect(report.removed.isEmpty && report.kept == [names[0]])
        report = cache.cleanup(ArtifactCleanupPolicy(maximumBytes: 0, maximumAgeSeconds: .max))
        #expect(report.removed == [names[0]] && report.remainingBytes == 0 && cache.snapshot().objects.isEmpty)
        // Nothing foreign was visited, removed or followed, and a foreign directory squatting on an
        // object's name blocks admission rather than being replaced.
        #expect(foreignIntact() && cache.snapshot().unowned == 4 && cache.snapshot().staging == 0)
        let squatted = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-2000")
        try FileManager.default.createDirectory(atPath: objects + "/" + squatted.offer.manifestDigest.sha256, withIntermediateDirectories: false)
        let blocked = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(squatted, to: blocked) } == ArtifactRefusal(.storage))
        #expect(blocked.status.refusalLabel == "Cache storage unavailable" && cache.lookup(squatted.offer.manifestDigest) == nil)
        #expect(scratch.names(objects + "/" + squatted.offer.manifestDigest.sha256).isEmpty && cache.snapshot().staging == 0 && foreignIntact())
        // Storage that cannot take a transfer refuses it at the start.
        #expect(chmod(scratch.cacheRoot.path + "/staging", 0o500) == 0)
        #expect(refused(try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-2001"), cache) == ArtifactRefusal(.storage))
        #expect(chmod(scratch.cacheRoot.path + "/staging", 0o700) == 0)
    }

    @Test func theCacheRootMustBeCanonicalOwnedAndNeverAdopted() throws {
        let scratch = try Scratch()
        func refusedRoot(_ path: String) -> Bool {
            do { _ = try ArtifactCache(root: URL(fileURLWithPath: path, isDirectory: true)); return false }
            catch { return error as? ArtifactCacheFailure == .root }
        }
        #expect(refusedRoot("/"))
        #expect(refusedRoot(scratch.root + "/missing-parent/cache") && scratch.names(scratch.root) == ["outside"])
        // A link in the path, or as the root itself, is refused and nothing is created beyond it.
        #expect(symlink(scratch.outside, scratch.root + "/alias") == 0)
        #expect(refusedRoot(scratch.root + "/alias/cache") && refusedRoot(scratch.root + "/alias") && scratch.outsideIntact)
        // Somebody else's directory is never adopted, even when it sits where a cache was asked for.
        #expect(refusedRoot(scratch.outside) && scratch.outsideIntact)
        try FileManager.default.createDirectory(atPath: scratch.root + "/claimed", withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data(#"{"owner":"someone-else","version":1}"#.utf8).write(to: URL(fileURLWithPath: scratch.root + "/claimed/owner.json"))
        #expect(refusedRoot(scratch.root + "/claimed") && scratch.names(scratch.root + "/claimed") == ["owner.json"])
        // A directory other users could write is not a private cache.
        try FileManager.default.createDirectory(atPath: scratch.root + "/shared", withIntermediateDirectories: false)
        #expect(chmod(scratch.root + "/shared", 0o777) == 0 && refusedRoot(scratch.root + "/shared") && scratch.names(scratch.root + "/shared").isEmpty)
        // A new root is private and marked, and has one owner at a time: references and transfers in
        // progress are known only to that owner, so a second one could clean up what the first is using.
        let package = try ArtifactPackageFixture.makePackage()
        let record: ArtifactCacheRecord = try {
            let cache = try ArtifactCache(root: scratch.cacheRoot)
            #expect(scratch.names(scratch.cacheRoot.path) == ["objects", "owner.json", "staging"])
            var info = stat()
            #expect(lstat(scratch.cacheRoot.path, &info) == 0 && info.st_mode & 0o777 == 0o700)
            let record = try #require(try ArtifactPackageFixture.send(package, to: receiver(cache))).record
            #expect(cache.pin(package.offer.manifestDigest, owner: "attempt"))
            do { _ = try ArtifactCache(root: scratch.cacheRoot); Issue.record("a second owner opened the root") }
            catch { #expect(error as? ArtifactCacheFailure == .occupied) }
            #expect(cache.isPinned(package.offer.manifestDigest) && cache.lookup(package.offer.manifestDigest)?.record == record)
            return record
        }()
        // Once that owner is gone the root reopens with what it holds. References do not outlive the service.
        let reopened = try ArtifactCache(root: scratch.cacheRoot)
        #expect(reopened.lookup(package.offer.manifestDigest)?.record == record && !reopened.isPinned(package.offer.manifestDigest))
        // A cache whose own directories were replaced by links is refused.
        #expect(rmdir(scratch.cacheRoot.path + "/staging") == 0 && symlink(scratch.outside, scratch.cacheRoot.path + "/staging") == 0)
        #expect(refusedRoot(scratch.cacheRoot.path) && scratch.outsideIntact)
    }

    @Test func aCachedObjectDamagedOnDiskIsNeverReportedAsAdmitted() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let digest = package.offer.manifestDigest
        let active = receiver(cache)
        _ = try #require(try ArtifactPackageFixture.send(package, to: active))
        let member = try #require(cache.lookup(digest)).package.path + "/payload/Dep.framework/Dep"
        // The same object under another provenance, or for a toolchain that has since changed, is
        // refused and left exactly as it was.
        let resealed = try ArtifactPackageFixture.makePackage(seal: { $0["registration"] = "another-registration" })
        #expect(resealed.offer.manifestDigest == digest && resealed.offer.provenanceDigest != package.offer.provenanceDigest)
        #expect(refusal { try active.begin(resealed.header, offer: resealed.offer) } == ArtifactRefusal(.provenance))
        #expect(refusal { try receiver(cache, capabilities: capabilities(xcodeBuild: "18C100")).begin(package.header, offer: package.offer) }
                == ArtifactRefusal(.eligibility(.xcodeMismatch)))
        #expect(cache.lookup(digest) != nil)
        // Someone changes a cached file.
        #expect(chmod(member, 0o644) == 0)
        try Data("tampered dependency\n".utf8).write(to: URL(fileURLWithPath: member))
        #expect(chmod(member, 0o555) == 0)
        // While an attempt is using the object it is refused, not replaced under that attempt.
        #expect(cache.pin(digest, owner: "attempt"))
        #expect(refusal { try active.begin(package.header, offer: package.offer) } == ArtifactRefusal(.eligibility(.entryDigestMismatch), path: "Dep.framework/Dep"))
        #expect(active.status.stage == .refused && cache.lookup(digest) != nil)
        cache.unpin(digest, owner: "attempt")
        // Unreferenced, the damaged object is dropped and the package is received afresh.
        let admission = try #require(try ArtifactPackageFixture.send(package, to: active))
        #expect(!admission.alreadyCached && active.status.stage == .admitted && cache.snapshot().objects.count == 1)
        #expect(try Data(contentsOf: URL(fileURLWithPath: member)) == Data("synthetic dependency\n".utf8))
        // A changed mode is damage too.
        #expect(chmod(member, 0o755) == 0)
        #expect(try ArtifactPackageFixture.send(package, to: active)?.alreadyCached == false && mode(member) == 0o555)
        #expect(cache.snapshot().staging == 0 && scratch.untouched)
    }

    /// B-25: each export seals the product with its own intake registration, so a later run of the same tree streams a
    /// manifest the Worker already holds under another seal. Sent in full and validated, it replaces the older object;
    /// offered without bytes, used by an attempt, or not matching its offer, it is refused and the held object kept.
    @Test func aReExportOfAHeldManifestSentInFullReplacesItUnlessInUse() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let digest = package.offer.manifestDigest
        func streamed(_ sent: Package, offer: ArtifactOffer? = nil) throws -> ArtifactAdmission {
            let active = receiver(cache)
            do {
                #expect(try active.begin(sent.header, offer: offer ?? sent.offer, alwaysStream: true) == nil)
                try stream(sent, to: active, members: 0..<sent.header.members.count)
                return try active.finish()
            } catch { active.abort(); throw error }
        }
        _ = try #require(try ArtifactPackageFixture.send(package, to: receiver(cache)))
        let reexported = try ArtifactPackageFixture.makePackage(seal: { $0["registration"] = "next-intake-registration" })
        #expect(reexported.offer.manifestDigest == digest && reexported.offer.provenanceDigest != package.offer.provenanceDigest)
        // Without bytes, another seal is still refused and the held object is untouched.
        #expect(refusal { try receiver(cache).begin(reexported.header, offer: reexported.offer) } == ArtifactRefusal(.provenance))
        #expect(cache.lookup(digest)?.record.provenanceDigest == package.offer.provenanceDigest)
        // A re-export whose seal is not the one its offer names is refused before anything is held.
        #expect(refusal { try streamed(reexported, offer: package.offer) } == ArtifactRefusal(.provenance))
        // In use by an attempt, the held object is never replaced under it.
        #expect(cache.pin(digest, owner: "attempt"))
        #expect(refusal { try streamed(reexported) } == ArtifactRefusal(.provenance))
        #expect(cache.lookup(digest)?.record.provenanceDigest == package.offer.provenanceDigest)
        cache.unpin(digest, owner: "attempt")
        // Sent in full and validated against its offer, the re-export replaces it: one object, under the new seal.
        let replaced = try streamed(reexported)
        #expect(!replaced.alreadyCached && replaced.record.provenanceDigest == reexported.offer.provenanceDigest)
        let object = try #require(cache.lookup(digest))
        #expect(object.record.provenanceDigest == reexported.offer.provenanceDigest)
        #expect(try Data(contentsOf: object.package.appendingPathComponent("seal.json")) == reexported.sealBytes)
        // The same export sent again is the held object.
        #expect(try streamed(reexported).alreadyCached)
        // A re-export with a changed byte is refused and leaves the held object as it was.
        let tampered = try ArtifactPackageFixture.makePackage(seal: { $0["registration"] = "tampered-registration" })
        let changed = receiver(cache)
        #expect(try changed.begin(tampered.header, offer: tampered.offer, alwaysStream: true) == nil)
        let first = tampered.header.members[0], data = try #require(tampered.bytes(first.path))
        var altered = data
        altered[altered.startIndex] ^= 1
        #expect(refusal { try changed.chunk(member: first.path, offset: 0, bytes: altered) } == ArtifactRefusal(.contentMismatch, path: first.path))
        #expect(cache.lookup(digest)?.record.provenanceDigest == reexported.offer.provenanceDigest)
        #expect(cache.snapshot().objects.count == 1 && cache.snapshot().staging == 0 && scratch.untouched)
    }

    @Test func credentialsAndPrivateKeysNeverEnterTheCache() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        for name in ["Fixture.app/.env", "Fixture.app/.env.production", "Fixture.app/signing.p12", "Fixture.app/AuthKey.p8",
                     "Fixture.app/embedded.mobileprovision", "Fixture.app/id_rsa.pub", ".git/config", "DerivedData/Build/x", "SourcePackages/x"] {
            #expect(ArtifactContentPolicy.isForbidden(name), "\(name)")
            let package = try ArtifactPackageFixture.makePackage(files: ArtifactPackageFixture.baseFiles + [.init(path: name, data: Data("x".utf8), mode: 0o444)])
            #expect(refused(package, cache) == ArtifactRefusal(.forbiddenMember, path: "payload/" + name), "\(name)")
        }
        for name in ["Fixture.app/Info.plist", "Fixture.app/monkey.txt", "Fixture.app/keys/readme", "environment/x"] { #expect(!ArtifactContentPolicy.isForbidden(name)) }
        // Declared only in the manifest, as a directory that carries no bytes.
        let declared = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(try ArtifactPackageFixture.makePackage(mutate: { $0.append(ArtifactEntry(path: ".ssh", kind: .directory, mode: 0o555)) }), to: declared) }
                == ArtifactRefusal(.forbiddenMember, path: ".ssh"))
        #expect(declared.status.refusalLabel == "Forbidden content")
        // Private-key armour inside an innocently named file, split across chunk boundaries.
        let key = Data(("release notes\n-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----\n").utf8)
        let armoured = try ArtifactPackageFixture.makePackage(files: ArtifactPackageFixture.baseFiles + [.init(path: "Fixture.app/notes.txt", data: key, mode: 0o444)])
        for chunk in [1, 7, 64] {
            #expect(refused(armoured, cache, chunk: chunk) == ArtifactRefusal(.forbiddenMember, path: "payload/Fixture.app/notes.txt"), "chunk \(chunk)")
        }
        // Text that only mentions a key is ordinary content.
        let mention = try ArtifactPackageFixture.makePackage(files: ArtifactPackageFixture.baseFiles + [.init(path: "Fixture.app/notes.txt", data: Data("no PRIVATE KEY here\n".utf8), mode: 0o444)])
        #expect(refused(mention, cache, chunk: 3) == nil)
        #expect(cache.snapshot().objects.count == 1 && cache.snapshot().staging == 0 && scratch.untouched)
    }

    /// B-18: the default bound holds a real app-hosted unit product. Sizes are only announced, so nothing that large is
    /// written: a header adding up to exactly the bound opens a transfer, as does Moon Cola's 102 MiB product (over the
    /// old 64 MiB bound), and one byte more is refused before any byte is accepted.
    /// B-19: the package header has the 4 MiB metadata bound, not the 64 KiB control frame's. A header one byte
    /// over the old bound, and one exactly at the new bound, are read; one byte more is refused as `tooLarge` at
    /// `header` before anything is allocated. Lengths only: no large header is built.
    @Test func thePackageHeaderHasTheMetadataBoundNotTheControlFrames() throws {
        let scratch = try Scratch()
        let open = receiver(try ArtifactCache(root: scratch.cacheRoot))
        func length(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).bigEndian) { Data($0) } }
        let bound = ArtifactLimits().maximumMetadataBytes
        #expect(bound == 4 * 1024 * 1024)
        for accepted in [65_537, 167_299, bound] { #expect(try open.headerLength(length(accepted)) == accepted) }
        #expect(throws: ArtifactRefusal(.tooLarge, path: "header")) { try open.headerLength(length(bound + 1)) }
        #expect(throws: ArtifactRefusal(.header, path: "header")) { try open.headerLength(length(0)) }
    }

    @Test func theDefaultBoundAdmitsExactlyTwoHundredFiftySixMiB() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let bound = 256 * 1024 * 1024
        #expect(ArtifactLimits().maximumBytes == bound)
        let index = try #require(package.header.members.firstIndex { $0.path.hasPrefix("payload/") })
        func announcing(_ total: Int) -> ArtifactHeader {
            var members = package.header.members
            let member = members[index]
            members[index] = ArtifactMember(path: member.path, size: total - (package.header.totalBytes - member.size), digest: member.digest)
            return ArtifactHeader(manifestDigest: package.header.manifestDigest, provenanceDigest: package.header.provenanceDigest,
                                  members: members, totalBytes: total)
        }
        for total in [bound, 107_139_188] {
            let open = receiver(cache)
            #expect(try open.begin(announcing(total), offer: package.offer) == nil)
            #expect(open.status.stage == .receiving && open.status.totalBytes == total)
            open.abort()
            #expect(empty(cache))
        }
        let over = receiver(cache)
        #expect(refusal { try over.begin(announcing(bound + 1), offer: package.offer) }?.reason == .tooLarge)
        #expect(over.status.stage == .refused && over.status.refusal == ArtifactRefusalReason.tooLarge.code)
        #expect(empty(cache) && scratch.untouched)
    }

    @Test func transferBoundsAndOrderAreEnforced() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        // The default chunk bound is the bulk stream's own.
        #expect(ArtifactLimits().chunkBytes == ProductTransfer.maximumChunkBytes && ArtifactLimits().maximumBytes == 256 * 1024 * 1024)
        var limits = ArtifactLimits()
        limits.chunkBytes = 8
        var active = receiver(cache, limits: limits)
        #expect(try active.begin(package.header, offer: package.offer) == nil)
        #expect(refusal { try active.chunk(member: "manifest.json", offset: 0, bytes: package.manifestBytes.prefix(9)) } == ArtifactRefusal(.oversizedChunk, path: "manifest.json"))
        #expect(active.status.refusalLabel == "Transfer malformed" && empty(cache))
        limits = ArtifactLimits(); limits.maximumBytes = package.header.totalBytes - 1
        #expect(refused(package, cache, limits: limits)?.reason == .tooLarge)
        limits = ArtifactLimits(); limits.maximumMetadataBytes = 16
        #expect(refused(package, cache, limits: limits) == ArtifactRefusal(.tooLarge, path: "manifest.json"))
        limits = ArtifactLimits(); limits.maximumEntries = 4
        #expect(refused(package, cache, limits: limits) == ArtifactRefusal(.tooLarge))
        // Few enough files to announce, but more declared entries than the cache will hold as one object.
        limits.maximumEntries = 6
        #expect(package.header.members.count == 7 && package.manifest.entries.count == 9 && refused(package, cache, limits: limits) == ArtifactRefusal(.tooLarge))
        // A header that does not add up.
        let stray = ArtifactMember(path: "payload/Fixture.app/Info.plist", size: 1, digest: ArtifactDigest(content: Data([0])))
        let negative = ArtifactMember(path: "payload/Fixture.app/Negative", size: -1, digest: ArtifactDigest(content: Data()))
        let headers: [(ArtifactHeader, ArtifactRefusal)] = [
            (header(package, totalDelta: 1), ArtifactRefusal(.header)),
            (header(package, adding: [stray]), ArtifactRefusal(.header, path: stray.path)),
            (header(package, adding: [negative]), ArtifactRefusal(.header, path: negative.path)),
            (header(package, dropping: ["manifest.json"]), ArtifactRefusal(.header)),
            (header(package, dropping: ["seal.json"]), ArtifactRefusal(.header)),
            (ArtifactHeader(manifestDigest: package.header.manifestDigest, provenanceDigest: package.header.provenanceDigest, members: [], totalBytes: 0), ArtifactRefusal(.header)),
        ]
        for (announced, expected) in headers {
            #expect(refusal { try receiver(cache).begin(announced, offer: package.offer) } == expected)
        }
        // Chunks arrive for the right file, at the right place, and never empty unless the file is.
        let wrong: [(String, Int, Data)] = [("seal.json", 0, package.sealBytes.prefix(4)), ("manifest.json", 5, package.manifestBytes.prefix(4)),
                                            ("manifest.json", 0, Data())]
        for (member, offset, bytes) in wrong {
            active = receiver(cache)
            #expect(try active.begin(package.header, offer: package.offer) == nil)
            #expect(refusal { try active.chunk(member: member, offset: offset, bytes: bytes) } == ArtifactRefusal(.outOfOrder, path: member))
            #expect(empty(cache))
        }
        active = receiver(cache)
        #expect(try ArtifactPackageFixture.send(package, to: active, stopAfter: 7) == nil)
        #expect(refusal { try active.chunk(member: "seal.json", offset: 0, bytes: Data([1])) } == ArtifactRefusal(.outOfOrder, path: "seal.json"))
        // An empty file is one empty chunk, exactly once.
        let hollow = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0004",
            files: [.init(path: "A.empty", data: Data(), mode: 0o444)] + ArtifactPackageFixture.baseFiles)
        #expect(hollow.header.members[2].path == "payload/A.empty" && hollow.header.members[2].size == 0)
        active = receiver(cache)
        #expect(try active.begin(hollow.header, offer: hollow.offer) == nil)
        try stream(hollow, to: active, members: 0..<3)
        #expect(active.status.receivedMembers == 3)
        #expect(refusal { try active.chunk(member: "payload/A.empty", offset: 0, bytes: Data()) } == ArtifactRefusal(.outOfOrder, path: "payload/A.empty"))
        #expect(refused(hollow, cache) == nil && cache.snapshot().objects.count == 1)
        // With nothing open there is nothing to add to or finish, and the status says so.
        let idle = receiver(cache)
        #expect(refusal { try idle.chunk(member: "manifest.json", offset: 0, bytes: Data([1])) } == ArtifactRefusal(.notReceiving))
        #expect(refusal { try idle.finish() } == ArtifactRefusal(.notReceiving) && idle.status.stage == .idle)
        idle.abort()
        #expect(idle.status.stage == .idle && cache.snapshot().staging == 0 && scratch.untouched)
    }

    @Test func provenanceSignatureDeclarationsAndTheOfferAreBound() throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let other = try ArtifactPackageFixture.makePackage(candidate: "fixture-tree-0009")
        // What the trusted offer names is what must be announced.
        #expect(refusal { try receiver(cache).begin(package.header, offer: other.offer) } == ArtifactRefusal(.eligibility(.manifestDigestMismatch)))
        let resealed = try ArtifactPackageFixture.makePackage(seal: { $0["registration"] = "someone-else" })
        #expect(refusal { try receiver(cache).begin(resealed.header, offer: package.offer) } == ArtifactRefusal(.provenance))
        let disguised = ArtifactHeader(manifestDigest: package.header.manifestDigest, provenanceDigest: package.header.provenanceDigest,
                                       members: resealed.header.members, totalBytes: resealed.header.totalBytes)
        let pretender = receiver(cache)
        #expect(refusal { try pretender.begin(disguised, offer: package.offer) } == ArtifactRefusal(.provenance))
        #expect(pretender.status.refusalLabel == "Provenance does not match")
        // Another manifest's bytes, or no manifest at all, announced under the trusted digest.
        var swapped = package
        swapped.manifestBytes = other.manifestBytes
        swapped.header = ArtifactPackageFixture.header(for: swapped)
        let swapping = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(swapped, to: swapping) } == ArtifactRefusal(.eligibility(.manifestDigestMismatch)))
        #expect(swapping.status.refusalLabel == "Manifest does not match")
        swapped.manifestBytes = Data("{}".utf8)
        swapped.header = ArtifactPackageFixture.header(for: swapped)
        #expect(refused(swapped, cache) == ArtifactRefusal(.eligibility(.invalidManifest)))
        // A seal that names another manifest, or declares nothing a consumer can check.
        #expect(refused(try ArtifactPackageFixture.makePackage(seal: { $0["manifestDigest"] = ["sha256": String(repeating: "0", count: 64)] }), cache) == ArtifactRefusal(.provenance))
        #expect(refused(try ArtifactPackageFixture.makePackage(seal: { $0["signatures"] = nil }), cache) == ArtifactRefusal(.provenance))
        // A signature declared for something that is not a declared member, or for a link.
        let unsigned = receiver(cache)
        #expect(refusal { try ArtifactPackageFixture.send(try ArtifactPackageFixture.makePackage(seal: { $0["signatures"] = ["Missing.app": "x"] }), to: unsigned) }
                == ArtifactRefusal(.signatureDeclaration, path: "Missing.app"))
        #expect(unsigned.status.refusalLabel == "Signature declaration invalid")
        #expect(refused(try ArtifactPackageFixture.makePackage(seal: { $0["signatures"] = ["Fixture.app/DepLink": "x"] }), cache)
                == ArtifactRefusal(.signatureDeclaration, path: "Fixture.app/DepLink"))
        // The work the controller declared must be the work the manifest binds.
        let residual = ArtifactPartition(identifier: "unit-other", kind: .simulatorUnit, bundlePaths: ["Fixture.app"], testIdentifiers: [], isResidual: true)
        let offers: [(ArtifactOffer, ArtifactRejection)] = [
            (offer(package.offer, candidate: "another-tree"), .candidateMismatch), (offer(package.offer, plan: "UI"), .planMismatch),
            (offer(package.offer, configuration: "Release"), .configurationMismatch), (offer(package.offer, partition: residual), .partitionMismatch),
        ]
        for (declared, rejection) in offers {
            var mismatched = package
            mismatched.offer = declared
            let active = receiver(cache)
            #expect(refusal { try ArtifactPackageFixture.send(mismatched, to: active) } == ArtifactRefusal(.eligibility(rejection)))
            #expect(active.status.refusalLabel == "Declared work does not match" && active.status.candidateTree == declared.candidateTree)
        }
        #expect(empty(cache) && scratch.untouched)
    }

    @Test func fixturesRunTheRealReceiverAndLeaveNothingBehind() throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let admitted = try ArtifactPackageFixture.run("admitted", scratch: root)
        #expect(admitted.status.stage == .admitted && admitted.cache.objects.count == 1 && admitted.cache.staging == 0)
        #expect(admitted.cache.objects[0].manifestDigest.sha256 == admitted.status.manifestDigest && admitted.cache.objects[0].admittedAtSeconds == 0)
        #expect(!admitted.executionEnabled && !admitted.nativeSignatureChecked && admitted.label.contains("synthetic"))
        #expect(admitted.members.count == 7 && admitted.symbolicLinks == 1 && admitted.executableFiles == 2 && admitted.signedPaths == ["Fixture.app"])
        #expect(admitted.objectTree.contains { $0.path == "payload/Fixture.app/DepLink" && $0.kind == "symbolicLink" && $0.linkTarget == "../Dep.framework" && $0.sha256 == nil })
        #expect(admitted.objectTree.contains { $0.path == "payload/Fixture.app/Fixture" && $0.kind == "file" && $0.mode == "555" })
        #expect(admitted.objectTree.first { $0.path == "manifest.json" }?.sha256 == admitted.members.first { $0.path == "manifest.json" }?.sha256)
        let receiving = try ArtifactPackageFixture.run("receiving", scratch: root)
        #expect(receiving.status.stage == .receiving && receiving.status.receivedMembers == 4 && receiving.status.members == 7)
        #expect(receiving.cache.objects.isEmpty && receiving.cache.staging == 1 && receiving.objectTree.isEmpty)
        let corrupt = try ArtifactPackageFixture.run("corrupt", scratch: root)
        #expect(corrupt.status.stage == .refused && corrupt.status.refusal == "contentMismatch" && corrupt.status.refusalPath == "payload/Dep.framework/Dep")
        let escape = try ArtifactPackageFixture.run("escape", scratch: root)
        #expect(escape.status.stage == .refused && escape.status.refusal == "escapingLink" && escape.status.refusalLabel == "Path not allowed")
        #expect(escape.status.refusalPath == "Fixture.app/DepLink")
        let toolchain = try ArtifactPackageFixture.run("toolchain", scratch: root)
        #expect(toolchain.status.stage == .refused && toolchain.status.refusal == "xcodeMismatch" && toolchain.status.refusalLabel == "Toolchain does not match")
        for refused in [corrupt, escape, toolchain] { #expect(refused.cache.objects.isEmpty && refused.cache.staging == 0 && refused.objectTree.isEmpty) }
        for replay in [admitted, receiving, corrupt, escape, toolchain] { #expect(replay.leftovers.isEmpty) }
        // Every fixture removed the cache it made; the caller's scratch holds only what it held before.
        #expect(scratch.names(scratch.root) == ["outside"] && scratch.outsideIntact)
        // A storage root reached through a link is resolved, as BuildDrive is.
        #expect(symlink(scratch.outside, scratch.root + "/alias") == 0)
        #expect(try ArtifactPackageFixture.run("admitted", scratch: URL(fileURLWithPath: scratch.root + "/alias")).status.stage == .admitted && scratch.outsideIntact)
        #expect(throws: ArtifactPackageFixture.Invalid.self) { try ArtifactPackageFixture.run("live", scratch: root) }
        #expect(throws: ArtifactPackageFixture.Invalid.self) { try ArtifactPackageFixture.run("admitted", scratch: URL(fileURLWithPath: scratch.root + "/missing")) }
        #expect(throws: ArtifactPackageFixture.Invalid.self) { try ArtifactPackageFixture.run("admitted", scratch: URL(fileURLWithPath: scratch.outside + "/sentinel")) }
    }

    @Test @MainActor func transferErrorAndCountLabelsCoverEveryLocaleAndFixturesRenderAndExport() async throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let labels = ["Artifact transfer", "Files received", "Bytes received", "Refused path", "Candidate", "Plan", "Partition", "Manifest hash",
                      "Provenance hash", "Cached artifacts", "Pinned artifacts", "Cache bytes", "Symbolic links", "Executable files",
                      "Fixture — synthetic package"] + ArtifactStage.allCases.map(\.label) + ArtifactRefusalReason.labels
        #expect(Set(labels).count == 40 && labels.count == 40)
        // Every refusal, Core's and the receiver's own, reads as one of the translated labels.
        let own: [ArtifactRefusalReason] = [.header, .undeclaredMember, .forbiddenMember, .outOfOrder, .oversizedChunk, .tooLarge, .truncated,
                                            .contentMismatch, .provenance, .signatureDeclaration, .toolchainUnknown, .storage, .interrupted, .busy, .notReceiving]
        let core: [ArtifactRejection] = [.invalidDigest, .unsupportedManifestVersion, .invalidManifest, .manifestDigestMismatch, .candidateMismatch,
            .planMismatch, .configurationMismatch, .partitionMismatch, .unsafePath, .duplicateEntry, .invalidEntry, .undeclaredPath, .escapingLink,
            .linkCycle, .linkAncestor, .missingEntry, .unverifiedEntry, .entryDigestMismatch, .entryMetadataMismatch, .unexpectedEntry,
            .environmentMismatch, .architectureMismatch, .xcodeMismatch, .runtimeMismatch, .modelMismatch, .verifierMismatch, .protocolMismatch,
            .workKindNotAllowed, .noSimulatorCapacity, .remotePointerUI, .remotePhysicalDevice, .relocationUnverified, .simulatorUIUnverified,
            .pathSensitivityUnverified, .hardwareUnverified, .proofDigestMismatch]
        #expect(Set((own + core.map { .eligibility($0) }).map(\.label)) == Set(ArtifactRefusalReason.labels))
        #expect(ArtifactRefusalReason.eligibility(.escapingLink).code == "escapingLink" && ArtifactRefusalReason.busy.code == "busy")
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label, "\(language): \(label)") }
            }
        }
        // Every fixture renders and every language renders, one of each at a time: other suites share
        // the main thread and some of their checks are timed (ISSUES.md B-03).
        #expect(ArtifactPackageFixture.names.count == WorkerStrings.languages.count)
        for (index, (name, language)) in zip(ArtifactPackageFixture.names, WorkerStrings.languages).enumerated() {
            let replay = try ArtifactPackageFixture.run(name, scratch: root)
            let image = try #require(NSBitmapImageRep(data: NativeArtifactCapture.png(replay: replay, language: language, dark: index % 2 == 1)))
            #expect(image.pixelsWide == 880 && image.pixelsHigh > 200)
            await Task.yield()
        }
        // With no transfer yet the view says so, and shows the empty cache.
        let idle = try #require(NSBitmapImageRep(data: NativePairingCapture.render(ArtifactView(status: ArtifactTransferStatus(), cache: ArtifactCacheSnapshot()).frame(width: 440))))
        #expect(idle.pixelsHigh > 100)
        let options = try WorkerOptions.parse(["--artifact-fixture", "admitted", "--artifact-scratch", scratch.root])
        #expect(options.artifactFixture == "admitted" && options.artifactScratch == scratch.root)
        for arguments in [["--artifact-fixture", "live", "--artifact-scratch", scratch.root], ["--artifact-fixture", "admitted"],
                          ["--artifact-scratch", scratch.root], ["--artifact-fixture", "admitted", "--artifact-scratch", "relative"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(arguments) }
        }
        try WorkerOptions.parse(["--artifact-fixture", "escape", "--artifact-scratch", scratch.root, "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--artifact-fixture", "admitted", "--artifact-scratch", scratch.root, "--language", "de", "--capture", "/dev/null"]).export()
        #expect(throws: (any Error).self) {
            try WorkerOptions.parse(["--artifact-fixture", "admitted", "--artifact-scratch", scratch.root + "/missing", "--capture", "/dev/null"]).export()
        }
        #expect(scratch.names(scratch.root) == ["outside"] && scratch.outsideIntact)
    }
}

extension ArtifactAdmissionTests {
    private func framed(_ bytes: Data) -> Data {
        withUnsafeBytes(of: UInt32(bytes.count).bigEndian) { Data($0) } + bytes
    }

    private func wire(_ package: Package) throws -> Data {
        var bytes = try framed(JSONEncoder().encode(package.header))
        for member in package.header.members { bytes.append(try #require(package.bytes(member.path))) }
        return bytes
    }

    @MainActor private func link(_ cache: ArtifactCache?) async throws
        -> (ControllerConnection, ControllerFixtureDialer, ProductLane, ProductSession) {
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let peer = PairingFixture.peer
        let pending = try store.propose(peer: peer, binding: Data(repeating: 7, count: 64))
        try store.approve(token: pending.token)
        let dialer = ControllerFixtureDialer()
        let session = ProductSession(controller: peer.identity, presentationID: UUID(), worker: PairingFixture.worker.machine)
        dialer.controlBytes = try ControlFrameCodec.encode(.init(version: .init(minor: 3),
            requestID: session.presentationID, operation: .presentController(peer.identity)))
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
        try await connection.reconnect(.init(host: "fixture.invalid", port: 4433))
        let lane = try connection.productLane(cache: cache)
        let presentation = try await connection.receiveControl()
        #expect(try lane.route(presentation, capabilities: nil))
        #expect(throws: PairingFailure.wrongOperation) { try lane.route(presentation, capabilities: nil) }
        return (connection, dialer, lane, session)
    }

    private func request(_ package: Package, _ bytes: Data, _ session: ProductSession) throws -> Data {
        let offer = try ProductOffer(session: session, manifest: package.manifest, evidence: #require(package.offer.remoteEvidence),
                                     byteCount: UInt64(bytes.count), packageDigest: ArtifactDigest(content: bytes))
        return try ControlFrameCodec.encode(.init(version: .init(minor: 4), requestID: UUID(), operation: .productOffer(offer)))
    }

    @Test @MainActor func pairedTransferReplaysEveryByteWithoutBlockingControl() async throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage(files: ArtifactPackageFixture.baseFiles + [
            .init(path: "Z-empty", data: Data(), mode: 0o444)])
        let bytes = try wire(package)
        let digest = package.offer.manifestDigest
        let (connection, dialer, lane, session) = try await link(cache)
        defer { connection.close() }
        let heartbeat = try ControlFrameCodec.encode(.init(requestID: UUID(), operation: .heartbeat(sequence: 9)))
        for replay in [false, true] {
            let offer = try request(package, bytes, session)
            dialer.first().feed(offer + heartbeat)
            let split = replay ? 2 : bytes.count - 7
            let first = Data(bytes.prefix(split)), second = Data(bytes.dropFirst(split))
            var sender = try ProductTransfer(request: offer, session: session)
            try sender.append(at: 0, bytes: first)
            try sender.append(at: UInt64(split), bytes: second)
            let frame = try await connection.receiveControl()
            dialer.last().feed(framed(first) + framed(second)) {
                let pulse = try await connection.receiveControl()
                #expect(pulse.operation == .heartbeat(sequence: 9))
                #expect(try await lane.route(pulse, capabilities: nil) == false)
                #expect(dialer.first().frames().count == (replay ? 1 : 0))
            }
            #expect(try lane.route(frame, capabilities: ArtifactPackageFixture.capabilities))
            #expect(throws: PairingFailure.wrongOperation) { try lane.route(frame, capabilities: nil) }
            let task = try #require(lane.delivery)
            let admission = try await task.value
            #expect(admission.alreadyCached == replay)
            #expect(admission.record.partitionID == package.manifest.partition.identifier)
            #expect(cache.snapshot().objects.count == 1 && cache.snapshot().staging == 0)
            let response = try #require(dialer.first().frames().last)
            let ack = try sender.confirm(ControlFrameCodec.encode(response), from: session)
            #expect(ack.source == .received && ack.manifestDigest == digest)
            if !replay { #expect(cache.pin(digest, owner: "fixture")) }
            print("PAIRED_ARTIFACT digest=\(digest.sha256) partition=\(admission.record.partitionID) cached=\(admission.alreadyCached) reply=\(ack.source)")
        }
        defer { cache.unpin(digest, owner: "fixture") }
        var altered = bytes
        altered[bytes.count - 1] ^= 1
        dialer.first().feed(try request(package, bytes, session))
        dialer.last().feed(framed(altered))
        let frame = try await connection.receiveControl()
        #expect(try lane.route(frame, capabilities: ArtifactPackageFixture.capabilities))
        let delivery = try #require(lane.delivery)
        await #expect(throws: ProductTransferRejection.digestMismatch) { try await delivery.value }
        #expect(dialer.first().frames().count == 2)
        #expect(cache.lookup(digest) != nil && cache.snapshot().staging == 0)
        print("PAIRED_ARTIFACT changedByte=digestMismatch acknowledgements=\(dialer.first().frames().count)")
    }

    /// B-19 with Core B-03: a product whose header and manifest are each over 64 KiB (Moon Cola's are about 167 KB
    /// and 204 KB) crosses the paired route in 64 KiB records and is admitted and acknowledged.
    @Test @MainActor func aProductWithAHeaderOverSixtyFourKiBIsReceivedOnThePairedRoute() async throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let many = (0..<400).map { index in
            ArtifactPackageFixture.File(path: "Fixture.app/Resources/" + String(format: "member-%04d-", index)
                + String(repeating: "r", count: 96) + ".txt", data: Data("member \(index)".utf8), mode: 0o444)
        }
        let package = try ArtifactPackageFixture.makePackage(files: ArtifactPackageFixture.baseFiles + many)
        let headerBytes = try JSONEncoder().encode(package.header)
        #expect(headerBytes.count > 65_536)
        let bytes = try wire(package)
        let (connection, dialer, lane, session) = try await link(cache)
        defer { connection.close() }
        let offer = try request(package, bytes, session)
        #expect(offer.count > 65_536 + 4)
        dialer.first().feed(offer)
        var sender = try ProductTransfer(request: offer, session: session)
        var records = Data(), offset = 0
        while offset < bytes.count {
            let chunk = Data(bytes[offset..<min(bytes.count, offset + ProductTransfer.maximumChunkBytes)])
            try sender.append(at: UInt64(offset), bytes: chunk)
            records.append(framed(chunk))
            offset += chunk.count
        }
        let frame = try await connection.receiveControl()
        dialer.last().feed(records)
        #expect(try lane.route(frame, capabilities: ArtifactPackageFixture.capabilities))
        let admission = try await #require(lane.delivery).value
        #expect(admission.alreadyCached == false && cache.snapshot().objects.count == 1)
        let ack = try sender.confirm(ControlFrameCodec.encode(#require(dialer.first().frames().last)), from: session)
        #expect(ack.source == .received && ack.manifestDigest == package.offer.manifestDigest)
        print("PAIRED_ARTIFACT header=\(headerBytes.count) offer=\(offer.count) members=\(package.header.members.count) reply=\(ack.source)")
    }

    @Test @MainActor func pairedRefusalsLeaveNoPartialObject() async throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let bytes = try wire(package)
        var bad = package
        bad.files[0].path = "../escape"
        bad.header = ArtifactPackageFixture.header(for: bad)
        let unsafe = try wire(bad)
        let partial = Data(bytes.dropLast())
        let wrongOrder = framed(Data(bytes.suffix(1))) + framed(partial)
        for (offered, bulk) in [(bytes, framed(partial)), (bytes, Data([0,1,0,1])),
                                (bytes, framed(bytes + Data([0]))), (bytes, wrongOrder),
                                (unsafe, framed(unsafe)), (Data([0,1,0,1]), framed(Data([0,1,0,1]))),
                                (partial, framed(partial))] {
            let (connection, dialer, lane, session) = try await link(cache)
            defer { connection.close() }
            dialer.first().feed(try request(package, offered, session))
            dialer.last().feed(bulk)
            let frame = try await connection.receiveControl()
            #expect(try lane.route(frame, capabilities: ArtifactPackageFixture.capabilities))
            let delivery = try #require(lane.delivery)
            await #expect(throws: (any Error).self) { try await delivery.value }
            #expect(dialer.first().frames().isEmpty && empty(cache) && scratch.untouched)
        }
    }

    @Test @MainActor func productRequiresCurrentPresentationWorkerAndPeer() async throws {
        let scratch = try Scratch()
        let cache = try ArtifactCache(root: scratch.cacheRoot)
        let package = try ArtifactPackageFixture.makePackage()
        let bytes = try wire(package)
        let (connection, dialer, lane, session) = try await link(cache)
        defer { connection.close() }
        let stale = ProductSession(controller: session.controller, presentationID: UUID(), worker: session.worker)
        let other = ProductSession(controller: session.controller, presentationID: session.presentationID, worker: .init(installationID: UUID()))
        for invalid in [stale, other] {
            dialer.first().feed(try request(package, bytes, invalid))
            let frame = try await connection.receiveControl()
            #expect(throws: ProductTransferRejection.mismatch) { try lane.route(frame, capabilities: nil) }
        }
        let stranger = ControllerIdentity(machine: session.worker, instanceID: UUID(), epoch: 1)
        let wrong = ProductSession(controller: stranger, presentationID: session.presentationID, worker: session.worker)
        dialer.first().feed(try request(package, bytes, wrong))
        await #expect(throws: TrustRejection.controllerMismatch) { try await connection.receiveControl() }
        #expect(dialer.first().frames().isEmpty && empty(cache))
    }
}
