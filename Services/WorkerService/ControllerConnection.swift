import Foundation
import Network
import Security
import CryptoKit
import LocalAuthentication
import SignalboxCore

struct ControllerAddress: Codable, Equatable, Sendable {
    let host: String
    let port: UInt16
    func validate() throws {
        guard !host.isEmpty, host.utf8.count <= 253, !host.contains(where: { $0.isWhitespace || $0.isNewline }), port > 0 else { throw PairingFailure.invalidCandidate }
    }
}
/// The reply on a working lane (`control`, `bulk`).
struct ControllerHello: Codable, Sendable {
    let version: Int
    let controller: ControllerIdentity
    let workerNonce: Data
    let controllerNonce: Data
}
/// Enrollment, second message: the controller names itself, echoes the Worker's commitment and
/// commits to its own nonce before it has seen the Worker's (B-05).
struct ControllerCommitment: Codable, Sendable {
    let version: Int
    let controller: ControllerIdentity
    let workerCommitment: Data
    let controllerCommitment: Data
}
/// Enrollment, third message: the Worker's nonce, sent only once the controller is bound to its own.
struct WorkerReveal: Codable, Sendable {
    let workerNonce: Data
}
/// Enrollment, fourth message: the controller's nonce, which must hash to its commitment.
struct ControllerReveal: Codable, Sendable {
    let controllerNonce: Data
}
/// Who is calling. `machine` is the one this Mac's readiness reports carry; `instanceID` is kept
/// beside it across restarts, because the Studio refuses an approved Worker whose instance changed.
struct WorkerIdentity: Codable, Equatable, Sendable {
    let machine: MachineIdentity
    let instanceID: UUID
    /// The eight characters the Studio shows for this machine, for matching two screens.
    var name: String { String(machine.installationID.uuidString.lowercased().prefix(8)) }
}
struct WorkerHello: Encodable {
    static let maximumBytes = 4096
    let version = 1
    let lane: String
    /// A working lane's fresh nonce. Absent from an enrollment introduction.
    let nonce: Data?
    /// Enrollment only: SHA-256 of the nonce this Mac reveals after the controller has committed.
    let commitment: Data?
    let worker: WorkerIdentity
    /// The introduction on a working lane.
    init(lane: String, nonce: Data, worker: WorkerIdentity) { self.lane = lane; self.nonce = nonce; commitment = nil; self.worker = worker }
    /// The introduction on `enrollment`: a commitment in place of the nonce.
    init(enrollment commitment: Data, worker: WorkerIdentity) { lane = "enrollment"; nonce = nil; self.commitment = commitment; self.worker = worker }
    /// The introduction as sent: a 4-byte big-endian count, then JSON. Keys are sorted so the bytes
    /// can be reproduced; a reader must not depend on their order.
    func frame() throws -> Data { try Self.frame(self) }
    /// Any message this Mac sends before a lane is linked, framed the same way.
    static func frame<Message: Encodable>(_ message: Message) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let payload = try encoder.encode(message)
        guard payload.count <= Self.maximumBytes else { throw PairingFailure.oversized }
        let count = UInt32(payload.count)
        return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + payload
    }
}
protocol ControllerByteStream: AnyObject, Sendable {
    /// The controller's key, as its certificate presented it in this connection's handshake.
    var fingerprint: PublicKeyFingerprint { get throws }
    /// This Mac's own key, as this connection presented it.
    var localFingerprint: PublicKeyFingerprint { get throws }
    func read(_ count: Int) async throws -> Data
    func write(_ data: Data) async throws
    func close()
}
protocol ControllerDialing: Sendable {
    func open(_ address: ControllerAddress, pin: PublicKeyFingerprint?) async throws -> any ControllerByteStream
}
/// The only production dialer creates outbound connections. There is no network listener.
struct NativeControllerDialer: ControllerDialing {
    let identityLabel: String
    init(identityLabel: String = "com.signalbox.worker.tls.identity") { self.identityLabel = identityLabel }
    func open(_ address: ControllerAddress, pin: PublicKeyFingerprint?) async throws -> any ControllerByteStream {
        try address.validate()
        let identity = try Self.identity(label: identityLabel)
        return try await NativeTLSStream.connect(address: address, identity: identity, pin: pin)
    }
    /// `keychain` is nil for the user's own keychains. A check that must stay out of them names one file.
    static func identity(label: String, in keychain: SecKeychain? = nil) throws -> SecIdentity {
        let context = LAContext(); context.interactionNotAllowed = true
        var query: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: label,
            kSecReturnRef as String: true, kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne, kSecUseAuthenticationContext as String: context]
        if let keychain { query[kSecMatchSearchList as String] = [keychain] }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let item = result as? [String: Any], item[kSecAttrLabel as String] as? String == label,
              let value = item[kSecValueRef as String], CFGetTypeID(value as CFTypeRef) == SecCertificateGetTypeID() else { throw PairingFailure.setupRequired }
        var identity: SecIdentity?
        guard SecIdentityCreateWithCertificate(keychain, value as! SecCertificate, &identity) == errSecSuccess,
              let identity else { throw PairingFailure.setupRequired }
        return identity
    }
}
/// Exactly-once completion across cancellation, timeout and Network callbacks.
private final class NetworkReply<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
    func finish(_ result: Result<T, Error>) {
        lock.lock(); let value = continuation; continuation = nil; lock.unlock()
        value?.resume(with: result)
    }
}
private final class VerifiedPin: @unchecked Sendable {
    private let lock = NSLock()
    private var pin: PublicKeyFingerprint?
    func set(_ pin: PublicKeyFingerprint?) { lock.lock(); self.pin = pin; lock.unlock() }
    func get() -> PublicKeyFingerprint? { lock.lock(); defer { lock.unlock() }; return pin }
}
final class NativeTLSStream: ControllerByteStream, @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "com.signalbox.worker.tls", qos: .userInitiated)
    private let lock = NSLock()
    private var peerPin: PublicKeyFingerprint?
    let localFingerprint: PublicKeyFingerprint
    private init(connection: NWConnection, local: PublicKeyFingerprint) { self.connection = connection; localFingerprint = local }
    var fingerprint: PublicKeyFingerprint {
        get throws { lock.lock(); defer { lock.unlock() }; guard let peerPin else { throw PairingFailure.closed }; return peerPin }
    }
    /// SHA-256, in lower-case hex, of a public key's external representation: the value the Studio pins.
    static func fingerprint(publicKey bytes: Data) -> PublicKeyFingerprint? {
        try? PublicKeyFingerprint(sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    /// The fingerprint of the key `identity` signs with, read from its certificate.
    static func fingerprint(of identity: SecIdentity) -> PublicKeyFingerprint? {
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess, let certificate, let key = SecCertificateCopyKey(certificate),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
        return fingerprint(publicKey: bytes)
    }
    /// Public-key pin, the leaf's own signature and its X.509 validity. During enrollment only, the
    /// presented leaf anchors its own chain; this establishes no persisted/work trust. A trust
    /// evaluation does not check the signature of the anchor it is given, so the leaf's
    /// self-signature (ECDSA with SHA-256 by its own P-256 key) is checked here directly.
    static func validate(_ trust: SecTrust, pin: PublicKeyFingerprint?) -> PublicKeyFingerprint? {
        guard let certificates = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = certificates.first,
              let key = SecCertificateCopyKey(leaf), let bytes = SecKeyCopyExternalRepresentation(key, nil) as Data?,
              let fingerprint = fingerprint(publicKey: bytes),
              pin == nil || fingerprint == pin,
              LinkCertificate.signed(SecCertificateCopyData(leaf) as Data, by: bytes) else { return nil }
        guard SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { return nil }
        return fingerprint
    }
    static func connect(address: ControllerAddress, identity: SecIdentity, pin: PublicKeyFingerprint?) async throws -> NativeTLSStream {
        let tls = NWProtocolTLS.Options()
        guard let local = sec_identity_create(identity), let own = fingerprint(of: identity) else { throw PairingFailure.setupRequired }
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        let verified = VerifiedPin()
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let result = Self.validate(sec_trust_copy_ref(trust).takeRetainedValue(), pin: pin)
            verified.set(result); complete(result != nil)
        }, DispatchQueue(label: "com.signalbox.worker.verify"))
        let connection = NWConnection(host: NWEndpoint.Host(address.host), port: NWEndpoint.Port(rawValue: address.port)!, using: NWParameters(tls: tls, tcp: .init()))
        let stream = NativeTLSStream(connection: connection, local: own)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let reply = NetworkReply(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: reply.finish(.success(()))
                    case .failed, .cancelled: reply.finish(.failure(PairingFailure.unavailable))
                    default: break
                    }
                }
                stream.queue.asyncAfter(deadline: .now() + 10) { reply.finish(.failure(PairingFailure.unavailable)); if connection.state != .ready { connection.cancel() } }
                connection.start(queue: stream.queue)
            }
        } onCancel: { connection.cancel() }
        stream.peerPin = verified.get()
        return stream
    }
    func read(_ count: Int) async throws -> Data {
        guard count > 0, count <= ControlFrameCodec.maximumPayloadBytes else { throw PairingFailure.oversized }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let reply = NetworkReply<Data>(continuation)
                connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, complete, error in
                    guard error == nil, let data, data.count == count else { reply.finish(.failure(PairingFailure.closed)); return }
                    reply.finish(.success(data))
                }
                queue.asyncAfter(deadline: .now() + 30) { reply.finish(.failure(PairingFailure.unavailable)) }
            }
        } onCancel: { self.close() }
    }
    func write(_ data: Data) async throws {
        guard data.count <= ControlFrameCodec.maximumPayloadBytes + 4 else { throw PairingFailure.oversized }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let reply = NetworkReply(continuation)
                connection.send(content: data, completion: .contentProcessed { error in
                    reply.finish(error == nil ? .success(()) : .failure(PairingFailure.closed))
                })
                queue.asyncAfter(deadline: .now() + 30) { reply.finish(.failure(PairingFailure.unavailable)) }
            }
        } onCancel: { self.close() }
    }
    func close() { connection.cancel() }
    deinit { connection.cancel() }
}

