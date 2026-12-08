import AppKit
import Foundation
import Network
import Security
import SignalboxCore
import Testing
@testable import SignalboxWorker

private final class PairingClock: @unchecked Sendable {
    private let lock = NSLock(); private var time: UInt64 = 100
    func now() -> UInt64 { lock.lock(); defer { lock.unlock() }; return time }
    func expire() { lock.lock(); time += 120_000_000_000; lock.unlock() }
}
final class ControllerFixtureStream: ControllerByteStream, @unchecked Sendable {
    private let lock = NSLock()
    let fingerprint = PairingFixture.peer.fingerprint
    private var input = Data()
    private var closed = false
    private var bulk = false
    private var sentFrames: [ControlFrame] = []
    func frames() -> [ControlFrame] { lock.lock(); defer { lock.unlock() }; return sentFrames }
    var brokenHello = false
    var oversizedHello = false
    var controlBytes: Data?
    var heldBulk: CheckedContinuation<Void, Error>?
    var didHoldBulk = false
    func read(_ count: Int) async throws -> Data { try take(count) }
    private func take(_ count: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed, input.count >= count else { throw PairingFailure.closed }
        let value = Data(input.prefix(count)); input.removeFirst(count); return value
    }
    func write(_ data: Data) async throws {
        if bulk {
            try await withCheckedThrowingContinuation { continuation in hold(continuation) }
            return
        }
        if try recordReadiness(data) { return }
        try hello(data)
    }
    private func hold(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock(); heldBulk = continuation; didHoldBulk = true; lock.unlock()
    }
    private func recordReadiness(_ data: Data) throws -> Bool {
        guard data.count >= 4 else { return false }
        let size = try ControlFrameCodec.payloadLength(header: Data(data.prefix(4)))
        guard data.count >= size + 4,
              let object = try JSONSerialization.jsonObject(with: Data(data.dropFirst(4).prefix(size))) as? [String: Any], object["operation"] != nil else { return false }
        var remaining = data; var frames: [ControlFrame] = []
        while !remaining.isEmpty {
            let length = try ControlFrameCodec.payloadLength(header: Data(remaining.prefix(4)))
            frames.append(try ControlFrameCodec.decode(Data(remaining.prefix(length + 4))))
            remaining.removeFirst(length + 4)
        }
        lock.lock(); sentFrames += frames; lock.unlock(); return true
    }
    private func hello(_ data: Data) throws {
        lock.lock(); defer { lock.unlock() }
        let hello = try JSONSerialization.jsonObject(with: Data(data.dropFirst(4))) as! [String: Any]
        let nonce = Data(base64Encoded: hello["nonce"] as! String)!
        let lane = hello["lane"] as! String
        let payload = try JSONEncoder().encode(ControllerHello(version: 1, controller: PairingFixture.peer.identity,
            workerNonce: brokenHello ? Data() : nonce, controllerNonce: Data(repeating: 3, count: 32)))
        let count = UInt32(payload.count)
        input = oversizedHello ? Data([0, 0, 32, 0]) : Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + payload
        if lane == "control" { input += try controlBytes ?? ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 42))) }
        bulk = lane == "bulk"
    }
    func close() {
        lock.lock(); closed = true; let pending = heldBulk; heldBulk = nil; lock.unlock()
        pending?.resume(throwing: PairingFailure.closed)
    }
    func releaseBulk() {
        lock.lock(); let pending = heldBulk; heldBulk = nil; lock.unlock(); pending?.resume()
    }
    func bulkIsHeld() -> Bool { lock.lock(); defer { lock.unlock() }; return didHoldBulk }
}
final class ControllerFixtureDialer: ControllerDialing, @unchecked Sendable {
    private let lock = NSLock()
    private var streams: [ControllerFixtureStream] = []
    private var pins: [PublicKeyFingerprint?] = []
    var brokenHello = false
    var oversizedHello = false
    var controlBytes: Data?
    func open(_ address: ControllerAddress, pin: PublicKeyFingerprint?) async throws -> any ControllerByteStream {
        try address.validate(); return create(pin)
    }
    private func create(_ pin: PublicKeyFingerprint?) -> ControllerFixtureStream {
        lock.lock(); defer { lock.unlock() }
        let stream = ControllerFixtureStream(); stream.brokenHello = brokenHello; stream.oversizedHello = oversizedHello; stream.controlBytes = controlBytes
        streams.append(stream); pins.append(pin); return stream
    }
    func allPins() -> [PublicKeyFingerprint?] { lock.lock(); defer { lock.unlock() }; return pins }
    func first() -> ControllerFixtureStream { lock.lock(); defer { lock.unlock() }; return streams.first! }
    func last() -> ControllerFixtureStream { lock.lock(); defer { lock.unlock() }; return streams.last! }
}
private final class PairingResourceBundle: NSObject {}
/// One test at a time may hold the main thread for a long stretch, or need it against a deadline.
/// Suites run in parallel and main-actor work is served first come, first served, so a reply that
/// needs the main actor waits behind every render test queued before it (B-03). A test that renders
/// in one uninterrupted stretch takes this turn, and so does the timed XPC check; a test that
/// yields between renders does not need to.
actor MainThreadTurn {
    static let shared = MainThreadTurn()
    private var taken = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    func take() async {
        if taken { await withCheckedContinuation { waiting.append($0) } } else { taken = true }
    }
    /// Hands the turn straight to the longest waiter, so it never looks free in between.
    func giveBack() {
        if waiting.isEmpty { taken = false } else { waiting.removeFirst().resume() }
    }
}
private final class TurnCount: @unchecked Sendable {
    private let lock = NSLock(); private var holders = 0; private var most = 0
    func enter() { lock.lock(); holders += 1; most = max(most, holders); lock.unlock() }
    func leave() { lock.lock(); holders -= 1; lock.unlock() }
    var mostAtOnce: Int { lock.lock(); defer { lock.unlock() }; return most }
}
struct MainThreadTurnTrait: TestTrait, TestScoping {
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        await MainThreadTurn.shared.take()
        do { try await function() } catch { await MainThreadTurn.shared.giveBack(); throw error }
        await MainThreadTurn.shared.giveBack()
    }
}
extension Trait where Self == MainThreadTurnTrait {
    /// Waits, off the main actor, until no other test with this trait is running.
    static var mainThreadTurn: Self { Self() }
}
struct PairingTests {
    private let address = ControllerAddress(host: "fixture.invalid", port: 4433)
    private func approved() throws -> (PairingStore, MemoryPairingPersistence) {
        let persistence = MemoryPairingPersistence(); let store = try PairingStore(persistence: persistence)
        let proposal = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 7, count: 64))
        try store.approve(token: proposal.token); return (store, persistence)
    }
    @Test func explicitApprovalExpiryAndChangedIdentity() throws {
        let clock = PairingClock(); let persistence = MemoryPairingPersistence()
        let store = try PairingStore(persistence: persistence, now: { clock.now() })
        #expect(throws: TrustRejection.unpaired) { try store.authorize(PairingFixture.peer) }
        let first = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 1, count: 32))
        #expect(throws: TrustRejection.pendingApproval) { try store.authorize(PairingFixture.peer) }
        #expect(throws: PairingFailure.approvalRequired) { try store.approve(token: UUID()) }
        clock.expire()
        #expect(throws: PairingFailure.expired) { try store.approve(token: first.token) }
        #expect(store.snapshot().candidate == nil)
        let second = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 2, count: 32))
        try store.approve(token: second.token)
        try store.authorize(PairingFixture.peer)
        #expect(throws: PairingFailure.alreadyPaired) { _ = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 3, count: 32)) }
        #expect(try PairingStore(persistence: persistence).pin() == store.pin())
        let changed = PresentedController(identity: ControllerIdentity(machine: .init(installationID: UUID()), instanceID: UUID(), epoch: 1), fingerprint: PairingFixture.peer.fingerprint)
        #expect(throws: TrustRejection.controllerMismatch) { try store.authorize(changed) }
        try store.revoke()
        #expect(throws: TrustRejection.revoked) { try store.authorize(PairingFixture.peer) }
        #expect(throws: TrustRejection.revoked) { try PairingStore(persistence: persistence).authorize(PairingFixture.peer) }
    }
    @Test func persistenceFailureAndInvalidProposalNeverGrantTrust() throws {
        let persistence = MemoryPairingPersistence(); persistence.failWrites = true
        let store = try PairingStore(persistence: persistence)
        #expect(throws: PairingFailure.invalidCandidate) { _ = try store.propose(peer: PairingFixture.peer, binding: Data()) }
        let proposal = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 0, count: 32))
        #expect(throws: PairingFailure.storage) { try store.approve(token: proposal.token) }
        #expect(throws: PairingFailure.approvalRequired) { _ = try store.pin() }
        #expect(throws: PairingFailure.storage) { try store.revoke() }
        #expect(throws: TrustRejection.revoked) { try store.authorize(PairingFixture.peer) }
    }
    @Test func permanentFixtureCoversConcreteRejectionsAndRedacts() throws {
        let record = try PairingFixture.run()
        #expect(record.outcomes == ["unpaired":"unpaired", "pending approval":"pendingApproval", "explicit fixture approval":"accepted", "reconnect pin":"accepted", "changed pin":"pinMismatch", "malformed":"malformed", "oversized":"oversized", "wrong operation":"wrongOperation", "unsupported major":"unsupportedMajor", "revoked":"revoked"])
        let output = String(decoding: try JSONEncoder().encode(record.outcomes), as: UTF8.self)
        #expect(!output.contains(PairingFixture.peer.fingerprint.sha256))
        #expect(!output.contains("PRIVATE KEY") && !output.contains("fixture-only"))
        #expect(record.mode == "pairing-fixture" && !record.executionEnabled)
    }
    @Test func approvedOutboundReconnectUsesPinAndRevocationClosesTraffic() async throws {
        let (store, _) = try approved(); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer)
        defer { connection.close() }
        try await connection.reconnect(address)
        #expect(try await connection.receiveControl().operation == .heartbeat(sequence: 42))
        #expect(dialer.allPins().count == 2 && dialer.allPins().allSatisfy { $0 == PairingFixture.peer.fingerprint })
        try connection.revoke()
        await #expect(throws: PairingFailure.closed) { try await connection.receiveControl() }
        await #expect(throws: PairingFailure.approvalRequired) { try await connection.reconnect(address) }
    }
    @Test func enrollmentDoesNotPermitTrafficAndMalformedHelloCloses() async throws {
        let store = try PairingStore(persistence: MemoryPairingPersistence()); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer)
        try await connection.begin(address)
        #expect(store.snapshot().candidate != nil && dialer.allPins().first! == nil)
        await #expect(throws: PairingFailure.closed) { try await connection.receiveControl() }
        dialer.brokenHello = true
        await #expect(throws: PairingFailure.invalidCandidate) { try await connection.begin(address) }
        dialer.brokenHello = false; dialer.oversizedHello = true
        await #expect(throws: PairingFailure.oversized) { try await connection.begin(address) }
        let restarted = try PairingStore(persistence: MemoryPairingPersistence())
        #expect(restarted.snapshot().candidate == nil)
    }
    @Test func headerBoundsAndWrongOperationCloseConnection() async throws {
        for bytes in [Data([0, 1, 0, 1]), try ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .drain))] {
            let (store, _) = try approved(); let dialer = ControllerFixtureDialer(); dialer.controlBytes = bytes
            let connection = ControllerConnection(store: store, dialer: dialer)
            try await connection.reconnect(address)
            await #expect(throws: (any Error).self) { try await connection.receiveControl() }
            await #expect(throws: PairingFailure.closed) { try await connection.receiveControl() }
        }
    }
    @Test func boundedBulkCannotBlockControl() async throws {
        let (store, _) = try approved(); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer)
        try await connection.reconnect(address)
        let bulk = dialer.last()
        let transfer = Task { try await connection.sendBulk(Data(repeating: 1, count: 65_536)) }
        for _ in 0..<100 where !bulk.bulkIsHeld() { await Task.yield() }
        #expect(bulk.bulkIsHeld())
        let readiness = ReadinessPublication(report: ReadinessFixture.report("capabilities"), event: .init(source: ReadinessFixture.source, generation: UUID(), sequence: 7, receivedAtNanoseconds: 0, kind: .full))
        try await connection.sendReadiness(readiness)
        #expect(dialer.first().frames().map(\.operation.kind) == [.readinessSnapshot])
        #expect(dialer.first().frames().last?.operation == .readinessSnapshot(readiness.snapshot))
        #expect(try await connection.receiveControl().operation == .heartbeat(sequence: 42))
        bulk.releaseBulk(); try await transfer.value
        await #expect(throws: PairingFailure.oversized) { try await connection.sendBulk(Data(repeating: 1, count: 65_537)) }
        await #expect(throws: PairingFailure.oversized) { try await connection.sendBulk(Data()) }
        connection.close()
    }
    @Test @MainActor func authenticatedReadinessContextAndCorrelatedFullResponseCrossRealCodec() async throws {
        let (store, _) = try approved(); let dialer = ControllerFixtureDialer()
        let requestID = UUID()
        let context = ControlFrame(version: .init(major: 1, minor: 1), requestID: UUID(),
            operation: .readinessContext(.init(source: ReadinessFixture.source, requirements: ReadinessFixture.policy)))
        let request = ControlFrame(requestID: requestID, operation: .requestSnapshot(ReadinessFixture.source))
        dialer.controlBytes = try ControlFrameCodec.encode(context) + ControlFrameCodec.encode(request)
        let connection = ControllerConnection(store: store, dialer: dialer)
        let service = ReadinessService(collector: .init(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
            leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "permanent-controller-fixture"))),
            clock: FixedMonotonicClock(nanoseconds: 1), source: ReadinessFixture.source, saveBattery: { _ in })
        service.values = ReadinessFixture.values()
        service.onPublication = { try await connection.sendReadiness($0) }
        service.onSnapshotResponse = { try await connection.sendSnapshot($0) }
        try await connection.reconnect(address)
        let incoming = try await connection.receiveControl()
        try await service.handleControl(incoming)
        let requested = try await connection.receiveControl()
        try await service.handleControl(requested)
        let frames = dialer.first().frames()
        #expect(frames.count == 2 && frames.allSatisfy { $0.version == .init(major: 1, minor: 1) })
        var receiver = SignalboxCore.ReadinessReceiver(source: ReadinessFixture.source)
        receiver.expectSnapshotResponse(requestID: requestID)
        for (index, frame) in frames.enumerated() {
            guard case .readinessSnapshot(let snapshot) = frame.operation else { Issue.record("missing canonical report"); return }
            #expect(snapshot.report.requirements == ReadinessFixture.policy && snapshot.event.values == ReadinessFixture.values())
            let accepted = receiver.receive(snapshot, receivedAtNanoseconds: UInt64(index + 10))
            #expect(accepted)
            if index == 1 {
                #expect(snapshot.inReplyTo == requestID && snapshot.event.kind == .full)
                let duplicate = receiver.receive(snapshot, receivedAtNanoseconds: 999)
                #expect(!duplicate)
            }
        }
        let contact = receiver.contact(clock: FixedMonotonicClock(nanoseconds: 35_000_000_011), requirements: ReadinessFixture.policy)
        #expect(contact.requirementsMatch == .matched && contact.source.status == .stale)
        #expect(contact.source.values == ReadinessFixture.values())
        let foreign = SourceIdentity(machine: .init(installationID: UUID()), localSourceID: "foreign")
        await #expect(throws: PairingFailure.invalidCandidate) {
            try await service.handleControl(.init(version: .init(major: 1, minor: 1), requestID: UUID(), operation: .readinessContext(.init(source: foreign, requirements: ReadinessFixture.policy))))
        }
        try await service.handleControl(.init(version: .init(major: 1, minor: 1), requestID: UUID(), operation: .readinessContext(.init(source: ReadinessFixture.source, requirements: nil))))
        #expect(service.policy == nil)
        service.policy = ReadinessFixture.policy; await service.clearControllerContext(); #expect(service.policy == nil)
        await #expect(throws: PairingFailure.wrongOperation) { try await service.handleControl(.init(requestID: UUID(), operation: .drain)) }
        connection.close(); service.shutdown()
    }
    @Test @MainActor func revocationClearsTrustedContextEvenWhenSecurePersistenceFails() async throws {
        let (store, persistence) = try approved()
        let service = PairingService(store: store, dialer: ControllerFixtureDialer())
        var cleared = false
        service.onDisconnect = { cleared = true }
        persistence.failWrites = true
        _ = await service.perform("revoke", payload: Data())
        #expect(cleared)
        #expect(throws: TrustRejection.revoked) { try store.authorize(PairingFixture.peer) }
        service.shutdown()
    }
    @Test func invalidAddressesAndMissingOwnedIdentityFailClosed() async throws {
        for address in [ControllerAddress(host: "", port: 1), .init(host: "bad host", port: 1), .init(host: "localhost", port: 0)] {
            #expect(throws: PairingFailure.invalidCandidate) { try address.validate() }
        }
        await #expect(throws: PairingFailure.setupRequired) { try await NativeControllerDialer(identityLabel: "com.signalbox.worker.test.missing.\(UUID())").open(address, pin: nil) }
    }
    @Test(.mainThreadTurn) @MainActor func allPairingLocalesRenderAndExport() throws {
        let store = try PairingStore(persistence: MemoryPairingPersistence(), now: { 100 })
        _ = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 7, count: 64))
        for language in WorkerStrings.languages {
            for key in ["Compare both Macs", "Compare this code on both Macs before approving", "Codes match — approve controller", "Worker identity required", "Pairing failed", "Unpair controller", "Fixture — no real peer approval"] {
                #expect(!WorkerStrings.text(key, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(key, language) != key) }
            }
            let bytes = try NativePairingCapture.png(snapshot: store.snapshot(), language: language, dark: language == "ja")
            #expect(try #require(NSBitmapImageRep(data: bytes)).pixelsWide == 880)
        }
        for mode in ["approved", "pending", "unpaired", "error"] {
            let options = try WorkerOptions.parse(["--pairing-fixture", mode, "--capture", "/dev/null", "--state", "/dev/null"])
            try options.export()
        }
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--pairing-fixture", "real"]) }
    }
    @Test func nativeCertificatePinAndValidityBoundary() throws {
        let bundle = Bundle(for: PairingResourceBundle.self)
        let bytes = try Data(contentsOf: #require(bundle.url(forResource: "test-only", withExtension: "cer")))
        let certificate = try #require(SecCertificateCreateWithData(nil, bytes as CFData))
        var trust: SecTrust?
        #expect(SecTrustCreateWithCertificates([certificate] as CFArray, SecPolicyCreateBasicX509(), &trust) == errSecSuccess)
        let value = try #require(trust)
        let pin = try #require(NativeTLSStream.validate(value, pin: nil))
        #expect(NativeTLSStream.validate(value, pin: pin) == pin)
        #expect(NativeTLSStream.validate(value, pin: PairingFixture.peer.fingerprint) == nil)
        SecTrustSetVerifyDate(value, Date(timeIntervalSince1970: 0) as CFDate)
        #expect(NativeTLSStream.validate(value, pin: pin) == nil)
    }
}

