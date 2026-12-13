import SwiftUI
import SignalboxCore

// The one status the real menu opens on, beside this Mac's name (S-18, F-09). Greg's review of the real menu on
// 2026-12-09 found every field at one weight and the setup problem said three times; the menu now leads with one
// word and one symbol for what this Mac is doing, and the lines under it give the detail.

/// What this Mac is doing, in one word. The first that matches wins, in the order the cases are declared. There
/// is no "Ready": execution is disabled in this build, and the menu says so under the status.
enum MenuStatus: String, CaseIterable, Codable, Sendable {
    case serviceProblem, setup, outOfContact, working, cannotTakeWork, eligible, unconfirmed

    /// Contact older than this is stale, for the source and the controller alike, as `ReadinessView` draws it.
    static let staleAfterNanoseconds: UInt64 = 30_000_000_000

    static func derive(registration: ServiceRegistration, issue: String?, session: ServiceSessionSnapshot?,
                       pairing: PairingSnapshot, readiness: NativeReadinessContact?) -> MenuStatus {
        // A configuration the app cannot find is a problem; a service still to install or allow is setup step 1 (S-19).
        if registration == .unavailable || issue != nil { return .serviceProblem }
        if registration != .enabled { return .setup }
        // A service that has not answered yet says nothing about pairing: the menu's pairing is the placeholder it
        // keeps while disconnected, so this is never taken for Setup.
        guard session != nil else { return .unconfirmed }
        if pairing.identityFingerprint == nil || pairing.controller == nil { return .setup }
        guard let readiness else { return .unconfirmed }
        if outOfContact(readiness) { return .outOfContact }
        guard let report = readiness.report else { return .unconfirmed }
        if report.lease == .occupied { return .working }
        // An occupied place always raises `capacityOccupied`; that is Working, not a reason work cannot be taken.
        if report.blockers.contains(where: { $0 != .capacityOccupied }) { return .cannotTakeWork }
        // Eligible is a claim that the place is free now, so it needs a current observation to stand on.
        let current = !readiness.source.snapshotRequired && (readiness.source.status == .current || readiness.source.status == .empty)
        if report.lease == .available && current { return .eligible }
        return .unconfirmed
    }
    /// The status of the menu's own connection, as it stands.
    @MainActor static func of(_ connection: ServiceConnection) -> MenuStatus {
        let base = derive(registration: connection.registration, issue: connection.issue, session: connection.session,
               pairing: connection.pairing, readiness: connection.readiness)
        if base == .eligible, let mode = connection.session?.mode, mode != .accepting { return .cannotTakeWork }
        return base
    }
    /// Contact is stale or lost on either side: the observation this Mac reports, or its last word from the Studio.
    /// Contact nobody has heard of is unknown, not stale.
    static func outOfContact(_ contact: NativeReadinessContact) -> Bool {
        contact.source.status == .stale || contact.source.status == .unavailable
            || (contact.controllerAgeNanoseconds ?? 0) >= staleAfterNanoseconds
    }

    /// The catalogue key of the word.
    var key: String {
        switch self {
        case .serviceProblem: "Service problem"
        case .setup: "Setup"
        case .outOfContact: "Out of contact"
        case .working: "Working"
        case .cannotTakeWork: "Can't take work"
        case .eligible: "Eligible"
        case .unconfirmed: "Unconfirmed"
        }
    }
    /// The symbol beside the word, a different one for each status, so the colour never carries it alone. The
    /// three that describe the simulator place use the place's own: a closed lock, an open one, a question mark.
    var symbol: String {
        switch self {
        case .serviceProblem: "exclamationmark.triangle"
        case .setup: "wrench.and.screwdriver"
        case .outOfContact: "antenna.radiowaves.left.and.right.slash"
        case .working: AdmissionView.symbol(.admitted)
        case .cannotTakeWork: "exclamationmark.octagon"
        case .eligible: AdmissionView.symbol(.released)
        case .unconfirmed: AdmissionView.symbol(.unknown)
        }
    }
    /// The three statuses that are a state of the one simulator place, drawn as that place is: held, free or one
    /// nothing confirms. The others are not about the place and draw no mark.
    var place: LeasePresentation? {
        switch self {
        case .working: .occupied
        case .eligible: .available
        case .unconfirmed: .unknown
        case .serviceProblem, .setup, .outOfContact, .cannotTakeWork: nil
        }
    }
}

/// The top of the real menu: this Mac's name beside its one status, and under them the caption that says this
/// build runs nothing. Before the service has said the name, the app's own name stands in for it.
struct MenuStatusHeader: View {
    let status: MenuStatus
    /// The menu's pairing, which carries the eight characters the Studio shows for this Mac once the service has
    /// said them.
    let pairing: PairingSnapshot
    var language = "en"
    /// The age of a current contact, Last heard 0 s ago, kept as help on the status (S-23); nil when contact is late
    /// or lost, which the menu says in a line of its own, or when nothing has been heard.
    var heard: String? = nil
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // At the menu's 290 points (S-24) the name and the status share a row when both fit whole; when they do
            // not, as in German and French, the status goes under the name, so neither is broken inside a word.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    logo
                    name.fixedSize()
                    Spacer(minLength: 12)
                    statusWord.fixedSize()
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 8) {
                        logo
                        name.fixedSize(horizontal: false, vertical: true)
                    }
                    statusWord.fixedSize(horizontal: false, vertical: true)
                }
            }
            Label(text("Execution disabled"), systemImage: "hand.raised").font(.caption)
                .foregroundStyle(Palette.secondaryText.color)
        }
    }
    private var logo: some View {
        Image("SignalboxLogo").resizable().scaledToFit()
            .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityHidden(true)
    }
    /// This Mac's eight characters once the service has said them; the app's own name before.
    @ViewBuilder private var name: some View {
        if let name = MacName(pairing: pairing, language: language) {
            name
        } else {
            Text(text("Signalbox Worker")).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        }
    }
    private var statusWord: some View { word.font(.headline).help(heard ?? "") }
    @ViewBuilder private var word: some View {
        if let place = status.place {
            PlaceLabel(words: text(status.key), symbol: status.symbol, lease: place)
        } else {
            Label(text(status.key), systemImage: status.symbol).foregroundStyle(Palette.status(status).color)
        }
    }
}

/// This Mac's name as the menu is headed with it: the eight characters the Studio shows, which a person can select,
/// read to VoiceOver with their label. Nothing while the service has not said the name.
struct MacName: View {
    let name: String
    let line: String
    init?(pairing: PairingSnapshot, language: String) {
        guard let name = pairing.workerName, let line = PairingView.nameLine(pairing, language: language) else { return nil }
        self.name = name; self.line = line
    }
    var body: some View {
        Text(name).font(.title3.monospaced().weight(.semibold)).textSelection(.enabled)
            .spoken(line).accessibilityAddTraits(.isHeader)
    }
}

/// A pause blocks new work even when the current job is still running.
struct PausedStatus: View {
    let language: String
    let recorded: Bool
    var phase = DrainPhase.paused
    var body: some View {
        Text(WorkerStrings.text(phase.label, language)).font(.callout.weight(.medium))
            .foregroundStyle(Palette.blocker(phase == .draining ? .draining : .paused).color)
        if !recorded {
            Text(WorkerStrings.text("Not recorded — a restart forgets it", language)).font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