/// The control and bulk channels own separate streams and queues. Bulk cannot enqueue
/// bytes ahead of authority/control traffic. No arbitrary paths or shell operations exist.
final class ControllerConnection: @unchecked Sendable {
    let store: PairingStore
    private let dialer: any ControllerDialing
    private let lock = NSLock()
    private var control: (any ControllerByteStream)?
    private var bulk: (any ControllerByteStream)?
    private var peer: PresentedController?
    let worker: WorkerIdentity
    init(store: PairingStore, dialer: any ControllerDialing, worker: WorkerIdentity) { self.store = store; self.dialer = dialer; self.worker = worker }
    func fresh() -> ControllerConnection { .init(store: store, dialer: dialer, worker: worker) }
    private static func nonce() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: PairingCode.nonceBytes)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw PairingFailure.unavailable }
        return Data(bytes)
    }
    /// One reply of at most 4096 bytes, refused unless it re-encodes to exactly what arrived.
    private func reply<Message: Codable>(_ stream: any ControllerByteStream, as type: Message.Type) async throws -> Message {
        let size = try ControlFrameCodec.payloadLength(header: await stream.read(4))
        guard size <= WorkerHello.maximumBytes else { throw PairingFailure.oversized }
        do {
            let bytes = try await stream.read(size)
            let response = try JSONDecoder().decode(Message.self, from: bytes)
            let original = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary
            let canonical = try JSONSerialization.jsonObject(with: JSONEncoder().encode(response)) as? NSDictionary
            guard original == canonical else { throw PairingFailure.invalidCandidate }
            return response
        } catch { throw PairingFailure.invalidCandidate }
    }
    /// A working lane: a fresh nonce out, the controller's identity back. No code is made here.
    private func hello(_ stream: any ControllerByteStream, lane: String) async throws -> PresentedController {
        let nonce = try Self.nonce()
        try await stream.write(WorkerHello(lane: lane, nonce: nonce, worker: worker).frame())
        let response = try await reply(stream, as: ControllerHello.self)
        guard response.version == 1, response.workerNonce == nonce, response.controllerNonce.count == PairingCode.nonceBytes else { throw PairingFailure.invalidCandidate }
        return PresentedController(identity: response.controller, fingerprint: try stream.fingerprint)
    }
    /// Enrollment in four messages (B-05): this Mac commits, the controller commits, this Mac reveals,
    /// the controller reveals. Neither side sees the other's nonce before it is bound to its own, so a
    /// controller that answers second cannot search for a nonce that makes the code it wants.
    private func enroll(_ stream: any ControllerByteStream) async throws -> (PresentedController, Data) {
        let nonce = try Self.nonce(), commitment = PairingCode.commitment(nonce)
        try await stream.write(WorkerHello(enrollment: commitment, worker: worker).frame())
        let committed = try await reply(stream, as: ControllerCommitment.self)
        guard committed.version == 1, committed.workerCommitment == commitment,
              committed.controllerCommitment.count == PairingCode.commitmentBytes else { throw PairingFailure.invalidCandidate }
        try await stream.write(WorkerHello.frame(WorkerReveal(workerNonce: nonce)))
        let revealed = try await reply(stream, as: ControllerReveal.self)
        guard revealed.controllerNonce.count == PairingCode.nonceBytes,
              PairingCode.commitment(revealed.controllerNonce) == committed.controllerCommitment else { throw PairingFailure.invalidCandidate }
        let peer = PresentedController(identity: committed.controller, fingerprint: try stream.fingerprint)
        return (peer, PairingCode.binding(workerNonce: nonce, controllerNonce: revealed.controllerNonce, worker: try stream.localFingerprint))
    }
    func begin(_ address: ControllerAddress) async throws {
        close()
        let stream = try await dialer.open(address, pin: nil); defer { stream.close() }
        let (peer, binding) = try await enroll(stream)
        _ = try store.propose(peer: peer, binding: binding)
    }
    func reconnect(_ address: ControllerAddress) async throws {
        close()
        let pin = try store.pin()
        let first = try await dialer.open(address, pin: pin.fingerprint)
        do {
            let peer = try await hello(first, lane: "control"); try store.authorize(peer)
            let second = try await dialer.open(address, pin: pin.fingerprint)
            do {
                let bulkPeer = try await hello(second, lane: "bulk"); try store.authorize(bulkPeer)
                guard peer == bulkPeer else { throw TrustRejection.controllerMismatch }
                install(control: first, bulk: second, peer: peer)
            } catch { second.close(); throw error }
        } catch { first.close(); throw error }
    }
    private func install(control: any ControllerByteStream, bulk: any ControllerByteStream, peer: PresentedController) {
        lock.lock(); defer { lock.unlock() }; self.control = control; self.bulk = bulk; self.peer = peer
    }
    private func channels() throws -> (any ControllerByteStream, any ControllerByteStream, PresentedController) {
        lock.lock(); defer { lock.unlock() }
        guard let control, let bulk, let peer else { throw PairingFailure.closed }; return (control, bulk, peer)
    }
    @MainActor func productLane(cache: ArtifactCache?) throws -> ProductLane {
        let (control, bulk, peer) = try channels()
        return ProductLane(control: control, bulk: bulk, peer: peer, store: store, worker: worker.machine, cache: cache)
    }
    func receiveControl() async throws -> ControlFrame {
        do {
            let (stream, _, peer) = try channels(); try store.authorize(peer)
            let header = try await stream.read(4)
            let count = try ControlFrameCodec.payloadLength(header: header)
            let bytes = try await stream.read(count)
            return try store.frame(header + bytes, peer: peer)
        } catch { close(); throw error }
    }
    /// This Worker's own contact on `control` (B-14), one heartbeat after every `wait`, from a task of
    /// its own, so no observation, probe or frame handler can hold it up. Core promises one every ten
    /// seconds; the Studio lets a link go after thirty silent ones. A failed send closes both lanes,
    /// and the read loop redials.
    func heartbeat(wait: @escaping @Sendable () async throws -> Void) -> Task<Void, Never> {
        Task.detached { [weak self] in
            var sequence: UInt64 = 0
            while true {
                do { try await wait() } catch { return }
                guard !Task.isCancelled, let self else { return }
                sequence += 1
                do { try await self.sendHeartbeat(sequence: sequence) } catch { self.close(); return }
            }
        }
    }
    func sendHeartbeat(sequence: UInt64) async throws {
        let (stream, _, peer) = try channels(); try store.authorize(peer)
        let frame = ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: sequence))
        try await stream.write(ControlFrameCodec.encode(frame)); try store.authorize(peer)
    }
    func sendReadiness(_ publication: ReadinessPublication) async throws {
        try await sendSnapshot(publication.snapshot)
    }
    func sendSnapshot(_ snapshot: ReadinessSnapshot) async throws {
        let (stream, _, peer) = try channels(); try store.authorize(peer)
        let frame = ControlFrame(version: .init(major: 1, minor: 1), requestID: UUID(), operation: .readinessSnapshot(snapshot))
        try await stream.write(ControlFrameCodec.encode(frame)); try store.authorize(peer)
    }
    /// Admission replies are protocol 1.2 only; an older meaning is never reused for them.
    func sendAdmission(_ response: AdmissionResponse) async throws {
        let (stream, _, peer) = try channels(); try store.authorize(peer)
        let frame = ControlFrame(version: .init(major: 1, minor: 2), requestID: UUID(), operation: .admissionResponse(response))
        try await stream.write(ControlFrameCodec.encode(frame)); try store.authorize(peer)
    }
    func sendBulk(_ bytes: Data) async throws {
        guard !bytes.isEmpty, bytes.count <= 65_536 else { throw PairingFailure.oversized }
        let (_, stream, peer) = try channels(); try store.authorize(peer)
        try await stream.write(bytes)
        try store.authorize(peer)
    }
    func revoke() throws { close(); try store.revoke() }
    func close() {
        lock.lock(); let first = control; let second = bulk
        control = nil; bulk = nil; peer = nil; lock.unlock()
        first?.close(); second?.close()
    }
    deinit { close() }
}

