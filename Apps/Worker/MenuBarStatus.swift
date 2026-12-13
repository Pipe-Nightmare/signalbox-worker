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
        case .eligible where contact.executionEnabled && contact.controllerAgeNanoseconds != nil && report.eligible:
            return .ready
        default: return .unavailable
        }
    }

    @MainActor static func of(_ connection: ServiceConnection, simulateEnabled: Bool = false) -> Self {
        var contact = connection.readiness
        if simulateEnabled { contact?.executionEnabled = true }
        let state = MenuStatus.of(connection)
        if state == .working || state == .eligible || state == .cannotTakeWork {
            if connection.session?.mode == .stopped { return .unavailable }
            if connection.session?.mode == .paused || connection.session?.mode == .draining { return .paused }
            if let work = connection.session?.work, work.stage != .result { return .busy }
            // A sampled paused blocker may lag a signed Resume reply.
            if connection.session?.mode == .accepting && state == .cannotTakeWork { return .unavailable }
        }
        return derive(state, contact: contact)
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
