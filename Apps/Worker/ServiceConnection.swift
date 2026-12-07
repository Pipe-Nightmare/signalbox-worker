import Foundation
import ServiceManagement
import SwiftUI

enum ServiceRegistration: String, Codable, CaseIterable {
    case missing, approvalRequired, enabled, unavailable
    var label: String {
        switch self {
        case .missing: "Service not installed"
        case .approvalRequired: "Service approval required"
        case .enabled: "Connecting to service"
        case .unavailable: "Service configuration unavailable"
        }
    }
}
@MainActor protocol ServiceRegistering {
    var status: ServiceRegistration { get }
    func register() throws
    func unregister() async throws
}
@MainActor struct SystemServiceRegistration: ServiceRegistering {
    private var service: SMAppService { .agent(plistName: WorkerServiceIdentity.plist) }
    var status: ServiceRegistration {
        switch service.status {
        case .notRegistered: .missing
        case .requiresApproval: .approvalRequired
        case .enabled: .enabled
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }
    func register() throws { try service.register() }
    func unregister() async throws { try await service.unregister() }
}
protocol ServiceTransport: AnyObject {
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot
    func snapshot() async throws -> ServiceSessionSnapshot
    func stopIfIdle() async throws -> Bool
    func close()
}

extension ServiceTransport {
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot { throw XPCServiceTransport.Failure.unavailable }
}

/// Completes once across a reply, invalidation, error and timeout; never blocks a cooperative thread.
private final class ServiceReply<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Error>?
    init(_ continuation: CheckedContinuation<Value, Error>) { self.continuation = continuation }
    func finish(_ result: Result<Value, Error>) {
        lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
        pending?.resume(with: result)
    }
}
final class XPCServiceTransport: ServiceTransport {
    enum Failure: Error { case unavailable, invalidReply }
    private var connection: NSXPCConnection?
    private let makeConnection: () -> NSXPCConnection
    private let serverIdentifier: String
    private let timeout: TimeInterval
    init(serverIdentifier: String = WorkerServiceIdentity.helper, timeout: TimeInterval = 5,
         makeConnection: @escaping () -> NSXPCConnection = { NSXPCConnection(machServiceName: WorkerServiceIdentity.helper) }) {
        self.makeConnection = makeConnection; self.serverIdentifier = serverIdentifier; self.timeout = timeout
    }
    private func connect() -> NSXPCConnection {
        if let connection { return connection }
        let value = makeConnection()
        value.remoteObjectInterface = NSXPCInterface(with: WorkerServiceRPC.self)
        value.setCodeSigningRequirement(WorkerServiceIdentity.requirement(serverIdentifier))
        value.resume(); connection = value
        return value
    }
    private func request<Value>(_ operation: @escaping (any WorkerServiceRPC, ServiceReply<Value>) -> Void) async throws -> Value {
        let connection = connect()
        return try await withCheckedThrowingContinuation { continuation in
            let reply = ServiceReply(continuation)
            let timeoutWork = DispatchWorkItem { reply.finish(.failure(Failure.unavailable)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timeoutWork)
            connection.invalidationHandler = { reply.finish(.failure(Failure.unavailable)); timeoutWork.cancel() }
            connection.interruptionHandler = { reply.finish(.failure(Failure.unavailable)); timeoutWork.cancel() }
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                reply.finish(.failure(error)); timeoutWork.cancel()
            }) as? any WorkerServiceRPC else { reply.finish(.failure(Failure.unavailable)); return }
            operation(proxy, reply)
        }
    }
    func snapshot() async throws -> ServiceSessionSnapshot {
        try await request { proxy, reply in
            proxy.snapshot { data in reply.finish(Result { try JSONDecoder().decode(ServiceSessionSnapshot.self, from: data) }) }
        }
    }
    func stopIfIdle() async throws -> Bool {
        try await request { proxy, reply in proxy.stopIfIdle { reply.finish(.success($0)) } }
    }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot {
        try await request { proxy, reply in
            proxy.pairing(action: action, payload: payload) { data in
                reply.finish(Result { try JSONDecoder().decode(PairingSnapshot.self, from: data) })
            }
        }
    }
    func close() { connection?.invalidate(); connection = nil }
    deinit { connection?.invalidate() }
}