/// One native owner in the persistent service. XPC callers are already authenticated
/// by S-02. No approval is accepted from the network or from a fixture transcript.
@MainActor final class PairingService {
    static let shared = PairingService()
    private var store: PairingStore?
    private var connection: ControllerConnection?
    private var address: ControllerAddress?
    private var loop: Task<Void, Never>?
    private var issue: String?
    private var connected = false
    private var lastContactNanoseconds: UInt64?
    var artifactCache: ArtifactCache?
    var onControl: (ControlFrame, ProductLane) async throws -> Void = { _, _ in }
    var onDisconnect: () async -> Void = {}
    /// How long the link waits between its own heartbeats: core's ten seconds. A test waits by hand.
    var heartbeatWait: @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(10)) }
    private var saveAddress: (ControllerAddress?) -> Void = { _ in }
    private let worker: WorkerIdentity
    private let identity: LinkIdentity
    private var linkFingerprint: PublicKeyFingerprint?
    private var linkFailure: LinkIdentityFailure?
    init(store: PairingStore, dialer: any ControllerDialing, worker: WorkerIdentity, identity: LinkIdentity, address: ControllerAddress? = nil,
         saveAddress: @escaping (ControllerAddress?) -> Void = { _ in }) {
        self.worker = worker; self.identity = identity
        self.store = store; self.connection = ControllerConnection(store: store, dialer: dialer, worker: worker)
        self.address = address; self.saveAddress = saveAddress
        readIdentity()
    }
    init() {
        // The same stored machine the readiness reports use, so the Studio can match the two.
        let worker = ReadinessService.workerIdentity(); self.worker = worker
        // This process makes the key, so the key's access list names the process that dials with it.
        identity = LinkIdentity(keychain: SystemLinkIdentityKeychain())
        saveAddress = { address in
            if let address, let bytes = try? JSONEncoder().encode(address) { UserDefaults.standard.set(bytes, forKey: "com.signalbox.worker.controller-address") }
            else { UserDefaults.standard.removeObject(forKey: "com.signalbox.worker.controller-address") }
        }
        do {
            let store = try PairingStore(persistence: KeychainPairingPersistence())
            self.store = store; self.connection = ControllerConnection(store: store, dialer: NativeControllerDialer(), worker: worker)
            if let bytes = UserDefaults.standard.data(forKey: "com.signalbox.worker.controller-address"),
               let address = try? JSONDecoder().decode(ControllerAddress.self, from: bytes),
               (try? store.pin()) != nil { self.address = address; start() }
        } catch { issue = "Secure storage unavailable" }
        readIdentity()
    }
    /// Looks once; the menu's five-second poll reads what was found, not the Keychain.
    private func readIdentity() {
        do { linkFingerprint = try identity.fingerprint(); linkFailure = nil }
        catch { linkFingerprint = nil; linkFailure = error as? LinkIdentityFailure ?? .unavailable }
    }
    func perform(_ action: String, payload: Data) async -> Data {
        do {
            guard payload.count <= 4096, let store, let connection else { throw PairingFailure.storage }
            switch action {
            case "snapshot": break
            case "begin":
                lastContactNanoseconds = nil
                let value = try JSONDecoder().decode(ControllerAddress.self, from: payload); try value.validate()
                loop?.cancel(); loop = nil; connected = false; address = value
                await onDisconnect()
                connection.close()
                let enrolling = connection.fresh()
                self.connection = enrolling
                try await enrolling.begin(value); issue = nil
            case "approve":
                let token = try JSONDecoder().decode(UUID.self, from: payload)
                try store.approve(token: token)
                saveAddress(address)
                issue = nil; start()
            case "revoke":
                lastContactNanoseconds = nil
                loop?.cancel(); loop = nil; connected = false
                saveAddress(nil)
                await onDisconnect()
                try connection.revoke(); issue = nil
            case "createIdentity":
                guard payload.isEmpty else { throw PairingFailure.wrongOperation }
                // Off the main actor: it is Keychain work and a certificate check.
                let identity = identity
                let made = try await Task.detached { try identity.create() }.value
                linkFingerprint = made; linkFailure = nil; issue = nil
            default: throw PairingFailure.wrongOperation
            }
        } catch let failure as LinkIdentityFailure {
            linkFingerprint = nil; linkFailure = failure; issue = failure.status
        } catch {
            // Fixed vocabulary only: no error interpolation, keys, peer bytes or secrets.
            if error as? PairingFailure == .setupRequired { readIdentity() }
            issue = error as? PairingFailure == .setupRequired ? "Worker identity required" : "Pairing failed"
        }
        var snapshot = store?.snapshot() ?? PairingSnapshot(status: "Secure storage unavailable")
        snapshot.address = address?.host
        snapshot.workerName = worker.name
        snapshot.describe(identity: linkFingerprint, failure: linkFailure)
        if let issue { snapshot.status = issue }
        else if snapshot.controller != nil { snapshot.status = connected ? "Controller connected" : "Paired controller unavailable" }
        return (try? JSONEncoder().encode(snapshot)) ?? Data()
    }
    func contactAge(clock: any MonotonicClock = WorkerMonotonicClock()) -> UInt64? {
        guard let lastContactNanoseconds else { return nil }
        let now = clock.nowNanoseconds(); return now >= lastContactNanoseconds ? now - lastContactNanoseconds : nil
    }
    func publish(_ publication: ReadinessPublication) async throws {
        guard connected, let connection else { throw PairingFailure.closed }
        try await connection.sendReadiness(publication)
    }
    func publishSnapshot(_ snapshot: ReadinessSnapshot) async throws {
        guard connected, let connection else { throw PairingFailure.closed }
        try await connection.sendSnapshot(snapshot)
    }
    func publishAdmission(_ response: AdmissionResponse) async throws {
        guard connected, let connection else { throw PairingFailure.closed }
        try await connection.sendAdmission(response)
    }
    func shutdown() { loop?.cancel(); loop = nil; connected = false; connection?.close() }
    private func start() {
        loop?.cancel()
        guard let address, let previous = connection else { return }
        // A cancelled read or dial must never install or close its successor's streams.
        previous.close()
        let connection = previous.fresh()
        self.connection = connection
        loop = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await connection.reconnect(address)
                    try Task.checkCancellation()
                    let products = try connection.productLane(cache: self?.artifactCache)
                    defer { products.cancel() }
                    // Started before the first read: a frame handler may wait on an observation or a lease.
                    let beat = connection.heartbeat(wait: self?.heartbeatWait ?? { try await Task.sleep(for: .seconds(10)) })
                    defer { beat.cancel() }
                    self?.connected = true
                    self?.lastContactNanoseconds = WorkerMonotonicClock().nowNanoseconds()
                    while !Task.isCancelled {
                        let frame = try await connection.receiveControl()
                        try Task.checkCancellation()
                        try await self?.onControl(frame, products)
                        try Task.checkCancellation()
                        self?.lastContactNanoseconds = WorkerMonotonicClock().nowNanoseconds()
                    }
                } catch {
                    connection.close()
                    guard !Task.isCancelled else { return }
                    self?.connected = false
                    await self?.onDisconnect()
                }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            }
            connection.close()
        }
    }
}

