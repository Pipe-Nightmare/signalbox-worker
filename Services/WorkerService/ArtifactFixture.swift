import Foundation
import SignalboxCore

/// A labelled synthetic package in the producer's layout, pushed through the real receiver and cache
/// as local chunks. It is not a Studio build, carries no native signature evidence, contacts no
/// controller and proves no host, relocation or execution acceptance. App-only: not in the helper.
enum ArtifactPackageFixture {
    enum Invalid: Error { case name, scratch }
    static let names = ["admitted", "receiving", "corrupt", "escape", "toolchain"]
    static let environment = ArtifactEnvironment(sdk: "iphonesimulator", architecture: "arm64", xcodeVersion: "27.2", xcodeBuild: "18C99",
        runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifier: "iPhone-17", verifierVersion: "fixture-verifier")
    static let capabilities = WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101",
        xcodeVersion: "27.2", xcodeBuild: "18C99",
        simulators: [SimulatorCapability(runtimeIdentifier: "iOS-27-2", runtimeBuild: "24C101", modelIdentifiers: ["iPhone-17"])],
        verifierVersion: "fixture-verifier", protocolVersion: ProtocolVersion(major: 1, minor: 2), availableStorageBytes: 1_000_000_000,
        capacities: [ResourceCapacity(poolKind: "simulator", count: 1)], allowedWorkKinds: [.simulatorUnit])
    static let partition = ArtifactPartition(identifier: "unit-residual", kind: .simulatorUnit, bundlePaths: ["Fixture.app"],
                                             testIdentifiers: [], excludedTestIdentifiers: [], isResidual: true)

    struct File: Equatable, Sendable {
        var path: String
        var data: Data
        var mode: UInt16
    }

    /// Everything a sender would hold: the declared manifest, the seal, the regular files and the
    /// header it would announce, plus the offer a trusted controller would have made for it.
    struct Package: Sendable {
        var manifest: ArtifactManifest
        var manifestBytes: Data
        var sealBytes: Data
        var files: [File]
        var offer: ArtifactOffer
        var header: ArtifactHeader
        func bytes(_ member: String) -> Data? {
            switch member {
            case "manifest.json": manifestBytes
            case "seal.json": sealBytes
            default: files.first { "payload/" + $0.path == member }?.data
            }
        }
    }

    static let baseFiles = [
        File(path: "Fixture.xctestrun", data: Data("synthetic xctestrun\n".utf8), mode: 0o444),
        File(path: "Fixture.app/Fixture", data: Data("synthetic executable\n".utf8), mode: 0o555),
        File(path: "Fixture.app/Info.plist", data: Data("synthetic plist\n".utf8), mode: 0o444),
        File(path: "Fixture.app/_CodeSignature/CodeResources", data: Data("synthetic signature resource\n".utf8), mode: 0o444),
        File(path: "Dep.framework/Dep", data: Data("synthetic dependency\n".utf8), mode: 0o555),
    ]

    /// One app, one dependency, an internal link, executables and a declared signature. `mutate` lets a
    /// caller make the manifest lie; `seal` lets it change what the seal declares.
    static func makePackage(candidate: String = "fixture-tree-0001", files: [File] = baseFiles, requiredPaths: [String] = ["Fixture.app", "Dep.framework"],
                        partition: ArtifactPartition = ArtifactPackageFixture.partition, relocationVerified: Bool = true, seal: (inout [String: Any]) -> Void = { _ in },
                        mutate: (inout [ArtifactEntry]) -> Void = { _ in }) throws -> Package {
        var entries: [ArtifactEntry] = []
        var directories: Set<String> = []
        for file in files {
            var parent = file.path.split(separator: "/").dropLast().map(String.init)
            while !parent.isEmpty {
                let directory = parent.joined(separator: "/")
                if directories.insert(directory).inserted { entries.append(ArtifactEntry(path: directory, kind: .directory, mode: 0o555)) }
                parent.removeLast()
            }
            entries.append(ArtifactEntry(path: file.path, kind: .file, digest: ArtifactDigest(content: file.data), mode: file.mode))
        }
        entries.append(ArtifactEntry(path: "Fixture.app/DepLink", kind: .symbolicLink, mode: 0o755, linkTarget: "../Dep.framework"))
        mutate(&entries)
        entries.sort { $0.path < $1.path }
        let manifest = ArtifactManifest(candidateTree: candidate, plan: "Unit", configuration: "Debug", environment: environment,
                                        xctestrunPath: "Fixture.xctestrun", requiredPaths: requiredPaths, entries: entries, partition: partition)
        let digest = try manifest.digest()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let manifestBytes = try encoder.encode(manifest)
        // The producer encodes the digest as Core's `ArtifactDigest` object, not a bare string.
        var sealObject: [String: Any] = ["manifestDigest": ["sha256": digest.sha256], "registration": "synthetic-fixture",
                                         "candidateCommit": "synthetic", "verifierSHA256": "synthetic", "coreRevision": "synthetic",
                                         "signatures": ["Fixture.app": "synthetic signature declaration, not native evidence"]]
        seal(&sealObject)
        let sealBytes = try JSONSerialization.data(withJSONObject: sealObject, options: [.sortedKeys, .withoutEscapingSlashes])
        let provenance = ArtifactDigest(content: sealBytes)
        let offer = ArtifactOffer(manifestDigest: digest, provenanceDigest: provenance, candidateTree: candidate, plan: "Unit", configuration: "Debug",
                                  partition: partition, environment: environment,
                                  remoteEvidence: relocationVerified ? ArtifactRemoteEvidence(manifestDigest: digest, relocationVerified: true,
                                                                                              simulatorUIVerified: partition.kind == .simulatorUI) : nil)
        var package = Package(manifest: manifest, manifestBytes: manifestBytes, sealBytes: sealBytes, files: files, offer: offer,
                              header: ArtifactHeader(manifestDigest: digest, provenanceDigest: provenance, members: [], totalBytes: 0))
        package.header = header(for: package)
        return package
    }

    /// The header a sender announces for the bytes it holds: metadata first, then files by path.
    static func header(for package: Package) -> ArtifactHeader {
        var members = [ArtifactMember(path: "manifest.json", size: package.manifestBytes.count, digest: ArtifactDigest(content: package.manifestBytes)),
                       ArtifactMember(path: "seal.json", size: package.sealBytes.count, digest: ArtifactDigest(content: package.sealBytes))]
        members += package.files.sorted { $0.path < $1.path }.map {
            ArtifactMember(path: "payload/" + $0.path, size: $0.data.count, digest: ArtifactDigest(content: $0.data))
        }
        return ArtifactHeader(manifestDigest: package.offer.manifestDigest, provenanceDigest: package.offer.provenanceDigest,
                              members: members, totalBytes: members.reduce(0) { $0 + $1.size })
    }

    /// Streams the package as a sender would. `transit` replaces the bytes that actually travel for a
    /// member; `stopAfter` leaves the transfer open after that many whole members and returns nil.
    @discardableResult
    static func send(_ package: Package, to receiver: ArtifactReceiver, chunk: Int = 16, transit: [String: Data] = [:],
                     stopAfter: Int? = nil) throws -> ArtifactAdmission? {
        if let admission = try receiver.begin(package.header, offer: package.offer) { return admission }
        for (index, member) in package.header.members.enumerated() {
            if let stopAfter, index >= stopAfter { return nil }
            let data = transit[member.path] ?? package.bytes(member.path) ?? Data()
            var offset = 0
            repeat {
                let end = min(data.count, offset + chunk)
                try receiver.chunk(member: member.path, offset: offset, bytes: data.subdata(in: offset..<end))
                offset = end
            } while offset < data.count
        }
        return stopAfter == nil ? try receiver.finish() : nil
    }

    struct Row: Codable, Equatable, Sendable {
        let path: String
        let size: Int
        let sha256: String
    }
    struct TreeRow: Codable, Equatable, Sendable {
        let path: String
        let kind: String
        let mode: String
        let linkTarget: String?
        let sha256: String?
    }
    struct Replay: Codable, Equatable, Sendable {
        let fixture: String
        var label = "synthetic package, not a Studio build"
        var executionEnabled = false
        var nativeSignatureChecked = false
        var relocationEvidence = "synthetic claim"
        let status: ArtifactTransferStatus
        /// What the sender announced.
        let members: [Row]
        let symbolicLinks: Int
        let executableFiles: Int
        let signedPaths: [String]
        /// The cache as the transfer left it, before the fixture removed its own scratch cache.
        let cache: ArtifactCacheSnapshot
        /// The admitted object as observed on disk, package-relative. Empty unless admitted.
        let objectTree: [TreeRow]
        /// Names left in the fixture's own scratch directory after it cleaned up. Always empty.
        let leftovers: [String]
    }

    /// Runs one named scenario in a new cache beneath the caller's existing scratch directory and
    /// removes that cache afterwards. The scratch path is resolved first because storage roots are links.
    static func run(_ name: String, scratch: URL) throws -> Replay {
        guard names.contains(name) else { throw Invalid.name }
        guard scratch.path.hasPrefix("/"), let resolved = ArtifactTree.canonical(scratch.path), ArtifactTree.isOwnedDirectory(resolved)
        else { throw Invalid.scratch }
        let root = resolved + "/artifact-fixture-" + UUID().uuidString
        guard mkdir(root, 0o700) == 0 else { throw Invalid.scratch }
        defer { ArtifactTree.remove(root) }
        let cache = try ArtifactCache(root: URL(fileURLWithPath: root + "/cache", isDirectory: true), now: { 0 })
        var package = try makePackage()
        var capabilities = Self.capabilities
        var transit: [String: Data] = [:]
        var stopAfter: Int?
        switch name {
        case "receiving": stopAfter = 4
        case "corrupt":
            // One byte changes in transit; the announced size and digest stay the sender's.
            transit["payload/Dep.framework/Dep"] = Data("synthetic dependencY\n".utf8)
        case "escape":
            package = try makePackage(mutate: { entries in
                entries.removeAll { $0.path == "Fixture.app/DepLink" }
                entries.append(ArtifactEntry(path: "Fixture.app/DepLink", kind: .symbolicLink, mode: 0o755, linkTarget: "../../../outside"))
            })
        case "toolchain":
            capabilities = WorkerCapabilities(architecture: "arm64", operatingSystemVersion: "27.2", operatingSystemBuild: "24C101",
                xcodeVersion: "27.2", xcodeBuild: "18C100", simulators: capabilities.simulators, verifierVersion: "fixture-verifier",
                protocolVersion: capabilities.protocolVersion, availableStorageBytes: capabilities.availableStorageBytes,
                capacities: capabilities.capacities, allowedWorkKinds: capabilities.allowedWorkKinds)
        default: break
        }
        let observed = capabilities
        let receiver = ArtifactReceiver(cache: cache, capabilities: { observed })
        _ = try? send(package, to: receiver, transit: transit, stopAfter: stopAfter)
        let status = receiver.status
        let snapshot = cache.snapshot()
        var tree: [TreeRow] = []
        if let object = cache.lookup(package.offer.manifestDigest) {
            tree = try ArtifactTree.inventory(object.package, limits: receiver.limits).entries.map {
                TreeRow(path: $0.path, kind: $0.kind.rawValue, mode: String($0.mode, radix: 8), linkTarget: $0.linkTarget, sha256: $0.digest?.sha256)
            }
        }
        receiver.abort()
        ArtifactTree.remove(root + "/cache")
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).sorted()
        var signed: [String] = []
        if let seal = try? JSONSerialization.jsonObject(with: package.sealBytes) as? [String: Any],
           let signatures = seal["signatures"] as? [String: Any] { signed = signatures.keys.sorted() }
        return Replay(fixture: name, status: status,
                      members: package.header.members.map { Row(path: $0.path, size: $0.size, sha256: $0.digest.sha256) },
                      symbolicLinks: package.manifest.entries.filter { $0.kind == .symbolicLink }.count,
                      executableFiles: package.manifest.entries.filter { $0.kind == .file && $0.mode & 0o111 != 0 }.count,
                      signedPaths: signed, cache: snapshot, objectTree: tree, leftovers: leftovers)
    }
}
