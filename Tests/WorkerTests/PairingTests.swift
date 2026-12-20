import AppKit
import CryptoKit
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
    /// The key this Mac presents in the fixture's handshakes.
    static let workerKey = try! PublicKeyFingerprint(sha256: String(repeating: "c", count: 64))
    private let lock = NSLock()
    let fingerprint = PairingFixture.peer.fingerprint
    let localFingerprint = ControllerFixtureStream.workerKey
    private var input = Data()
    private var closed = false
    private var bulk = false
    private var chunks: [Data] = []
    func bulkWrites() -> [Data] { lock.withLock { chunks } }
    private var sentFrames: [ControlFrame] = []
    private var introduction: Data?
    private var reveal: Data?
    func frames() -> [ControlFrame] { lock.lock(); defer { lock.unlock() }; return sentFrames }
    /// The introduction exactly as the Worker wrote it, count included.
    func sentHello() -> Data? { lock.lock(); defer { lock.unlock() }; return introduction }
    /// The nonce the Worker revealed on enrollment, once this controller had committed to its own.
    func sentReveal() -> Data? { lock.lock(); defer { lock.unlock() }; return reveal }
    var brokenHello = false
    var oversizedHello = false
    /// The nonce this controller commits to on enrollment.
    var controllerNonce = Data(repeating: 3, count: 32)
    /// A controller that, once it has seen the Worker's nonce, reveals a nonce of its own choosing instead.
    var steer: (@Sendable (Data) -> Data)?
    var controlBytes: Data?
    var heldBulk: CheckedContinuation<Void, Error>?
    var didHoldBulk = false
    private var beforeRead: (@Sendable () async throws -> Void)?
    /// A controller that keeps its lane open: a read past what was fed waits for more, or for
    /// `close`, as a live Studio's does, instead of ending the lane.
    var keepsOpen = false
    private var reader: (count: Int, continuation: CheckedContinuation<Data, Error>)?
    func feed(_ bytes: Data, pause: (@Sendable () async throws -> Void)? = nil) {
        lock.lock(); input.append(bytes); beforeRead = pause
        var waiting: (CheckedContinuation<Data, Error>, Data)?
        if let reader, input.count >= reader.count {
            waiting = (reader.continuation, Data(input.prefix(reader.count))); input.removeFirst(reader.count); self.reader = nil
        }
        lock.unlock()
        if let waiting { waiting.0.resume(returning: waiting.1) }
    }
    func read(_ count: Int) async throws -> Data {
        let pause = lock.withLock { defer { beforeRead = nil }; return beforeRead }
        try await pause?()
        guard keepsOpen else { return try take(count) }
        return try await withCheckedThrowingContinuation { continuation in
            lock.lock()
            if closed { lock.unlock(); continuation.resume(throwing: PairingFailure.closed); return }
            if input.count >= count {
                let value = Data(input.prefix(count)); input.removeFirst(count); lock.unlock()
                continuation.resume(returning: value); return
            }
            reader = (count, continuation); lock.unlock()
        }
    }
    private func take(_ count: Int) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        guard !closed, input.count >= count else { throw PairingFailure.closed }
        let value = Data(input.prefix(count)); input.removeFirst(count); return value
    }
    func write(_ data: Data) async throws {
        if bulk {
            lock.withLock { chunks.append(data) }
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
    private static func framed(_ payload: Data) -> Data {
        let count = UInt32(payload.count)
        return Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)]) + payload
    }
    private func hello(_ data: Data) throws {
        lock.lock(); defer { lock.unlock() }
        let hello = try JSONSerialization.jsonObject(with: Data(data.dropFirst(4))) as! [String: Any]
        if let revealed = hello["workerNonce"] as? String {
            // Enrollment's third message. An honest controller reveals what it committed to.
            let nonce = Data(base64Encoded: revealed)!
            reveal = nonce
            input = Self.framed(try JSONEncoder().encode(ControllerReveal(controllerNonce: steer?(nonce) ?? controllerNonce)))
            return
        }
        introduction = data
        let lane = hello["lane"] as! String
        let payload: Data
        if lane == "enrollment" {
            let commitment = Data(base64Encoded: hello["commitment"] as! String)!
            payload = try JSONEncoder().encode(ControllerCommitment(version: 1, controller: PairingFixture.peer.identity,
                workerCommitment: brokenHello ? Data() : commitment, controllerCommitment: PairingCode.commitment(controllerNonce)))
        } else {
            let nonce = Data(base64Encoded: hello["nonce"] as! String)!
            payload = try JSONEncoder().encode(ControllerHello(version: 1, controller: PairingFixture.peer.identity,
                workerNonce: brokenHello ? Data() : nonce, controllerNonce: Data(repeating: 3, count: 32)))
        }
        input = oversizedHello ? Data([0, 0, 32, 0]) : Self.framed(payload)
        if lane == "control" { input += try controlBytes ?? ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .heartbeat(sequence: 42))) }
        bulk = lane == "bulk"
    }
    func close() {
        lock.lock(); closed = true; let pending = heldBulk; heldBulk = nil
        let waiting = reader?.continuation; reader = nil; lock.unlock()
        pending?.resume(throwing: PairingFailure.closed)
        waiting?.resume(throwing: PairingFailure.closed)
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
    var keepsOpen = false
    var controllerNonce = Data(repeating: 3, count: 32)
    var steer: (@Sendable (Data) -> Data)?
    func open(_ address: ControllerAddress, pin: PublicKeyFingerprint?) async throws -> any ControllerByteStream {
        try address.validate(); return create(pin)
    }
    private func create(_ pin: PublicKeyFingerprint?) -> ControllerFixtureStream {
        lock.lock(); defer { lock.unlock() }
        let stream = ControllerFixtureStream(); stream.brokenHello = brokenHello; stream.oversizedHello = oversizedHello; stream.controlBytes = controlBytes; stream.keepsOpen = keepsOpen
        stream.controllerNonce = controllerNonce; stream.steer = steer
        streams.append(stream); pins.append(pin); return stream
    }
    func allPins() -> [PublicKeyFingerprint?] { lock.lock(); defer { lock.unlock() }; return pins }
    /// Every introduction written so far, in dialling order.
    func hellos() -> [Data] { lock.lock(); let all = streams; lock.unlock(); return all.compactMap { $0.sentHello() } }
    func first() -> ControllerFixtureStream { lock.lock(); defer { lock.unlock() }; return streams.first! }
    /// How many lanes have been dialled so far.
    var opened: Int { lock.lock(); defer { lock.unlock() }; return streams.count }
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
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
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
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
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
    @Test func aControllerThatChoosesItsNonceSecondCannotSteerTheCode() async throws {
        // B-05: before the fix the controller picked its nonce after reading the Worker's, so it could
        // search for one that made any code it liked. Now it must commit first; revealing any other nonce is refused.
        let store = try PairingStore(persistence: MemoryPairingPersistence()); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
        let target = "00000000"
        dialer.steer = { workerNonce in
            // What an impostor would do with the Worker's nonce in hand: try nonces until the code is its target.
            for counter in UInt32.min ... UInt32.max {
                let candidate = Data(SHA256.hash(data: withUnsafeBytes(of: counter.bigEndian) { Data($0) }))
                if PairingCode.code(workerNonce: workerNonce, controllerNonce: candidate, worker: ControllerFixtureStream.workerKey,
                                    controller: PairingFixture.peer.fingerprint).hasPrefix(String(target.prefix(2))) { return candidate }
            }
            return Data(repeating: 0, count: 32)
        }
        await #expect(throws: PairingFailure.invalidCandidate) { try await connection.begin(address) }
        #expect(store.snapshot().candidate == nil)
        // The Worker revealed its nonce only after the commitment arrived, and its introduction carried none.
        let sent = try SentHello(try #require(dialer.first().sentHello()))
        let revealed = try #require(dialer.first().sentReveal())
        #expect(sent.nonce == nil && sent.commitment == Data(SHA256.hash(data: revealed)))
        // A controller that reveals what it committed to gets a code; a different committed nonce, a different code.
        dialer.steer = nil
        try await connection.begin(address)
        let honest = try #require(store.snapshot().candidate)
        let workerNonce = try #require(dialer.last().sentReveal())
        #expect(honest.code == PairingCode.code(workerNonce: workerNonce, controllerNonce: Data(repeating: 3, count: 32),
                                                worker: ControllerFixtureStream.workerKey, controller: PairingFixture.peer.fingerprint))
        // A reveal of the wrong length is refused the same way.
        let short = try PairingStore(persistence: MemoryPairingPersistence())
        dialer.steer = { _ in Data(repeating: 3, count: 31) }
        await #expect(throws: PairingFailure.invalidCandidate) {
            try await ControllerConnection(store: short, dialer: dialer, worker: PairingFixture.worker).begin(address)
        }
        #expect(short.snapshot().candidate == nil)
    }
    @Test func theCodeCoversBothNoncesAndBothKeysInTheAgreedOrder() throws {
        // The same vector is pinned in signalbox-control's LinkListenerTests: both Macs must show the same eight characters.
        let worker = try PublicKeyFingerprint(sha256: String(repeating: "ab", count: 32))
        let controller = try PublicKeyFingerprint(sha256: String(repeating: "cd", count: 32))
        let one = Data(repeating: 1, count: 32), two = Data(repeating: 2, count: 32)
        let code = PairingCode.code(workerNonce: one, controllerNonce: two, worker: worker, controller: controller)
        #expect(code == "3313A4FE")
        #expect(PairingCode.commitment(one).base64EncodedString() == "cs1uhCLEB/ttCYaQ8RMLfe1+wvf14dML2dUh8BU2N5M=")
        // Each input changes it: the nonces, their order, and either key.
        let other = try PublicKeyFingerprint(sha256: String(repeating: "ef", count: 32))
        #expect(Set([code, PairingCode.code(workerNonce: two, controllerNonce: one, worker: worker, controller: controller),
                     PairingCode.code(workerNonce: one, controllerNonce: one, worker: worker, controller: controller),
                     PairingCode.code(workerNonce: one, controllerNonce: two, worker: other, controller: controller),
                     PairingCode.code(workerNonce: one, controllerNonce: two, worker: worker, controller: other),
                     PairingCode.code(workerNonce: one, controllerNonce: two, worker: controller, controller: worker)]).count == 6)
        // The store makes the same code from the binding the connection hands it.
        let store = try PairingStore(persistence: MemoryPairingPersistence())
        let peer = PresentedController(identity: PairingFixture.peer.identity, fingerprint: controller)
        #expect(try store.propose(peer: peer, binding: PairingCode.binding(workerNonce: one, controllerNonce: two, worker: worker)).code == code)
    }
    @Test func headerBoundsAndWrongOperationCloseConnection() async throws {
        for bytes in [Data([0, 1, 0, 1]), try ControlFrameCodec.encode(ControlFrame(requestID: UUID(), operation: .drain))] {
            let (store, _) = try approved(); let dialer = ControllerFixtureDialer(); dialer.controlBytes = bytes
            let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
            try await connection.reconnect(address)
            await #expect(throws: (any Error).self) { try await connection.receiveControl() }
            await #expect(throws: PairingFailure.closed) { try await connection.receiveControl() }
        }
    }
    @Test func boundedBulkCannotBlockControl() async throws {
        let (store, _) = try approved(); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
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
        let connection = ControllerConnection(store: store, dialer: dialer, worker: PairingFixture.worker)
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
        service.policy = ReadinessFixture.policy; await service.clearControllerContext().value; #expect(service.policy == nil)
        await #expect(throws: PairingFailure.wrongOperation) { try await service.handleControl(.init(requestID: UUID(), operation: .drain)) }
        connection.close(); service.shutdown()
    }
    @Test @MainActor func revocationClearsTrustedContextEvenWhenSecurePersistenceFails() async throws {
        let (store, persistence) = try approved()
        let service = PairingService(store: store, dialer: ControllerFixtureDialer(), worker: PairingFixture.worker, identity: PairingFixture.identity())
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
        // The same certificate with its own signature corrupted carries the same key and is refused (B-06).
        var corrupted = bytes; corrupted[corrupted.count - 1] ^= 1
        var tampered: SecTrust?
        #expect(SecTrustCreateWithCertificates([try #require(SecCertificateCreateWithData(nil, corrupted as CFData))] as CFArray, SecPolicyCreateBasicX509(), &tampered) == errSecSuccess)
        #expect(NativeTLSStream.validate(try #require(tampered), pin: nil) == nil)
        #expect(NativeTLSStream.validate(try #require(tampered), pin: pin) == nil)
    }
}