@MainActor final class ServiceConnection: ObservableObject {
    @Published private(set) var registration: ServiceRegistration = .missing
    @Published private(set) var session: ServiceSessionSnapshot?
    @Published private(set) var pairing = PairingSnapshot(status: "Unpaired")
    @Published private(set) var issue: String?
    private let registrar: any ServiceRegistering
    private let transport: any ServiceTransport
    convenience init() { self.init(registrar: SystemServiceRegistration(), transport: XPCServiceTransport()) }
    init(registrar: any ServiceRegistering, transport: any ServiceTransport) {
        self.registrar = registrar; self.transport = transport
    }
    var label: String { issue ?? (session == nil ? registration.label : "Service connected") }
    func refresh() async {
        registration = registrar.status; issue = nil
        guard registration == .enabled else { disconnect(); return }
        do {
            let value = try await transport.snapshot()
            // Consent may have been revoked during an in-flight reply.
            registration = registrar.status
            guard registration == .enabled else { disconnect(); return }
            session = value
            if let snapshot = try? await transport.pairing(action: "snapshot", payload: Data()) { pairing = snapshot }
        } catch {
            disconnect(); registration = registrar.status
            if registration == .enabled { issue = "Service connection unavailable" }
        }
    }
    func install() async {
        do { try registrar.register(); await refresh() }
        catch { registration = registrar.status; issue = "Service registration failed"; disconnect() }
    }
    func stop() async {
        guard registrar.status == .enabled else { await refresh(); return }
        do {
            guard try await transport.stopIfIdle() else { issue = "Active work prevents stopping"; return }
            try await registrar.unregister(); disconnect(); registration = registrar.status; issue = nil
        } catch { disconnect(); registration = registrar.status; issue = "Service stop failed" }
    }
    func pair(_ action: String, payload: Data = Data()) async {
        do { pairing = try await transport.pairing(action: action, payload: payload) }
        catch { pairing = .init(status: "Pairing failed") }
    }
    func disconnect() { transport.close(); session = nil; pairing = .init(status: "Unpaired") }
}

struct WorkerServiceMenu: View {
    @ObservedObject var connection: ServiceConnection
    var language: String
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image("SignalboxLogo").resizable().scaledToFit()
                    .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                Text(text("Signalbox Worker")).font(.headline)
            }
            Text(text(connection.label)).accessibilityLabel(text(connection.label))
            if connection.session != nil {
                PairingView(snapshot: connection.pairing, language: language,
                    begin: { address in Task { await connection.pair("begin", payload: (try? JSONEncoder().encode(address)) ?? Data()) } },
                    approve: { token in Task { await connection.pair("approve", payload: (try? JSONEncoder().encode(token)) ?? Data()) } },
                    revoke: { Task { await connection.pair("revoke") } })
            } else { Label(text("Unpaired"), systemImage: "link.badge.plus") }
            Label(text("Execution disabled"), systemImage: "hand.raised")
            if let session = connection.session {
                Text(session.sessionID.uuidString).font(.caption.monospaced()).textSelection(.enabled)
                    .accessibilityLabel(text("Service session") + ": " + session.sessionID.uuidString)
            }
            if connection.registration == .missing || connection.registration == .unavailable {
                Button(text("Install service")) { Task { await connection.install() } }
            }
            Button(text("Refresh service")) { Task { await connection.refresh() } }
            if connection.session != nil {
                Button(text("Stop idle service")) { Task { await connection.stop() } }
            }
            Text(text("Quitting closes only this menu")).font(.caption)
        }.padding(20).frame(width: 440, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .task {
                while !Task.isCancelled {
                    await connection.refresh()
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }
}