/// One presentation on this authenticated pair of streams. Never look up a
/// replacement connection to send a late reply or to close a failed transfer.
@MainActor final class ProductLane {
    private let control: any ControllerByteStream
    private let bulk: any ControllerByteStream
    private let peer: PresentedController
    private let store: PairingStore
    private let worker: MachineIdentity
    private let cache: ArtifactCache?
    private var paired: PairedAuthority?
    private var confirmed: (offer: ProductOffer, reply: ProductAcknowledgement, record: ArtifactCacheRecord)?
    private(set) var delivery: Task<ArtifactAdmission, Error>?

    fileprivate init(control: any ControllerByteStream, bulk: any ControllerByteStream, peer: PresentedController,
                     store: PairingStore, worker: MachineIdentity, cache: ArtifactCache?) {
        self.control = control; self.bulk = bulk; self.peer = peer
        self.store = store; self.worker = worker; self.cache = cache
    }

    private var cancelled = false
    private var receipts: PairedReceiptTransport?
    func cancel() { cancelled = true; delivery?.cancel(); receipts?.cancel() }

    /// The artifact receiver and attempt authority use the same stream presentation.
    func route(_ frame: ControlFrame, capabilities: WorkerCapabilities?, service: ServiceAuthority? = nil) throws -> Bool {
        guard !cancelled else { throw PairingFailure.closed }
        switch frame.operation {
        case .presentController:
            guard paired == nil else { throw PairingFailure.wrongOperation }
            let approval = ControllerApproval.approved(try store.pin())
            let presentation = try PairedAuthority(presentation: ControlFrameCodec.encode(frame), approval: approval, peer: peer)
            try service?.receive(frame, presentation: presentation, peer: peer, approval: approval)
            paired = presentation
            if let service, let supervisor = service.supervisor {
                let transport = PairedReceiptTransport(control: control, bulk: bulk, peer: peer, store: store,
                                                       paired: presentation, worker: worker, supervisor: supervisor)
                receipts = transport
                service.attach(transport)
            }
        case .evidenceAcknowledgement:
            guard let receipts else { throw PairingFailure.wrongOperation }
            try receipts.receive(frame)
        case .unitOrder:
            guard let paired, let service, let cache, let confirmed, let capabilities else {
                throw PairingFailure.wrongOperation
            }
            try service.submit(frame, paired: paired, worker: worker, approval: .approved(store.pin()), peer: peer,
                               cache: cache, product: confirmed.offer, acknowledgement: confirmed.reply,
                               record: confirmed.record, observed: capabilities)
        case .renewAttempt, .invalidateAttempt:
            guard let paired, let service else { throw PairingFailure.wrongOperation }
            try service.receive(frame, presentation: paired, peer: peer, approval: .approved(store.pin()))
        case .admissionRequest(let request):
            // Legacy 1.2 reservations do not present an epoch separately. Once
            // recorded, another epoch must present before it can take new work.
            if [.acquire, .poll].contains(request.action.kind),
               let known = service?.supervisor?.snapshot.controller, known != peer.identity {
                throw PairingFailure.wrongOperation
            }
            return false
        case .productOffer:
            guard let paired, let cache, delivery == nil else { throw PairingFailure.wrongOperation }
            let transfer = try ProductTransfer(request: ControlFrameCodec.encode(frame), paired: paired,
                                               worker: worker, approval: .approved(store.pin()), peer: peer)
            confirmed = nil
            service?.receiving(transfer.offer.manifest.partition.identifier, request: frame.requestID)
            delivery = Task { [control, bulk, store, peer] in
                defer { service?.received(frame.requestID) }
                do {
                    let receiver = ArtifactReceiver(cache: cache, capabilities: { capabilities })
                    let (admission, reply) = try await receiver.receive(transfer, from: bulk) {
                        try store.authorize(peer)
                    }
                    try Task.checkCancellation()
                    try store.authorize(peer)
                    let response = ControlFrame(version: .init(minor: 4), requestID: UUID(),
                                                operation: .productAcknowledgement(reply))
                    // Once the reply reaches Control, another offer may arrive
                    // even before the network reports write completion.
                    confirmed = (transfer.offer, reply, admission.record)
                    delivery = nil
                    try await control.write(ControlFrameCodec.encode(response))
                    return admission
                } catch {
                    control.close(); bulk.close()
                    throw error
                }
            }
        default: return false
        }
        return true
    }
}
