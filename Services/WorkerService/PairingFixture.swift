import Foundation
import CryptoKit
import SignalboxCore

final class MemoryPairingPersistence: PairingPersistence, @unchecked Sendable {
    private let lock = NSLock()
    private var approval: ControllerApproval = .unpaired
    var failWrites = false
    func load() throws -> ControllerApproval { lock.lock(); defer { lock.unlock() }; return approval }
    func save(_ value: ControllerApproval) throws {
        lock.lock(); defer { lock.unlock() }
        guard !failWrites else { throw PairingFailure.storage }; approval = value
    }
}
/// Preferences held in memory for tests and fixtures. It counts writes, so a test can see that an
/// identity already stored is never written again.
final class MemoryIdentityDefaults: IdentityDefaults, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]
    private var count = 0
    init(_ values: [String: String] = [:]) { self.values = values }
    var writes: Int { lock.lock(); defer { lock.unlock() }; return count }
    func string(forKey defaultName: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[defaultName] }
    func set(_ value: Any?, forKey defaultName: String) {
        lock.lock(); defer { lock.unlock() }
        count += 1; values[defaultName] = value as? String
    }
}
/// A keychain held in process memory, for tests and the fixture export. Its key is made here and
/// is gone when this object is; it counts what it was asked to write.
final class MemoryLinkIdentityKeychain: LinkIdentityKeychain, @unchecked Sendable {
    private let lock = NSLock()
    private let makeKey: @Sendable () -> P256.Signing.PrivateKey
    private var key: P256.Signing.PrivateKey?
    private var certificate: Data?
    private var made = 0
    private var added = 0
    private var refusal: (key: LinkIdentityFailure?, certificate: LinkIdentityFailure?) = (nil, nil)
    private var lost = false
    init(makeKey: @escaping @Sendable () -> P256.Signing.PrivateKey = { P256.Signing.PrivateKey() }) { self.makeKey = makeKey }
    var keysMade: Int { lock.lock(); defer { lock.unlock() }; return made }
    var certificatesStored: Int { lock.lock(); defer { lock.unlock() }; return added }
    var storedCertificate: Data? { lock.lock(); defer { lock.unlock() }; return certificate }
    /// Refuse to make or return a key, to store a certificate, or both.
    func refuse(key: LinkIdentityFailure? = nil, certificate: LinkIdentityFailure? = nil) { lock.lock(); refusal = (key, certificate); lock.unlock() }
    /// Leaves the certificate in place with no key behind it.
    func loseKey() { lock.lock(); lost = true; lock.unlock() }
    func stored(label: String) throws -> StoredLinkIdentity? {
        lock.lock(); defer { lock.unlock() }
        return certificate.map { .init(certificate: $0, usable: key != nil && !lost) }
    }
    func key(label: String) throws -> LinkIdentityKey {
        lock.lock(); defer { lock.unlock() }
        if let failure = refusal.key { throw failure }
        let value: P256.Signing.PrivateKey
        if let key { value = key } else { value = makeKey(); key = value; made += 1 }
        return LinkIdentityKey(publicKey: value.publicKey.x963Representation) { try value.signature(for: $0).derRepresentation }
    }
    func add(certificate value: Data, label: String) throws {
        lock.lock(); defer { lock.unlock() }
        if let failure = refusal.certificate { throw failure }
        guard certificate == nil else { throw LinkIdentityFailure.incomplete }
        certificate = value; added += 1
    }
}
/// One introduction as this Mac would send it, without its 4-byte count.
struct PairingFixtureHello: Codable, Equatable {
    let lane: String
    let bytes: Int
    let payload: String
}
struct PairingFixtureRecord: Codable {
    let mode: String = "pairing-fixture"
    let executionEnabled: Bool = false
    let outcomes: [String: String]
    let snapshot: PairingSnapshot
    /// Who the fixture's introductions name, the introductions themselves, and the source its
    /// readiness reports would carry. All three come from one stored identity.
    let worker: WorkerIdentity
    let hello: [PairingFixtureHello]
    let readinessSource: SourceIdentity
    /// What the create action did, in the mode that runs it. Public material only.
    var identity: PairingFixtureIdentity?
}
/// The create action run once against a keychain in memory: the menu's status before and after,
/// the fingerprint it made, what a second action returned and how much was written.
struct PairingFixtureIdentity: Codable, Equatable {
    let label: String
    let before: String
    let after: String
    let fingerprint: String
    let repeated: String
    let keysMade: Int
    let certificatesStored: Int
    let certificate: Data
}
/// Fixture approval writes memory only and can never enroll a real peer.
enum PairingFixture {
    static let peer = PresentedController(identity: ControllerIdentity(
        machine: MachineIdentity(installationID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!),
        instanceID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, epoch: 1),
        fingerprint: try! PublicKeyFingerprint(sha256: String(repeating: "a", count: 64)))
    static let lanes = ["enrollment", "control", "bulk"]
    static let modes = ["approved", "pending", "unpaired", "error", "identity"]
    /// A link identity already made, in memory, for an owner whose test is about something else.
    static func identity() -> LinkIdentity {
        let value = LinkIdentity(keychain: MemoryLinkIdentityKeychain()); _ = try? value.create(); return value
    }
    /// A fixed identity in memory, read through the same functions the service uses on a real Mac.
    static func defaults() -> MemoryIdentityDefaults {
        .init([IdentityKey.installation: "15C0FFEE-1515-4515-8515-151515151515", IdentityKey.instance: "51515151-5151-4151-8151-515151515151"])
    }
    static var worker: WorkerIdentity { ReadinessService.workerIdentity(defaults: defaults()) }
    /// The fixture's approved record, or the same record with the menu in another state.
    static func record(mode: String, keychain: MemoryLinkIdentityKeychain = .init()) throws -> PairingFixtureRecord {
        guard modes.contains(mode) else { throw PairingFailure.wrongOperation }
        let stored = defaults()
        let worker = ReadinessService.workerIdentity(defaults: stored)
        let hello = try lanes.map { lane in
            // Enrollment sends a commitment to its nonce in place of the nonce (B-05).
            let nonce = Data(repeating: 7, count: PairingCode.nonceBytes)
            let hello = lane == "enrollment" ? WorkerHello(enrollment: PairingCode.commitment(nonce), worker: worker) : WorkerHello(lane: lane, nonce: nonce, worker: worker)
            let frame = try hello.frame()
            return PairingFixtureHello(lane: lane, bytes: frame.count - 4, payload: String(decoding: frame.dropFirst(4), as: UTF8.self))
        }
        let (outcomes, paired) = try checkedOutcomes(); var snapshot = paired
        if mode == "pending" {
            let store = try PairingStore(persistence: MemoryPairingPersistence(), now: { 100 })
            _ = try store.propose(peer: peer, binding: Data(repeating: 7, count: 64)); snapshot = store.snapshot()
        } else if mode == "unpaired" { snapshot = .init(status: "Unpaired") }
        else if mode == "error" || mode == "identity" { snapshot = .init(status: "Unpaired") }
        snapshot.workerName = worker.name
        // "error" is a Mac before the create action; every other mode is a Mac after it.
        let link = LinkIdentity(keychain: keychain)
        var before = snapshot; before.describe(identity: try link.fingerprint(), failure: nil)
        var identity: PairingFixtureIdentity?
        if mode == "error" { snapshot = before } else {
            let made = try link.create(); snapshot.describe(identity: made, failure: nil)
            if mode == "identity" {
                identity = .init(label: link.label, before: before.status, after: snapshot.status, fingerprint: made.sha256, repeated: try link.create().sha256,
                                 keysMade: keychain.keysMade, certificatesStored: keychain.certificatesStored, certificate: keychain.storedCertificate ?? Data())
            }
        }
        return .init(outcomes: outcomes, snapshot: snapshot, worker: worker, hello: hello,
                     readinessSource: ReadinessService.installationSource(defaults: stored), identity: identity)
    }
    static func run() throws -> PairingFixtureRecord { try record(mode: "approved") }
    private static func checkedOutcomes() throws -> ([String: String], PairingSnapshot) {
        let storage = MemoryPairingPersistence()
        let store = try PairingStore(persistence: storage, now: { 100 })
        var results: [String: String] = [:]
        let frame = try ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 1)))
        func check(_ label: String, _ action: () throws -> Void) {
            do { try action(); results[label] = "accepted" }
            catch let error as TrustRejection { results[label] = error.rawValue }
            catch let error as FrameRejection { results[label] = error.rawValue }
            catch let error as PairingFailure { results[label] = error.rawValue }
            catch { results[label] = "refused" }
        }
        check("unpaired") { _ = try store.frame(frame, peer: peer) }
        let candidate = try store.propose(peer: peer, binding: Data(repeating: 7, count: 64))
        check("pending approval") { _ = try store.frame(frame, peer: peer) }
        try store.approve(token: candidate.token)
        check("explicit fixture approval") { _ = try store.frame(frame, peer: peer) }
        let restored = try PairingStore(persistence: storage)
        check("reconnect pin") { try restored.authorize(peer) }
        let changed = PresentedController(identity: peer.identity, fingerprint: try PublicKeyFingerprint(sha256: String(repeating: "b", count: 64)))
        check("changed pin") { try restored.authorize(changed) }
        check("malformed") { _ = try store.frame(Data([0, 0, 0, 1, 123]), peer: peer) }
        check("oversized") { _ = try store.frame(withUnsafeBytes(of: UInt32(ControlFrameCodec.maximumPayloadBytes + 1).bigEndian) { Data($0) }, peer: peer) }
        let wrong = try ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .pause))
        check("wrong operation") { _ = try store.frame(wrong, peer: peer) }
        var payload = try JSONSerialization.jsonObject(with: Data(frame.dropFirst(4))) as! [String: Any]
        payload["version"] = ["major": 2, "minor": 0]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let size = UInt32(data.count)
        let header = Data([UInt8(size >> 24), UInt8((size >> 16) & 255), UInt8((size >> 8) & 255), UInt8(size & 255)])
        check("unsupported major") { _ = try store.frame(header + data, peer: peer) }
        let paired = store.snapshot()
        try store.revoke()
        check("revoked") { _ = try store.frame(frame, peer: peer) }
        return (results, paired)
    }
}
