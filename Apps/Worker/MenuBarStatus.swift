import SwiftUI
import SignalboxCore

/// The bar shares the open menu's precedence. A free place alone promises no execution.
enum MenuBarStatus: String, Codable, CaseIterable {
    case ready = "Ready", busy = "Busy", paused = "Paused", unavailable = "Unavailable"

    static func derive(_ status: MenuStatus, contact: NativeReadinessContact?) -> Self {
        guard let contact, let report = contact.report else { return .unavailable }
        switch status {
        case .working: return .busy
        case .cannotTakeWork where report.blockers.contains(.paused): return .paused
        // Ready needs positive evidence: enabled execution, a current observation with both ages, and eligibility.
        case .eligible where contact.executionEnabled && MenuStatus.current(contact) && report.eligible:
            return .ready
        default: return .unavailable
        }
    }

    @MainActor static func of(_ connection: ServiceConnection, simulateEnabled: Bool = false) -> Self {
        MenuBarReading.of(connection, simulateEnabled: simulateEnabled).status
    }

    var symbol: String {
        switch self {
        case .ready: "checkmark.circle"
        case .busy: "lock.fill"
        case .paused: "pause.fill"
        case .unavailable: "exclamationmark.triangle"
        }
    }

    func spoken(_ language: String) -> String {
        WorkerStrings.text("Signalbox Worker", language) + " — " + WorkerStrings.text(rawValue, language)
    }

    @MainActor func icon(_ language: String) -> some View {
        Image(systemName: symbol).accessibilityLabel(Text(verbatim: spoken(language)))
    }
}

/// The menu bar as one reading of the same local evidence as the open menu (S-48): one of four symbols, and a spoken
/// label that adds what the menu says beside it. Active work is Busy; a pause or drain is said separately, with what a
/// pending stop still waits for. Nothing here is a queue position, an estimate or a wait the service did not report.
struct MenuBarReading: Equatable {
    let status: MenuBarStatus
    /// Catalogue keys said after the status, in order.
    let details: [String]

    @MainActor static func of(_ connection: ServiceConnection, simulateEnabled: Bool = false) -> MenuBarReading {
        var contact = connection.readiness
        if simulateEnabled { contact?.executionEnabled = true }
        return of(state: MenuStatus.of(connection), session: connection.session, contact: contact)
    }

    static func of(state: MenuStatus, session: ServiceSessionSnapshot?, contact: NativeReadinessContact?) -> MenuBarReading {
        let mode = session?.mode
        // What a pause or drain still waits for, only as the service reported it.
        let waiting = mode == .draining ? (session?.holds ?? []).map(\.label) : []
        let phase = mode.map { [$0.label] } ?? []
        // A Mac awaiting its first job requirements is never Ready (S-54): it keeps the symbol of a connected idle Mac
        // that may not run work, as an eligible one without permission does, and says the menu's own status beside it.
        if state == .awaitingWork { return .init(status: .unavailable, details: [state.key]) }
        // Out of contact, setup, a service problem and nothing confirmed are the menu's status alone, as there; a service
        // whose recovery could not start adds that it did not, the menu's first line under the status (B-37).
        guard [.working, .eligible, .cannotTakeWork].contains(state) else {
            let recovery = state == .serviceProblem && session?.recoveryProblem != nil ? [RecoveryProblem.titleKey] : []
            return .init(status: .unavailable, details: [state.key] + recovery)
        }
        if mode == .stopped { return .init(status: .unavailable, details: phase) }
        if state == .working { return .init(status: .busy, details: mode == .paused || mode == .draining ? phase + waiting : []) }
        if mode == .paused || mode == .draining {
            return .init(status: .paused, details: mode == .draining ? phase + waiting : [])
        }
        // A sampled paused blocker may lag a signed Resume reply.
        if mode == .accepting, state == .cannotTakeWork, contact?.report?.blockers.contains(.paused) == true {
            return .init(status: .unavailable, details: [state.key])
        }
        let status = MenuBarStatus.derive(state, contact: contact)
        switch status {
        case .ready, .busy, .paused: return .init(status: status, details: [])
        case .unavailable:
            // The menu's own status, or for an eligible Mac what the admission line says of permission.
            if state == .eligible, let words = AdmissionReading.of(session: session, contact: contact).flatMap(Self.permissionKey) {
                return .init(status: status, details: [words])
            }
            return .init(status: status, details: [state.key])
        }
    }
    private static func permissionKey(_ reading: AdmissionReading) -> String? {
        switch reading {
        case .taking(let permission), .permission(let permission): permission.key
        default: nil
        }
    }

    func spoken(_ language: String) -> String {
        ([status.spoken(language)] + details.map { WorkerStrings.text($0, language) }).joined(separator: " · ")
    }

    @MainActor func icon(_ language: String) -> some View {
        Image(systemName: status.symbol).accessibilityLabel(Text(verbatim: spoken(language)))
    }
}