private final class FixtureOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
    func finish(_ value: Result<T, Error>) { lock.lock(); let pending = continuation; continuation = nil; lock.unlock(); pending?.resume(with: value) }
}
private final class LoopbackTLSFixture: @unchecked Sendable {
    let listener: NWListener
    private let queue = DispatchQueue(label: "signalbox.fixture.loopback")
    private let lock = NSLock()
    private var connections: [NWConnection] = []
    init(identity: SecIdentity, expectedClient: PublicKeyFingerprint) throws {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, try #require(sec_identity_create(identity)))
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, completion in
            completion(NativeTLSStream.validate(sec_trust_copy_ref(trust).takeRetainedValue(), pin: expectedClient) != nil)
        }, queue)
        let parameters = NWParameters(tls: tls, tcp: .init())
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            self?.retain(connection)
            connection.start(queue: self?.queue ?? .global())
            connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { bytes, _, _, error in
                guard error == nil, let bytes else { connection.cancel(); return }
                connection.send(content: bytes, completion: .contentProcessed { _ in })
            }
        }
    }
    private func retain(_ connection: NWConnection) { lock.lock(); connections.append(connection); lock.unlock() }
    func start() async throws -> ControllerAddress {
        try await withCheckedThrowingContinuation { continuation in
            let once = FixtureOnce<ControllerAddress>(continuation)
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let port = self?.listener.port { once.finish(.success(.init(host: "127.0.0.1", port: port.rawValue))) }
                case .failed, .cancelled: once.finish(.failure(PairingFailure.unavailable))
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + 10) { once.finish(.failure(PairingFailure.unavailable)) }
            listener.start(queue: queue)
        }
    }
    func close() { listener.cancel(); lock.lock(); let values = connections; connections = []; lock.unlock(); values.forEach { $0.cancel() } }
    deinit { close() }
}
extension PairingTests {
    @Test func actualLoopbackMutualTLSUsesInMemoryFixtureIdentity() async throws {
        guard #available(macOS 15.0, *) else { return }
        let bundle = Bundle(for: PairingResourceBundle.self)
        let bytes = try Data(contentsOf: #require(bundle.url(forResource: "test-only", withExtension: "p12")))
        var items: CFArray?
        #expect(SecPKCS12Import(bytes as CFData, [kSecImportExportPassphrase as String: "fixture-only", kSecImportToMemoryOnly as String: true] as CFDictionary, &items) == errSecSuccess)
        let item = try #require((items as? [[String: Any]])?.first)
        let value = try #require(item[kSecImportItemIdentity as String])
        #expect(CFGetTypeID(value as CFTypeRef) == SecIdentityGetTypeID())
        let identity = value as! SecIdentity
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
        var trust: SecTrust?
        #expect(SecTrustCreateWithCertificates(try #require(certificate), SecPolicyCreateBasicX509(), &trust) == errSecSuccess)
        let validatedTrust = try #require(trust)
        let pin = try #require(NativeTLSStream.validate(validatedTrust, pin: nil))
        let fixture = try LoopbackTLSFixture(identity: identity, expectedClient: pin)
        defer { fixture.close() }
        let address = try await fixture.start()
        let connection = try await NativeTLSStream.connect(address: address, identity: identity, pin: pin)
        defer { connection.close() }
        #expect(try connection.fingerprint == pin)
        try await connection.write(Data([1, 2, 3, 4]))
        #expect(try await connection.read(4) == Data([1, 2, 3, 4]))
        await #expect(throws: PairingFailure.oversized) { try await connection.read(65_537) }
        await #expect(throws: PairingFailure.oversized) { try await connection.write(Data(repeating: 0, count: 65_541)) }
        await #expect(throws: PairingFailure.unavailable) {
            _ = try await NativeTLSStream.connect(address: address, identity: identity, pin: PairingFixture.peer.fingerprint)
        }
    }
    @Test func isolatedPerUserSecurePinRoundTripAndRevocation() throws {
        let account = "test-only-\(UUID().uuidString)"
        let persistence = KeychainPairingPersistence(account: account)
        #expect(try persistence.load() == .unpaired)
        defer {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.signalbox.worker.pairing", kSecAttrAccount as String: account]
            #expect(SecItemDelete(query as CFDictionary) == errSecSuccess)
        }
        let store = try PairingStore(persistence: persistence)
        let candidate = try store.propose(peer: PairingFixture.peer, binding: Data(repeating: 1, count: 64))
        try store.approve(token: candidate.token)
        try PairingStore(persistence: persistence).authorize(PairingFixture.peer)
        try store.revoke()
        #expect(try persistence.load() == .revoked)
    }
}

