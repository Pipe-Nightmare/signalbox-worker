import Foundation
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
struct PairingFixtureRecord: Codable {
    let mode: String = "pairing-fixture"
    let executionEnabled: Bool = false
    let outcomes: [String: String]
    let snapshot: PairingSnapshot
}
/// Fixture approval writes memory only and can never enroll a real peer.
enum PairingFixture {
    static let peer = PresentedController(identity: ControllerIdentity(
        machine: MachineIdentity(installationID: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!),
        instanceID: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!, epoch: 1),
        fingerprint: try! PublicKeyFingerprint(sha256: String(repeating: "a", count: 64)))
    static func run() throws -> PairingFixtureRecord {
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
        check("oversized") { _ = try store.frame(Data([0, 1, 0, 1]), peer: peer) }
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
        return .init(outcomes: results, snapshot: paired)
    }
}
