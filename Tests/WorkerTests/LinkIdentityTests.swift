import AppKit
import CryptoKit
import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxWorker

/// A keychain that misbehaves on request, around the ordinary one in memory.
private final class ScriptedKeychain: LinkIdentityKeychain, @unchecked Sendable {
    struct Broken: Error {}
    let inner = MemoryLinkIdentityKeychain()
    /// Signs with this key while presenting the real one's public half.
    var signer: P256.Signing.PrivateKey?
    /// What `stored` answers once a certificate has been added.
    var answer: StoredLinkIdentity?
    var breaks = false
    func stored(label: String) throws -> StoredLinkIdentity? {
        if breaks { throw Broken() }
        if let answer, inner.certificatesStored > 0 { return answer }
        return try inner.stored(label: label)
    }
    func key(label: String) throws -> LinkIdentityKey {
        let real = try inner.key(label: label)
        guard let signer else { return real }
        return LinkIdentityKey(publicKey: real.publicKey) { try signer.signature(for: $0).derRepresentation }
    }
    func add(certificate: Data, label: String) throws { try inner.add(certificate: certificate, label: label) }
}

/// S-14: this Mac makes its own link identity. No test here touches the login Keychain: the
/// service's Keychain is replaced by one in memory, and the real Keychain calls run only against a
/// keychain file made and deleted inside one test.
struct LinkIdentityTests {
    private func snapshot(_ bytes: Data) throws -> PairingSnapshot { try JSONDecoder().decode(PairingSnapshot.self, from: bytes) }
    @MainActor private func owner(_ keychain: any LinkIdentityKeychain) throws -> PairingService {
        PairingService(store: try PairingStore(persistence: MemoryPairingPersistence()), dialer: ControllerFixtureDialer(),
                       worker: PairingFixture.worker, identity: LinkIdentity(keychain: keychain))
    }
    private func trust(_ certificate: SecCertificate) throws -> SecTrust {
        var value: SecTrust?
        #expect(SecTrustCreateWithCertificates([certificate] as CFArray, SecPolicyCreateBasicX509(), &value) == errSecSuccess)
        return try #require(value)
    }
    private func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    @Test func theLabelIsTheOneTheDialerAsksFor() {
        #expect(LinkIdentity.label == NativeControllerDialer().identityLabel)
        #expect(LinkIdentity(keychain: MemoryLinkIdentityKeychain()).label == "com.signalbox.worker.tls.identity")
    }
    @Test func theCertificateParsesAnchorsItselfAndCarriesTheFingerprintTheDialerComputes() throws {
        let key = P256.Signing.PrivateKey()
        let keychain = MemoryLinkIdentityKeychain(makeKey: { key })
        let made = try LinkIdentity(keychain: keychain).create()
        let bytes = try #require(keychain.storedCertificate)
        let certificate = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
        #expect(SecCertificateCopySubjectSummary(certificate) as String? == LinkIdentity.label)
        // The fingerprint is the SHA-256 of the public key, exactly as the dialer derives a peer's.
        #expect(made.sha256 == hex(Data(SHA256.hash(data: key.publicKey.x963Representation))))
        #expect(LinkCertificate.fingerprint(publicKey: key.publicKey.x963Representation) == made)
        #expect(LinkCertificate.fingerprint(certificate: bytes) == made)
        #expect(NativeTLSStream.validate(try trust(certificate), pin: nil) == made)
        #expect(NativeTLSStream.validate(try trust(certificate), pin: made) == made)
        #expect(NativeTLSStream.validate(try trust(certificate), pin: PairingFixture.peer.fingerprint) == nil)
        // One fixed life, whatever this Mac's clock said when it was made.
        let dates = ISO8601DateFormatter()
        for (moment, valid) in [("2025-12-31T23:00:00Z", false), ("2026-01-01T00:00:01Z", true), ("2049-12-31T23:59:00Z", true), ("2050-01-01T00:00:01Z", false)] {
            let value = try trust(certificate)
            SecTrustSetVerifyDate(value, try #require(dates.date(from: moment)) as CFDate)
            #expect((NativeTLSStream.validate(value, pin: made) != nil) == valid, "\(moment)")
        }
        let serial = try #require(SecCertificateCopySerialNumberData(certificate, nil) as Data?)
        #expect(serial.count == 16 && serial[0] & 0x80 == 0 && serial[0] != 0)
        // Another Mac's identity shares neither key nor serial.
        let other = MemoryLinkIdentityKeychain()
        let second = try LinkIdentity(keychain: other).create()
        let otherBytes = try #require(other.storedCertificate)
        let otherCertificate = try #require(SecCertificateCreateWithData(nil, otherBytes as CFData))
        #expect(second != made && SecCertificateCopySerialNumberData(otherCertificate, nil) as Data? != serial)
        // The check the action runs before storing: this key, this signature, nothing else.
        #expect(LinkCertificate.accepted(bytes, as: made) && !LinkCertificate.accepted(bytes, as: second))
        var tampered = bytes; tampered[tampered.count - 1] ^= 1
        #expect(!LinkCertificate.accepted(tampered, as: made))
        // The signature is checked against the signed part itself: a trust evaluation that is
        // handed a certificate as its own anchor does not look at that certificate's signature.
        #expect(LinkCertificate.signed(bytes, by: key.publicKey.x963Representation) && !LinkCertificate.signed(tampered, by: key.publicKey.x963Representation))
        #expect(!LinkCertificate.signed(bytes, by: P256.Signing.PrivateKey().publicKey.x963Representation))
        #expect(!LinkCertificate.signed(bytes + Data([0]), by: key.publicKey.x963Representation) && !LinkCertificate.signed(Data(bytes.dropLast()), by: key.publicKey.x963Representation))
        #expect(!LinkCertificate.signed(Data([0x30]), by: key.publicKey.x963Representation) && !LinkCertificate.signed(Data([0x30, 0x83, 1, 1, 1]), by: key.publicKey.x963Representation))
        #expect(LinkCertificate.fingerprint(certificate: Data([1, 2, 3])) == nil && !LinkCertificate.accepted(Data([1, 2, 3]), as: made))
    }
    @Test func thePeerCheckRefusesACertificateWhoseOwnSignatureIsNotItsKeys() throws {
        // A trust evaluation handed a certificate as its own anchor does not check that
        // certificate's signature, so the peer check must (B-06).
        let key = P256.Signing.PrivateKey()
        let keychain = MemoryLinkIdentityKeychain(makeKey: { key })
        let made = try LinkIdentity(keychain: keychain).create()
        let bytes = try #require(keychain.storedCertificate)
        func check(_ data: Data, pin: PublicKeyFingerprint?) throws -> PublicKeyFingerprint? {
            NativeTLSStream.validate(try trust(try #require(SecCertificateCreateWithData(nil, data as CFData))), pin: pin)
        }
        #expect(try check(bytes, pin: nil) == made && check(bytes, pin: made) == made)
        // A corrupted signature: the certificate still parses and carries the same key.
        var corrupted = bytes; corrupted[corrupted.count - 1] ^= 1
        #expect(LinkCertificate.fingerprint(certificate: corrupted) == made)
        #expect(try check(corrupted, pin: nil) == nil && check(corrupted, pin: made) == nil)
        // A foreign signature: the same key and name, signed by another key.
        let other = P256.Signing.PrivateKey()
        let foreign = try LinkCertificate.selfSigned(name: LinkIdentity.label, key: .init(publicKey: key.publicKey.x963Representation) {
            try other.signature(for: $0).derRepresentation
        })
        #expect(LinkCertificate.fingerprint(certificate: foreign) == made)
        #expect(try check(foreign, pin: nil) == nil && check(foreign, pin: made) == nil)
    }
    @Test func theEncoderRefusesAKeyANameOrASignatureItCannotDescribe() throws {
        let key = P256.Signing.PrivateKey()
        let point = key.publicKey.x963Representation
        let sign: @Sendable (Data) throws -> Data = { try key.signature(for: $0).derRepresentation }
        #expect(try !LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: point, sign: sign)).isEmpty)
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: point.dropLast(), sign: sign)) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: Data(repeating: 2, count: 65), sign: sign)) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "", key: .init(publicKey: point, sign: sign)) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: String(repeating: "n", count: 65), key: .init(publicKey: point, sign: sign)) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: point) { _ in throw ScriptedKeychain.Broken() }) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: point) { _ in Data() }) }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkCertificate.selfSigned(name: "ok", key: .init(publicKey: point) { _ in Data(repeating: 1, count: 81) }) }
    }
    @Test @MainActor func theActionTurnsIdentityRequiredIntoAFingerprintAndASecondActionWritesNothing() async throws {
        let keychain = MemoryLinkIdentityKeychain()
        let service = try owner(keychain); defer { service.shutdown() }
        let before = try snapshot(await service.perform("snapshot", payload: Data()))
        #expect(before.status == "Worker identity required" && before.identityFingerprint == nil && before.workerName == PairingFixture.worker.name)
        #expect(keychain.keysMade == 0 && keychain.certificatesStored == 0)
        // The action carries nothing; a payload is not a way to choose a key or a label.
        let stuffed = try snapshot(await service.perform("createIdentity", payload: Data([1])))
        #expect(stuffed.status == "Pairing failed" && stuffed.identityFingerprint == nil && keychain.keysMade == 0)
        let after = try snapshot(await service.perform("createIdentity", payload: Data()))
        let fingerprint = try #require(after.identityFingerprint)
        #expect(after.status == "Unpaired" && fingerprint.count == 64)
        #expect(fingerprint == LinkCertificate.fingerprint(certificate: try #require(keychain.storedCertificate))?.sha256)
        #expect(keychain.keysMade == 1 && keychain.certificatesStored == 1)
        let stored = keychain.storedCertificate
        let again = try snapshot(await service.perform("createIdentity", payload: Data()))
        #expect(again.identityFingerprint == fingerprint && again.status == "Unpaired")
        #expect(keychain.keysMade == 1 && keychain.certificatesStored == 1 && keychain.storedCertificate == stored)
        // The fingerprint stays through pairing, and a restarted service reads it without an action.
        let pending = try snapshot(await service.perform("begin", payload: JSONEncoder().encode(ControllerAddress(host: "fixture.invalid", port: 4433))))
        #expect(pending.status == "Compare both Macs" && pending.identityFingerprint == fingerprint)
        let restarted = try owner(keychain); defer { restarted.shutdown() }
        let read = try snapshot(await restarted.perform("snapshot", payload: Data()))
        #expect(read.identityFingerprint == fingerprint && read.status == "Unpaired" && keychain.keysMade == 1)
    }
    @Test @MainActor func aLockedOrFailingKeychainReportsAConcreteErrorAndNeverAnotherCredential() async throws {
        let keychain = MemoryLinkIdentityKeychain()
        let service = try owner(keychain); defer { service.shutdown() }
        keychain.refuse(key: .locked)
        let locked = try snapshot(await service.perform("createIdentity", payload: Data()))
        #expect(locked.status == "Keychain is locked" && locked.identityFingerprint == nil && keychain.keysMade == 0 && keychain.certificatesStored == 0)
        // The key is made but its certificate cannot be stored: still no identity, and no second key later.
        keychain.refuse(certificate: .unavailable)
        let failed = try snapshot(await service.perform("createIdentity", payload: Data()))
        #expect(failed.status == "Worker identity could not be created" && failed.identityFingerprint == nil)
        #expect(keychain.keysMade == 1 && keychain.certificatesStored == 0)
        #expect(try snapshot(await service.perform("snapshot", payload: Data())).identityFingerprint == nil)
        keychain.refuse()
        let made = try snapshot(await service.perform("createIdentity", payload: Data()))
        #expect(made.status == "Unpaired" && made.identityFingerprint != nil && keychain.keysMade == 1 && keychain.certificatesStored == 1)
        // A certificate whose key is gone is reported. Nothing is made beside it or instead of it.
        keychain.loseKey()
        let orphaned = try owner(keychain); defer { orphaned.shutdown() }
        let incomplete = try snapshot(await orphaned.perform("snapshot", payload: Data()))
        #expect(incomplete.status == "Worker identity is incomplete" && incomplete.identityFingerprint == nil)
        let refused = try snapshot(await orphaned.perform("createIdentity", payload: Data()))
        #expect(refused.status == "Worker identity is incomplete" && refused.identityFingerprint == nil)
        #expect(keychain.keysMade == 1 && keychain.certificatesStored == 1)
        #expect(throws: LinkIdentityFailure.incomplete) { try LinkIdentity(keychain: keychain).create() }
        #expect(throws: LinkIdentityFailure.incomplete) { try keychain.add(certificate: Data([1]), label: LinkIdentity.label) }
    }
    @Test func theActionRefusesWhatItsOwnChecksDoNotAccept() throws {
        // A key that signs wrongly: refused before anything is stored.
        let wrong = ScriptedKeychain(); wrong.signer = P256.Signing.PrivateKey()
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkIdentity(keychain: wrong).create() }
        #expect(wrong.inner.certificatesStored == 0)
        // A keychain that then answers with some other certificate: not this Mac's identity.
        let foreign = MemoryLinkIdentityKeychain(); _ = try LinkIdentity(keychain: foreign).create()
        let swapped = ScriptedKeychain(); swapped.answer = .init(certificate: try #require(foreign.storedCertificate), usable: true)
        #expect(throws: LinkIdentityFailure.incomplete) { try LinkIdentity(keychain: swapped).create() }
        // Bytes that are no certificate, and an error that is not one of ours.
        let garbage = ScriptedKeychain(); _ = try LinkIdentity(keychain: garbage).create()
        garbage.answer = .init(certificate: Data([0x30, 0x00]), usable: true)
        #expect(throws: LinkIdentityFailure.incomplete) { try LinkIdentity(keychain: garbage).fingerprint() }
        let broken = ScriptedKeychain(); broken.breaks = true
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkIdentity(keychain: broken).fingerprint() }
        #expect(throws: LinkIdentityFailure.unavailable) { try LinkIdentity(keychain: broken).create() }
    }
    @Test @MainActor func noPrivateKeyBytesReachAReplyAnExportOrAnError() async throws {
        let key = P256.Signing.PrivateKey()
        let keychain = MemoryLinkIdentityKeychain(makeKey: { key })
        let service = try owner(keychain); defer { service.shutdown() }
        let reply = await service.perform("createIdentity", payload: Data())
        let fields = try #require(JSONSerialization.jsonObject(with: reply) as? [String: Any])
        #expect(Set(fields.keys) == ["status", "workerName", "identityFingerprint"])
        let record = try PairingFixture.record(mode: "identity", keychain: MemoryLinkIdentityKeychain(makeKey: { key }))
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let exported = try encoder.encode(record)
        let exportedIdentity = try #require((JSONSerialization.jsonObject(with: exported) as? [String: Any])?["identity"] as? [String: Any])
        #expect(Set(exportedIdentity.keys) == ["label", "before", "after", "fingerprint", "repeated", "keysMade", "certificatesStored", "certificate"])
        let certificate = try #require(record.identity?.certificate)
        #expect(LinkCertificate.fingerprint(certificate: certificate)?.sha256 == fields["identityFingerprint"] as? String)
        // Every form the private number could take: raw, hex, base64 as JSON writes it, DER and PEM.
        let secrets = [key.rawRepresentation, key.derRepresentation, Data(key.pemRepresentation.utf8)]
        for secret in secrets {
            let base64 = secret.base64EncodedString()
            let forms = [secret, Data(hex(secret).utf8), Data(hex(secret).uppercased().utf8), Data(base64.utf8), Data(base64.replacingOccurrences(of: "/", with: "\\/").utf8)]
            for output in [reply, exported, certificate, try #require(keychain.storedCertificate)] {
                for form in forms { #expect(output.range(of: form) == nil) }
            }
        }
        #expect(!String(decoding: exported, as: UTF8.self).contains("PRIVATE KEY"))
        // A failure says one fixed word and the key's wrapper shows only its public half.
        for failure in [LinkIdentityFailure.locked, .unavailable, .incomplete] {
            #expect("\(failure)" == failure.rawValue && String(reflecting: failure).hasSuffix(failure.rawValue) && !failure.status.isEmpty)
        }
        let wrapper = try keychain.key(label: LinkIdentity.label)
        #expect(wrapper.publicKey == key.publicKey.x963Representation)
        #expect(!String(reflecting: wrapper).contains(hex(key.rawRepresentation)) && !String(reflecting: wrapper).contains(key.rawRepresentation.base64EncodedString()))
    }
    /// The service replies after a main-actor hop and the client allows two seconds, so this holds
    /// the main-thread turn like the other timed XPC check.
    @Test(.mainThreadTurn) @MainActor func theActionCrossesTheSignedXPCRouteAndIsRefusedFromAnyOtherClient() async throws {
        let keychain = MemoryLinkIdentityKeychain()
        let service = try owner(keychain); defer { service.shutdown() }
        let supervisor = ServiceSupervisor(pairingAction: { action, payload in await service.perform(action, payload: payload) }) {}
        let delegate = WorkerServiceListener(supervisor: supervisor, clientRequirement: RoutePeer.requirement(WorkerServiceIdentity.client))
        // This listener admits only the helper's signature, which this process does not have.
        let closed = NSXPCListener.anonymous()
        closed.setConnectionCodeSigningRequirement(RoutePeer.requirement(WorkerServiceIdentity.helper))
        closed.delegate = delegate; closed.resume()
        let stranger = XPCServiceTransport(serverRequirement: RoutePeer.requirement(WorkerServiceIdentity.client), timeout: 2) { NSXPCConnection(listenerEndpoint: closed.endpoint) }
        do { _ = try await stranger.pairing(action: "createIdentity", payload: Data()); Issue.record("An unidentified client created an identity") } catch { }
        stranger.close(); closed.invalidate()
        #expect(keychain.keysMade == 0 && keychain.certificatesStored == 0)
        let listener = NSXPCListener.anonymous()
        listener.setConnectionCodeSigningRequirement(RoutePeer.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate; listener.resume(); defer { listener.invalidate() }
        let client = XPCServiceTransport(serverRequirement: RoutePeer.requirement(WorkerServiceIdentity.client), timeout: RoutePeer.timeout) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        defer { client.close() }
        let before = try await client.pairing(action: "snapshot", payload: Data())
        #expect(before.status == "Worker identity required" && before.identityFingerprint == nil)
        let after = try await client.pairing(action: "createIdentity", payload: Data())
        #expect(after.status == "Unpaired" && after.identityFingerprint?.count == 64 && keychain.keysMade == 1 && keychain.certificatesStored == 1)
        withExtendedLifetime(delegate) {}
    }
    @Test(.mainThreadTurn) @MainActor func theActionFingerprintAndErrorLabelsAreInEveryLanguageAndTheMenuDrawsThem() throws {
        let fingerprint = String(repeating: "ab", count: 32)
        let required = PairingSnapshot(status: "Worker identity required")
        var ready = PairingSnapshot(status: "Unpaired"); ready.identityFingerprint = fingerprint
        let store = try PairingStore(persistence: MemoryPairingPersistence(), now: { 100 })
        _ = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 7, count: 64))
        let pending = store.snapshot()
        var pendingWithIdentity = pending; pendingWithIdentity.identityFingerprint = fingerprint
        var paired = try PairingFixture.run().snapshot; paired.identityFingerprint = nil
        // The action is offered only when there is no identity and nothing else is under way.
        #expect(PairingView.offersIdentityAction(required) && !PairingView.offersIdentityAction(ready))
        #expect(!PairingView.offersIdentityAction(pending) && !PairingView.offersIdentityAction(paired))
        let keys = ["Create this Mac's identity", "This Mac's key fingerprint", "A local TLS identity is required before pairing", "Worker identity required"]
            + [LinkIdentityFailure.locked, .unavailable, .incomplete].map(\.status)
        for language in WorkerStrings.languages {
            for key in keys {
                #expect(!WorkerStrings.text(key, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(key, language) != key, "\(key) in \(language)") }
            }
            let lines = try #require(PairingView.fingerprintLines(ready, language: language))
            #expect(lines.label == WorkerStrings.text("This Mac's key fingerprint", language) && lines.value == fingerprint)
            #expect(PairingView.fingerprintLines(required, language: language) == nil)
            // The fingerprint is really drawn: the same pending menu is taller with it than without.
            let with = try #require(NSBitmapImageRep(data: NativePairingCapture.png(snapshot: pendingWithIdentity, language: language, dark: language == "ja")))
            let without = try #require(NSBitmapImageRep(data: NativePairingCapture.png(snapshot: pending, language: language, dark: language == "ja")))
            #expect(with.pixelsHigh > without.pixelsHigh && with.pixelsWide == 880)
            // Before and after the action are different menus, and each failure draws.
            let before = try NativePairingCapture.png(snapshot: required, language: language, dark: false)
            let after = try NativePairingCapture.png(snapshot: ready, language: language, dark: false)
            #expect(before != after && NSBitmapImageRep(data: before)?.pixelsWide == 880 && NSBitmapImageRep(data: after)?.pixelsWide == 880)
            for failure in [LinkIdentityFailure.locked, .unavailable, .incomplete] {
                #expect(NSBitmapImageRep(data: try NativePairingCapture.png(snapshot: .init(status: failure.status), language: language, dark: true)) != nil)
            }
        }
        // A service from before this slice sends no fingerprint; the menu still reads its reply.
        #expect(try JSONDecoder().decode(PairingSnapshot.self, from: Data(#"{"status":"Unpaired"}"#.utf8)).identityFingerprint == nil)
        // Only an unpaired Mac with nothing pending is relabelled; a failure's words win over the default.
        var described = pending; described.describe(identity: nil, failure: nil)
        #expect(described.status == "Compare both Macs" && described.identityFingerprint == nil)
        described = PairingSnapshot(status: "Unpaired"); described.describe(identity: nil, failure: .locked)
        #expect(described.status == "Keychain is locked")
        described.describe(identity: try PublicKeyFingerprint(sha256: fingerprint), failure: nil)
        #expect(described.identityFingerprint == fingerprint)
    }
    @Test(.mainThreadTurn) @MainActor func thePairingFixtureExportsTheMenuBeforeAndAfterTheAction() throws {
        let before = try PairingFixture.record(mode: "error")
        #expect(before.snapshot.status == "Worker identity required" && before.snapshot.identityFingerprint == nil && before.identity == nil)
        let after = try PairingFixture.record(mode: "identity")
        let identity = try #require(after.identity)
        #expect(identity.before == "Worker identity required" && identity.after == "Unpaired" && after.snapshot.status == "Unpaired")
        #expect(identity.fingerprint == after.snapshot.identityFingerprint && identity.repeated == identity.fingerprint)
        #expect(identity.keysMade == 1 && identity.certificatesStored == 1 && identity.label == LinkIdentity.label)
        let fingerprint = try PublicKeyFingerprint(sha256: identity.fingerprint)
        #expect(LinkCertificate.accepted(identity.certificate, as: fingerprint))
        // Every other state is a Mac that already has its identity, and none of them ships a fixed key.
        for mode in ["approved", "pending", "unpaired"] {
            let record = try PairingFixture.record(mode: mode)
            #expect(record.snapshot.identityFingerprint?.count == 64 && record.identity == nil)
            #expect(record.snapshot.identityFingerprint != identity.fingerprint)
        }
        // The files a person inspects.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-worker-identity-export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        for mode in ["error", "identity"] {
            let state = folder.appendingPathComponent("\(mode).json"), image = folder.appendingPathComponent("\(mode).png")
            try WorkerOptions.parse(["--pairing-fixture", mode, "--capture", image.path, "--state", state.path]).export()
            let record = try JSONDecoder().decode(PairingFixtureRecord.self, from: Data(contentsOf: state))
            #expect((record.identity != nil) == (mode == "identity") && (record.snapshot.identityFingerprint != nil) == (mode == "identity"))
            #expect(try #require(NSBitmapImageRep(data: Data(contentsOf: image))).pixelsWide == 880)
        }
    }
    /// The real Keychain calls, in a keychain file made here and deleted here. It is never added to
    /// the user's keychain list, it uses a label no product reads, and nothing here can prompt.
    @Test func inAThrowawayKeychainFileTheRealCallsMakeAnIdentityTheDialerResolvesAndTLSAccepts() async throws {
        var interaction: DarwinBoolean = true
        SecKeychainGetUserInteractionAllowed(&interaction)
        SecKeychainSetUserInteractionAllowed(false)
        defer { SecKeychainSetUserInteractionAllowed(interaction.boolValue) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-worker-identity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let password = UUID().uuidString
        var file: SecKeychain?
        #expect(SecKeychainCreate(folder.appendingPathComponent("throwaway.keychain-db").path, UInt32(password.utf8.count), password, false, nil, &file) == errSecSuccess)
        let keychain = try #require(file)
        defer { #expect(SecKeychainDelete(keychain) == errSecSuccess) }
        func count(_ kind: CFString, _ label: String) -> Int {
            var query: [String: Any] = [kSecClass as String: kind, kSecAttrLabel as String: label, kSecReturnAttributes as String: true,
                                        kSecMatchLimit as String: kSecMatchLimitAll, kSecMatchSearchList as String: [keychain]]
            if kind == kSecClassKey { query[kSecAttrKeyClass as String] = kSecAttrKeyClassPrivate }
            var found: CFTypeRef?
            return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess ? (found as? [[String: Any]])?.count ?? -1 : 0
        }
        let label = "sb.test.identity.\(UUID().uuidString)"
        let store = SystemLinkIdentityKeychain(keychain: keychain)
        let identity = LinkIdentity(keychain: store, label: label)
        #expect(try identity.fingerprint() == nil)
        #expect(throws: PairingFailure.setupRequired) { try NativeControllerDialer.identity(label: label, in: keychain) }
        let made = try identity.create()
        // The dialer's own lookup resolves what the action made, key and certificate together.
        let resolved = try NativeControllerDialer.identity(label: label, in: keychain)
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(resolved, &certificate) == errSecSuccess)
        #expect(LinkCertificate.fingerprint(certificate: SecCertificateCopyData(try #require(certificate)) as Data) == made)
        #expect(NativeTLSStream.validate(try trust(try #require(certificate)), pin: made) == made)
        // The private key stays in the keychain: it reports itself not exportable and refuses to be copied out.
        var privateKey: SecKey?
        #expect(SecIdentityCopyPrivateKey(resolved, &privateKey) == errSecSuccess)
        let held = try #require(privateKey)
        #expect((SecKeyCopyAttributes(held) as? [String: Any])?[kSecAttrIsExtractable as String] as? Bool == false)
        #expect(SecKeyCopyExternalRepresentation(held, nil) == nil)
        // A second action returns the same identity and writes nothing.
        #expect(try identity.create() == made && count(kSecClassCertificate, label) == 1 && count(kSecClassKey, label) == 1)
        // Nothing reached the user's own keychains.
        #expect(throws: PairingFailure.setupRequired) { try NativeControllerDialer.identity(label: label) }
        // A key left behind without its certificate is used again, not doubled.
        let leftover = "sb.test.leftover.\(UUID().uuidString)"
        let first = try store.key(label: leftover)
        #expect(try store.key(label: leftover).publicKey == first.publicKey && count(kSecClassKey, leftover) == 1 && count(kSecClassCertificate, leftover) == 0)
        #expect(try LinkIdentity(keychain: store, label: leftover).create() == LinkCertificate.fingerprint(publicKey: first.publicKey))
        #expect(count(kSecClassKey, leftover) == 1 && count(kSecClassCertificate, leftover) == 1)
        // A certificate that is not one is refused by the store itself.
        #expect(throws: LinkIdentityFailure.unavailable) { try store.add(certificate: Data([1, 2, 3]), label: leftover) }
        // Real mutual TLS 1.3 on loopback, both ends presenting this identity and pinning its key.
        let fixture = try LoopbackTLSFixture(identity: resolved, expectedClient: made)
        defer { fixture.close() }
        let address = try await fixture.start()
        let connection = try await NativeTLSStream.connect(address: address, identity: resolved, pin: made)
        defer { connection.close() }
        #expect(try connection.fingerprint == made)
        try await connection.write(Data([1, 4, 1, 4]))
        #expect(try await connection.read(4) == Data([1, 4, 1, 4]))
        await #expect(throws: PairingFailure.unavailable) {
            _ = try await NativeTLSStream.connect(address: address, identity: resolved, pin: PairingFixture.peer.fingerprint)
        }
        // A locked keychain is reported, not prompted for; what is already there still reads.
        #expect(SecKeychainLock(keychain) == errSecSuccess)
        #expect(throws: LinkIdentityFailure.locked) { try LinkIdentity(keychain: store, label: "sb.test.locked.\(UUID().uuidString)").create() }
        #expect(throws: LinkIdentityFailure.locked) { try store.add(certificate: Data([1, 2, 3]), label: leftover) }
        #expect(try identity.fingerprint() == made)
    }
}