extension PairingTests {
    @Test @MainActor func nativeApprovalOwnerForwardsOnlyExplicitBoundedActions() async throws {
        let persistence = MemoryPairingPersistence()
        let store = try PairingStore(persistence: persistence)
        let service = PairingService(store: store, dialer: ControllerFixtureDialer())
        defer { service.shutdown() }
        func snapshot(_ bytes: Data) throws -> PairingSnapshot { try JSONDecoder().decode(PairingSnapshot.self, from: bytes) }
        let pending = try snapshot(await service.perform("begin", payload: JSONEncoder().encode(address)))
        #expect(pending.status == "Compare both Macs" && pending.controller == nil)
        let candidate = try #require(pending.candidate)
        let approved = try snapshot(await service.perform("approve", payload: JSONEncoder().encode(candidate.token)))
        #expect(approved.controller?.fingerprint == PairingFixture.peer.fingerprint)
        let revoked = try snapshot(await service.perform("revoke", payload: Data()))
        #expect(revoked.controller == nil && revoked.status == "Unpaired")
        let invalid = try snapshot(await service.perform("shell", payload: Data()))
        #expect(invalid.status == "Pairing failed")
        let large = try snapshot(await service.perform("begin", payload: Data(repeating: 0, count: 4097)))
        #expect(large.status == "Pairing failed")
        let expiredClock = PairingClock()
        let expiringStore = try PairingStore(persistence: MemoryPairingPersistence(), now: { expiredClock.now() })
        _ = try expiringStore.propose(peer: PairingFixture.peer, binding: Data(repeating: 1, count: 64))
        expiredClock.expire()
        #expect(expiringStore.snapshot().candidate == nil)
    }
}

