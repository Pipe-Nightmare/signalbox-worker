import SignalboxCore

/// What would clear each reason this Mac cannot take work (S-21): one sentence per blocker, and only what is true.
/// The switch is exhaustive, so a blocker Core adds does not build until it is given its sentence here.
enum BlockerAdvice {
    /// The one thing a blocker may offer in the menu. Only the power blocker has one, and it is the menu's existing
    /// battery preference; no other blocker can be cleared from this app.
    enum Action: Equatable {
        case allowBattery
        var key: String { "Allow work on battery" }
    }
    /// The catalogue key of the sentence saying what would clear `blocker`.
    static func remedy(_ blocker: ReadinessBlocker) -> String {
        switch blocker {
        case .requirementsUnknown: "Clears when the paired Studio sends the environment its work needs."
        case .environmentMismatch: "Clears when this Mac's Xcode, SDK, simulator runtime and verifier match what the Studio requires."
        case .capabilitiesUnavailable: "Clears when this Mac's Xcode, verifier and build storage can be read."
        case .runtimeInventoryIncomplete: "Clears when every simulator runtime installed on this Mac can be read."
        case .toolsUnavailable: "Clears when Xcode's test tools and the verifier are installed and can be read."
        case .storageUnavailable: "Clears when the build storage on this Mac can be read."
        case .storageLow: "Clears when the build storage has the free space the Studio requires."
        // The lease may be unread (an unpinned script, say) or this Mac not enrolled. Enrolment is F-02's remaining work:
        // no documented step enrols a Mac, so the app offers none.
        case .leaseUnavailable: "Clears when the lease service can be read and this Mac is enrolled with it; its owner enrols it from the installed app's command line."
        case .capacityOccupied: "The simulator is in use; this clears when that work gives it back."
        case .pressure: "Clears when memory pressure on this Mac returns to normal."
        case .pressureUnknown: "Clears when this Mac's memory pressure can be read."
        case .externalPowerRequired: "Clears when this Mac is on external power, or when work on battery is allowed."
        case .powerUnknown: "Clears when this Mac's power source can be read."
        case .sleeping: "Clears when this Mac is awake."
        case .presenceUnknown: "Clears when this Mac can tell whether its user is logged in."
        case .executionUserUnavailable: "Clears when the user this service runs for is logged in at this Mac."
        case .paused: "New work was paused from this Mac; it clears when work is resumed there."
        case .draining: "This Mac asked the service to stop after its current work; only a resume clears it."
        }
    }
    /// The action shown beside `blocker`, if it has one.
    static func action(_ blocker: ReadinessBlocker) -> Action? { blocker == .externalPowerRequired ? .allowBattery : nil }
    /// The one line a blocked menu shows: Can't take work, with its count of issues when there are any.
    static func summary(_ blockers: [ReadinessBlocker], _ language: String) -> String {
        let words = WorkerStrings.text("Can't take work", language)
        return blockers.isEmpty ? words : words + " · " + AttemptDetailView.count("%lld issues", blockers.count, language)
    }
}
