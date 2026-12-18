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
    /// Whether a person at this Mac, or its owner, can do something to clear `blocker`. The others clear on their own,
    /// or when something this Mac cannot change is sent or read (S-50). Exhaustive, as `remedy` is.
    static func actionable(_ blocker: ReadinessBlocker) -> Bool {
        switch blocker {
        case .environmentMismatch, .toolsUnavailable, .storageLow, .leaseUnavailable, .externalPowerRequired, .sleeping,
             .executionUserUnavailable, .paused, .draining: true
        case .requirementsUnknown, .capabilitiesUnavailable, .runtimeInventoryIncomplete, .storageUnavailable, .capacityOccupied,
             .pressure, .pressureUnknown, .powerUnknown, .presenceUnknown: false
        }
    }
    /// The blockers as a blocked menu shows them (S-50): one leading remedy, then the rest, counted. The lead is the
    /// first blocker with an action in this app, else the first a person can clear, else the first other cause. A held
    /// simulator is normal occupancy, never a repair: it never leads, and alone it leads nothing.
    struct Reading: Equatable {
        let lead: ReadinessBlocker?
        let rest: [ReadinessBlocker]
        /// Only the held simulator: the place is in use, which is not a reason to repair anything.
        var occupancyOnly: Bool { lead == nil && !rest.isEmpty }
    }
    static func reading(_ blockers: [ReadinessBlocker]) -> Reading {
        func rank(_ blocker: ReadinessBlocker) -> Int {
            blocker == .capacityOccupied ? -1 : action(blocker) != nil ? 2 : actionable(blocker) ? 1 : 0
        }
        guard let top = blockers.map(rank).max(), top >= 0, let lead = blockers.first(where: { rank($0) == top }) else {
            return .init(lead: nil, rest: blockers)
        }
        var rest = blockers; rest.remove(at: rest.firstIndex(of: lead)!)
        return .init(lead: lead, rest: rest)
    }
    /// The disclosure under the leading remedy: 2 more issues, in the language's own plural. Nil with nothing more.
    static func more(_ count: Int, _ language: String) -> String? {
        count > 0 ? AttemptDetailView.count("%lld more issues", count, language) : nil
    }
}
