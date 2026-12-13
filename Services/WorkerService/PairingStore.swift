import Foundation
import Security
import CryptoKit
import LocalAuthentication
import SignalboxCore

enum PairingFailure: String, Error, Codable { case setupRequired, unavailable, invalidCandidate, expired, approvalRequired, alreadyPaired, storage, wrongOperation, closed, oversized }
protocol PairingPersistence: Sendable {
    func load() throws -> ControllerApproval
    func save(_ approval: ControllerApproval) throws
}
/// Queries are limited to this product's per-user login-Keychain item; never enumerate a keychain.
struct KeychainPairingPersistence: PairingPersistence {
    let account: String
    init(account: String = "controller-v1") { self.account = account }
    private var query: [String: Any] {
        let context = LAContext(); context.interactionNotAllowed = true
        return [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.signalbox.worker.pairing", kSecAttrAccount as String: account,
        kSecUseAuthenticationContext as String: context] }
    func load() throws -> ControllerApproval {
        var request = query; request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?; let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return .unpaired }
        guard status == errSecSuccess, let bytes = item as? Data else { throw PairingFailure.storage }
        do { return try JSONDecoder().decode(ControllerApproval.self, from: bytes) } catch { throw PairingFailure.storage }
    }
    func save(_ approval: ControllerApproval) throws {
        let data = try JSONEncoder().encode(approval)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query; insert[kSecValueData as String] = data
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw PairingFailure.storage }
        } else if status != errSecSuccess { throw PairingFailure.storage }
    }
}
struct PairingCandidate: Codable, Equatable, Sendable {
    let token: UUID
    let peer: PresentedController
    let code: String
    let expiresAt: UInt64
}
struct PairingSnapshot: Codable, Equatable, Sendable {
    var status: String
    var candidate: PairingCandidate?
    var controller: ControllerPin?
    var address: String?
    /// The eight characters the Studio shows for this Mac. Absent from an older service's reply.
    var workerName: String?
    /// The fingerprint of this Mac's own link key, or nothing when it has no identity yet. Public;
    /// it is what the Studio pins. Absent from an older service's reply.
    var identityFingerprint: String?
    /// With no controller and no request in progress, a Mac without an identity says so.
    mutating func describe(identity fingerprint: PublicKeyFingerprint?, failure: LinkIdentityFailure?) {
        identityFingerprint = fingerprint?.sha256
        if fingerprint == nil, controller == nil, candidate == nil { status = failure?.status ?? "Worker identity required" }
    }
}
/// The enrollment exchange's arithmetic (B-05; D-10, D-11). Each side commits to its nonce before
/// either nonce is revealed, so neither can pick its nonce after seeing the other's, and the code
/// covers both public keys, so a relay holding neither private key shows the two Macs different codes.
enum PairingCode {
    static let nonceBytes = 32
    static let commitmentBytes = 32
    /// What a side sends before its nonce: SHA-256 of the 32 nonce bytes.
    static func commitment(_ nonce: Data) -> Data { Data(SHA256.hash(data: nonce)) }
    /// What `PairingStore.propose` hashes ahead of the controller's fingerprint: the Worker's nonce,
    /// the controller's nonce, then this Mac's own lower-case hexadecimal fingerprint as UTF-8.
    static func binding(workerNonce: Data, controllerNonce: Data, worker: PublicKeyFingerprint) -> Data {
        workerNonce + controllerNonce + Data(worker.sha256.utf8)
    }
    /// The eight upper-case hexadecimal characters both Macs show: the first four bytes of SHA-256 over
    /// the binding, then the controller's lower-case hexadecimal fingerprint as UTF-8.
    static func code(binding: Data, controller: PublicKeyFingerprint) -> String {
        SHA256.hash(data: binding + Data(controller.sha256.utf8)).prefix(4).map { String(format: "%02X", $0) }.joined()
    }
    static func code(workerNonce: Data, controllerNonce: Data, worker: PublicKeyFingerprint, controller: PublicKeyFingerprint) -> String {
        code(binding: binding(workerNonce: workerNonce, controllerNonce: controllerNonce, worker: worker), controller: controller)
    }
}
/// A short-lived proposal lives in memory only. Only approve(token:) can persist trust.
final class PairingStore: @unchecked Sendable {
    private let lock = NSLock()
    private let persistence: any PairingPersistence
    private let now: @Sendable () -> UInt64
    private var approval: ControllerApproval
    private var candidate: PairingCandidate?
    init(persistence: any PairingPersistence, now: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) throws {
        self.persistence = persistence; self.now = now; self.approval = try persistence.load()
    }
    func snapshot() -> PairingSnapshot {
        lock.lock(); defer { lock.unlock() }
        if let candidate, now() >= candidate.expiresAt { self.candidate = nil }
        let pin: ControllerPin?; if case .approved(let value) = approval { pin = value } else { pin = nil }
        return .init(status: candidate != nil ? "Compare both Macs" : pin != nil ? "Paired controller" : "Unpaired", candidate: candidate, controller: pin)
    }
    func propose(peer: PresentedController, binding: Data) throws -> PairingCandidate {
        lock.lock(); defer { lock.unlock() }
        guard binding.count >= 32, binding.count <= 256 else { throw PairingFailure.invalidCandidate }
        guard case .approved = approval else {
            let code = PairingCode.code(binding: binding, controller: peer.fingerprint)
            let time = now(); guard time <= UInt64.max - 120_000_000_000 else { throw PairingFailure.expired }
            let value = PairingCandidate(token: UUID(), peer: peer, code: code, expiresAt: time + 120_000_000_000)
            candidate = value; approval = .pending; return value
        }
        throw PairingFailure.alreadyPaired
    }
    func approve(token: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        guard let value = candidate, value.token == token else { throw PairingFailure.approvalRequired }
        guard now() < value.expiresAt else { candidate = nil; throw PairingFailure.expired }
        let pin = ControllerPin(machine: value.peer.identity.machine, instanceID: value.peer.identity.instanceID, fingerprint: value.peer.fingerprint)
        let next = ControllerApproval.approved(pin)
        do { try persistence.save(next) } catch { candidate = nil; throw PairingFailure.storage }
        approval = next; candidate = nil
    }
    func revoke() throws {
        lock.lock(); defer { lock.unlock() }
        // Fail closed in memory even when durable storage is unavailable.
        approval = .revoked; candidate = nil
        try persistence.save(.revoked)
    }
    func authorize(_ peer: PresentedController) throws {
        lock.lock(); defer { lock.unlock() }
        if let rejection = approval.rejection(for: peer) { throw rejection }
    }
    func pin() throws -> ControllerPin {
        lock.lock(); defer { lock.unlock() }
        guard case .approved(let pin) = approval else { throw PairingFailure.approvalRequired }
        return pin
    }
    func frame(_ bytes: Data, peer: PresentedController) throws -> ControlFrame {
        lock.lock(); defer { lock.unlock() }
        let frame = try ControlFrameCodec.authorize(bytes, approval: approval, peer: peer)
        // An order still needs the local opt-in and exact reservation. Legacy executePartition stays closed.
        guard [.heartbeat, .requestSnapshot, .readinessContext, .admissionRequest, .presentController, .renewAttempt, .invalidateAttempt, .productOffer, .unitOrder, .evidenceAcknowledgement].contains(frame.operation.kind) else { throw PairingFailure.wrongOperation }
        return frame
    }
}