extension PairingTests {
    @Test func theMainThreadTurnAdmitsOneHolderAtATime() async {
        let turn = MainThreadTurn()
        let count = TurnCount()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    await turn.take(); count.enter()
                    for _ in 0..<20 { await Task.yield() }
                    count.leave(); await turn.giveBack()
                }
            }
        }
        #expect(count.mostAtOnce == 1)
    }
    /// The service replies only after a main-actor hop and the client allows two seconds, so this
    /// holds the main-thread turn: no render test is queued ahead of its replies.
    @Test(.mainThreadTurn) @MainActor func actualAuthenticatedXPCForwardsFixturePairingAndExplicitApproval() async throws {
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let owner = PairingService(store: store, dialer: ControllerFixtureDialer())
        defer { owner.shutdown() }
        let supervisor = ServiceSupervisor(pairingAction: { action, payload in await owner.perform(action, payload: payload) }) {}
        let delegate = WorkerServiceListener(supervisor: supervisor)
        let listener = NSXPCListener.anonymous()
        listener.setConnectionCodeSigningRequirement(WorkerServiceIdentity.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate; listener.resume(); defer { listener.invalidate() }
        let client = XPCServiceTransport(serverIdentifier: WorkerServiceIdentity.client, timeout: 2) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
        defer { client.close() }
        let pending = try await client.pairing(action: "begin", payload: JSONEncoder().encode(address))
        let candidate = try #require(pending.candidate)
        #expect(pending.controller == nil)
        let approved = try await client.pairing(action: "approve", payload: JSONEncoder().encode(candidate.token))
        #expect(approved.controller?.fingerprint == PairingFixture.peer.fingerprint)
        let revoked = try await client.pairing(action: "revoke", payload: Data())
        #expect(revoked.controller == nil)
        withExtendedLifetime(delegate) {}
    }
}