final class FixtureOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    init(_ continuation: CheckedContinuation<T, Error>) { self.continuation = continuation }
    func finish(_ value: Result<T, Error>) { lock.lock(); let pending = continuation; continuation = nil; lock.unlock(); pending?.resume(with: value) }
}
final class LoopbackTLSFixture: @unchecked Sendable {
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
        // Both ends use the one fixture identity here, so the key this Mac presented is the same one.
        #expect(try connection.localFingerprint == pin && NativeTLSStream.fingerprint(of: identity) == pin)
        try await connection.write(Data([1, 2, 3, 4]))
        #expect(try await connection.read(4) == Data([1, 2, 3, 4]))
        await #expect(throws: PairingFailure.oversized) { try await connection.read(ControlFrameCodec.maximumPayloadBytes + 1) }
        await #expect(throws: PairingFailure.oversized) { try await connection.write(Data(repeating: 0, count: ControlFrameCodec.maximumPayloadBytes + 5)) }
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
        let service = PairingService(store: store, dialer: ControllerFixtureDialer(), worker: PairingFixture.worker, identity: PairingFixture.identity())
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
        let owner = PairingService(store: store, dialer: ControllerFixtureDialer(), worker: PairingFixture.worker, identity: PairingFixture.identity())
        defer { owner.shutdown() }
        let supervisor = ServiceSupervisor(pairingAction: { action, payload in await owner.perform(action, payload: payload) }) {}
        let delegate = WorkerServiceListener(supervisor: supervisor, clientRequirement: RoutePeer.requirement(WorkerServiceIdentity.client))
        let listener = NSXPCListener.anonymous()
        listener.setConnectionCodeSigningRequirement(RoutePeer.requirement(WorkerServiceIdentity.client))
        listener.delegate = delegate; listener.resume(); defer { listener.invalidate() }
        let client = XPCServiceTransport(serverRequirement: RoutePeer.requirement(WorkerServiceIdentity.client), timeout: RoutePeer.timeout) { NSXPCConnection(listenerEndpoint: listener.endpoint) }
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

/// S-15: the introduction says who is calling, with the machine the readiness reports carry.
private struct SentHello {
    let fields: [String: Any]
    let worker: [String: Any]
    init(_ frame: Data) throws {
        let count = try ControlFrameCodec.payloadLength(header: Data(frame.prefix(4)))
        let payload = Data(frame.dropFirst(4))
        guard payload.count == count, let fields = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let worker = fields["worker"] as? [String: Any] else { throw PairingFailure.invalidCandidate }
        self.fields = fields; self.worker = worker
    }
    var lane: String? { fields["lane"] as? String }
    var nonce: Data? { (fields["nonce"] as? String).flatMap { Data(base64Encoded: $0) } }
    var commitment: Data? { (fields["commitment"] as? String).flatMap { Data(base64Encoded: $0) } }
    var installation: String? { (worker["machine"] as? [String: Any])?["installationID"] as? String }
    var instance: String? { worker["instanceID"] as? String }
}
extension PairingTests {
    private static let goldenWorker = WorkerIdentity(machine: .init(installationID: UUID(uuidString: "15C0FFEE-1515-4515-8515-151515151515")!),
                                                     instanceID: UUID(uuidString: "51515151-5151-4151-8151-515151515151")!)
    @Test @MainActor func theHelloOnEveryLaneNamesTheMachineItsReadinessReportsCarry() async throws {
        let stored = MemoryIdentityDefaults()
        let worker = ReadinessService.workerIdentity(defaults: stored)
        let store = try PairingStore(persistence: MemoryPairingPersistence()); let dialer = ControllerFixtureDialer()
        let connection = ControllerConnection(store: store, dialer: dialer, worker: worker)
        defer { connection.close() }
        try await connection.begin(address)
        let candidate = try #require(store.snapshot().candidate)
        try store.approve(token: candidate.token)
        try await connection.reconnect(address)
        let hellos = try dialer.hellos().map(SentHello.init)
        #expect(hellos.map(\.lane) == ["enrollment", "control", "bulk"])
        // The readiness service is given the same stored identity and nothing else.
        let readiness = ReadinessService(collector: .init(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
            leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "permanent-controller-fixture"))),
            clock: FixedMonotonicClock(nanoseconds: 1), defaults: stored, batteryAllowed: false, saveBattery: { _ in })
        defer { readiness.shutdown() }
        let publication = try JSONDecoder().decode(ReadinessPublication.self, from: await readiness.perform("snapshot", payload: Data()))
        for hello in hellos {
            #expect(hello.installation == publication.event.source.machine.installationID.uuidString)
            #expect(hello.instance == worker.instanceID.uuidString)
            #expect(Set(hello.worker.keys) == ["machine", "instanceID"] && hello.fields["version"] as? Int == 1)
        }
        // Enrollment carries a commitment and no nonce; the working lanes carry a nonce and no commitment.
        #expect(Set(hellos[0].fields.keys) == ["version", "lane", "commitment", "worker"] && hellos[0].commitment?.count == 32)
        for hello in hellos.dropFirst() { #expect(Set(hello.fields.keys) == ["version", "lane", "nonce", "worker"] && hello.nonce?.count == 32) }
        #expect(Set(hellos.dropFirst().compactMap(\.nonce)).count == 2)
        #expect(stored.writes == 2)
        // What the Studio builds against: the code both screens show, worked out here from the bytes on the wire.
        let workerNonce = try #require(dialer.first().sentReveal())
        #expect(Data(SHA256.hash(data: workerNonce)) == hellos[0].commitment)
        let digest = SHA256.hash(data: workerNonce + Data(repeating: 3, count: 32) + Data(ControllerFixtureStream.workerKey.sha256.utf8)
                                 + Data(PairingFixture.peer.fingerprint.sha256.utf8))
        #expect(candidate.code == digest.prefix(4).map { String(format: "%02X", $0) }.joined())
    }
    @Test func bothIdentifiersAreMadeOnceAndSurviveARestart() throws {
        let stored = MemoryIdentityDefaults()
        let first = ReadinessService.workerIdentity(defaults: stored)
        #expect(stored.writes == 2 && first.machine.installationID != first.instanceID)
        // A restart holds nothing in memory: the same store must give the same pair and write nothing.
        #expect(ReadinessService.workerIdentity(defaults: stored) == first)
        #expect(ReadinessService.installationSource(defaults: stored).machine == first.machine)
        #expect(stored.writes == 2)
        let other = ReadinessService.workerIdentity(defaults: MemoryIdentityDefaults())
        #expect(other.machine != first.machine && other.instanceID != first.instanceID)
        // A Mac installed before this slice keeps the identifier its readiness reports already use.
        let existing = UUID()
        let upgraded = MemoryIdentityDefaults(["com.signalbox.worker.installation-id": existing.uuidString])
        #expect(ReadinessService.workerIdentity(defaults: upgraded).machine.installationID == existing && upgraded.writes == 1)
        // An unreadable stored value is replaced once, then kept.
        let damaged = MemoryIdentityDefaults([IdentityKey.installation: "not-an-identifier", IdentityKey.instance: ""])
        let repaired = ReadinessService.workerIdentity(defaults: damaged)
        #expect(ReadinessService.workerIdentity(defaults: damaged) == repaired && damaged.writes == 2)
        // The same through real preferences, in a throwaway domain reopened as a restart would.
        let suite = "com.signalbox.worker.tests.identity.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let saved = ReadinessService.workerIdentity(defaults: preferences)
        let reopened = try #require(UserDefaults(suiteName: suite))
        #expect(ReadinessService.workerIdentity(defaults: reopened) == saved)
    }
    @Test func theHelloHasTheDocumentedShapeInGoldenBytesAndStaysSmall() throws {
        let nonce = Data([0xFB, 0xFF] + (0..<30).map { UInt8($0 * 7) })
        let golden = #"{"lane":"control","nonce":"+\/8ABw4VHCMqMTg\/Rk1UW2JpcHd+hYyTmqGor7a9xMs=","version":1,"worker":{"instanceID":"51515151-5151-4151-8151-515151515151","machine":{"installationID":"15C0FFEE-1515-4515-8515-151515151515"}}}"#
        let frame = try WorkerHello(lane: "control", nonce: nonce, worker: Self.goldenWorker).frame()
        #expect(String(decoding: frame.dropFirst(4), as: UTF8.self) == golden)
        #expect(Array(frame.prefix(4)) == [0, 0, 0, 218] && golden.utf8.count == 218)
        // Enrollment names the same Mac with a commitment to that nonce in its place (B-05).
        let enrollment = #"{"commitment":"baKyHFGnRFi\/FcpSPoREmTQOS45dre94mchTFN9Wajw=","lane":"enrollment","version":1,"worker":{"instanceID":"51515151-5151-4151-8151-515151515151","machine":{"installationID":"15C0FFEE-1515-4515-8515-151515151515"}}}"#
        let committed = try WorkerHello(enrollment: PairingCode.commitment(nonce), worker: Self.goldenWorker).frame()
        #expect(String(decoding: committed.dropFirst(4), as: UTF8.self) == enrollment)
        #expect(Array(committed.prefix(4)) == [0, 0, 0, 225] && enrollment.utf8.count == 225)
        #expect(String(decoding: try WorkerHello.frame(WorkerReveal(workerNonce: nonce)).dropFirst(4), as: UTF8.self)
                == #"{"workerNonce":"+\/8ABw4VHCMqMTg\/Rk1UW2JpcHd+hYyTmqGor7a9xMs="}"#)
        // This Mac's own name, read locally. Not `ProcessInfo.hostName`: that resolves the name through DNS, which
        // took 35 s on GitHub's runner, and every test started beside this one finished only when it did.
        var name = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        #expect(gethostname(&name, name.count - 1) == 0)
        let hostName = String(cString: name)
        #expect(!hostName.isEmpty)
        for lane in PairingFixture.lanes {
            let hello = lane == "enrollment" ? WorkerHello(enrollment: PairingCode.commitment(nonce), worker: Self.goldenWorker)
                                             : WorkerHello(lane: lane, nonce: nonce, worker: Self.goldenWorker)
            let payload = try hello.frame().dropFirst(4)
            #expect(payload.count <= 4096 && WorkerHello.maximumBytes == 4096)
            // No hostname travels: the machine is named only by its installation identifier.
            #expect(!String(decoding: payload, as: UTF8.self).localizedCaseInsensitiveContains(hostName))
        }
        #expect(throws: PairingFailure.oversized) {
            _ = try WorkerHello(lane: String(repeating: "x", count: 4096), nonce: nonce, worker: Self.goldenWorker).frame()
        }
    }
    @Test @MainActor func theMenuNameIsTheFirstEightCharactersOfTheHelloIdentifierInEveryState() async throws {
        let worker = ReadinessService.workerIdentity(defaults: MemoryIdentityDefaults())
        let dialer = ControllerFixtureDialer()
        let service = PairingService(store: try PairingStore(persistence: MemoryPairingPersistence()), dialer: dialer, worker: worker, identity: PairingFixture.identity())
        defer { service.shutdown() }
        func snapshot(_ bytes: Data) throws -> PairingSnapshot { try JSONDecoder().decode(PairingSnapshot.self, from: bytes) }
        let unpaired = try snapshot(await service.perform("snapshot", payload: Data()))
        let pending = try snapshot(await service.perform("begin", payload: JSONEncoder().encode(address)))
        let candidate = try #require(pending.candidate)
        let approved = try snapshot(await service.perform("approve", payload: JSONEncoder().encode(candidate.token)))
        let revoked = try snapshot(await service.perform("revoke", payload: Data()))
        let refused = try snapshot(await service.perform("shell", payload: Data()))
        #expect(unpaired.status == "Unpaired" && pending.candidate != nil && approved.controller != nil && revoked.controller == nil && refused.status == "Pairing failed")
        let first = try #require(dialer.hellos().first)
        let identifier = try #require(SentHello(first).installation)
        let expected = String(identifier.lowercased().prefix(8))
        #expect(expected.count == 8 && worker.name == expected)
        for state in [unpaired, pending, approved, revoked, refused] { #expect(state.workerName == expected) }
    }
    @Test func thePairingFixtureExportNamesOneMachineThreeWays() throws {
        for mode in PairingFixture.modes {
            let record = try PairingFixture.record(mode: mode)
            let machine = record.readinessSource.machine.installationID.uuidString
            #expect(record.hello.map(\.lane) == PairingFixture.lanes && record.worker.machine == record.readinessSource.machine)
            for hello in record.hello {
                let fields = try #require(JSONSerialization.jsonObject(with: Data(hello.payload.utf8)) as? [String: Any])
                let named = try #require(fields["worker"] as? [String: Any])
                #expect((named["machine"] as? [String: Any])?["installationID"] as? String == machine)
                #expect(named["instanceID"] as? String == record.worker.instanceID.uuidString)
                #expect(hello.bytes == hello.payload.utf8.count && hello.bytes <= WorkerHello.maximumBytes)
            }
            #expect(record.snapshot.workerName == String(machine.lowercased().prefix(8)))
            let exported = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
            #expect((exported["snapshot"] as? [String: Any])?["workerName"] as? String == "15c0ffee")
            #expect((exported["hello"] as? [Any])?.count == 3 && exported["readinessSource"] != nil)
            switch mode {
            case "approved": #expect(record.snapshot.controller != nil)
            case "pending": #expect(record.snapshot.candidate != nil)
            case "unpaired": #expect(record.snapshot.status == "Unpaired" && record.snapshot.controller == nil)
            case "identity": #expect(record.snapshot.status == "Unpaired" && record.snapshot.identityFingerprint != nil)
            default: #expect(record.snapshot.status == "Worker identity required")
            }
        }
        #expect(PairingFixture.worker == Self.goldenWorker)
        #expect(throws: PairingFailure.wrongOperation) { _ = try PairingFixture.record(mode: "real") }
    }
    @Test(.mainThreadTurn) @MainActor func theNameLabelIsTranslatedAndTheMenuRendersIt() throws {
        var named = PairingSnapshot(status: "Unpaired"); named.workerName = "15c0ffee"
        let unnamed = PairingSnapshot(status: "Unpaired")
        for language in WorkerStrings.languages {
            let label = WorkerStrings.text("This Mac's name", language)
            #expect(!label.isEmpty)
            if language != "en" { #expect(label != "This Mac's name") }
            #expect(PairingView.nameLine(named, language: language) == label + ": 15c0ffee")
            #expect(PairingView.nameLine(unnamed, language: language) == nil)
            // The line is really drawn: the same menu is taller with a name than without one.
            let with = try #require(NSBitmapImageRep(data: NativePairingCapture.png(snapshot: named, language: language, dark: language == "ja")))
            let without = try #require(NSBitmapImageRep(data: NativePairingCapture.png(snapshot: unnamed, language: language, dark: language == "ja")))
            #expect(with.pixelsHigh > without.pixelsHigh)
        }
        // A service from before this slice sends no name; the menu still reads its reply.
        #expect(try JSONDecoder().decode(PairingSnapshot.self, from: Data(#"{"status":"Unpaired"}"#.utf8)).workerName == nil)
        // The export a person inspects carries the name, the introductions and the readiness source.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-worker-pairing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = folder.appendingPathComponent("pending.json")
        try WorkerOptions.parse(["--pairing-fixture", "pending", "--capture", folder.appendingPathComponent("pending.png").path, "--state", state.path]).export()
        let record = try JSONDecoder().decode(PairingFixtureRecord.self, from: Data(contentsOf: state))
        #expect(record.snapshot.workerName == "15c0ffee" && record.snapshot.candidate != nil && record.hello.count == 3)
        #expect(record.readinessSource.machine == record.worker.machine)
    }
    @Test func theLocalNetworkUsageTextIsInTheAppItsHelperAndEveryLanguage() throws {
        let english = try #require(Bundle.main.infoDictionary?["NSLocalNetworkUsageDescription"] as? String)
        #expect(!english.isEmpty)
        for language in WorkerStrings.languages {
            let bundle = try #require(Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)))
            let text = bundle.localizedString(forKey: "NSLocalNetworkUsageDescription", value: "", table: "InfoPlist")
            #expect(!text.isEmpty && (language == "en") == (text == english))
        }
        // The service is the process that dials, and it is a bare tool with its Info.plist inside the binary.
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/HelperTools/SignalboxWorkerService")
        let binary = try Data(contentsOf: helper)
        #expect(binary.range(of: Data("NSLocalNetworkUsageDescription".utf8)) != nil)
    }
}
