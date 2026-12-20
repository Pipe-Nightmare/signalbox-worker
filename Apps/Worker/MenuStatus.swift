import SwiftUI
import SignalboxCore

// The one status the real menu opens on, beside this Mac's name (S-18, F-09). Greg's review of the real menu on
// 2026-12-09 found every field at one weight and the setup problem said three times; the menu now leads with one
// word and one symbol for what this Mac is doing, and the lines under it give the detail.

/// What this Mac is doing, in one word. The first that matches wins, in the order the cases are declared. There
/// is no "Ready": a free place grants no permission, and the admission line says what is known about it (S-47).
enum MenuStatus: String, CaseIterable, Codable, Sendable {
    case serviceProblem, setup, outOfContact, working, awaitingWork, cannotTakeWork, eligible, unconfirmed

    /// Contact older than this is stale, for the source and the controller alike, as `ReadinessView` draws it.
    static let staleAfterNanoseconds: UInt64 = 30_000_000_000

    static func derive(registration: ServiceRegistration, issue: String?, session: ServiceSessionSnapshot?,
                       pairing: PairingSnapshot, readiness: NativeReadinessContact?) -> MenuStatus {
        derive(registration: registration, issue: issue, session: session, pairing: pairing, readiness: readiness, work: session?.work)
    }
    /// `work` is the service's own report of the job in hand. A transfer or test is Working whatever a sampled
    /// readiness report says about the place (S-47); a finished result is not work in hand.
    static func derive(registration: ServiceRegistration, issue: String?, session: ServiceSessionSnapshot?,
                       pairing: PairingSnapshot, readiness: NativeReadinessContact?, work: ServiceWork?) -> MenuStatus {
        // A configuration the app cannot find is a problem; a service still to install or allow is setup step 1 (S-19).
        if registration == .unavailable || issue != nil { return .serviceProblem }
        if registration != .enabled { return .setup }
        // A service that has not answered yet says nothing about pairing: the menu's pairing is the placeholder it
        // keeps while disconnected, so this is never taken for Setup.
        guard session != nil else { return .unconfirmed }
        // A service whose recovery could not start takes no work whatever readiness says (B-37).
        if session?.recoveryProblem != nil { return .serviceProblem }
        if pairing.identityFingerprint == nil || pairing.controller == nil { return .setup }
        if let readiness, outOfContact(readiness) { return .outOfContact }
        if let work, work.stage != .result { return .working }
        guard let readiness else { return .unconfirmed }
        guard let report = readiness.report else { return .unconfirmed }
        if report.lease == .occupied { return .working }
        // Linked and idle, waiting only for the Studio's job requirements: nothing to repair (S-54).
        if awaitingWork(session: session, contact: readiness, work: work) { return .awaitingWork }
        // An occupied place always raises `capacityOccupied`; that is Working, not a reason work cannot be taken.
        if report.blockers.contains(where: { $0 != .capacityOccupied }) { return .cannotTakeWork }
        // Eligible is a claim that the place is free now, so it needs a current observation to stand on.
        if report.lease == .available && current(readiness) { return .eligible }
        return .unconfirmed
    }
    /// The status of the menu's own connection, as it stands.
    @MainActor static func of(_ connection: ServiceConnection) -> MenuStatus {
        let base = derive(registration: connection.registration, issue: connection.issue, session: connection.session,
               pairing: connection.pairing, readiness: connection.readiness)
        if base == .eligible, let mode = connection.session?.mode, mode != .accepting { return .cannotTakeWork }
        return base
    }
    /// Whether a contact's values are current (S-48): a current or empty observation owed no reconciliation, in
    /// contact on both sides, with both ages known. A missing age is never taken for a fresh one.
    static func current(_ contact: NativeReadinessContact) -> Bool {
        !contact.source.snapshotRequired && (contact.source.status == .current || contact.source.status == .empty)
            && !outOfContact(contact) && contact.source.ageNanoseconds != nil && contact.controllerAgeNanoseconds != nil
    }
    /// Whether a linked, idle Mac is only waiting for the Studio to send job requirements (S-54). Before it does, the
    /// readiness collector can report only `requirementsUnknown`, and nothing at this Mac can clear it. Every part must
    /// hold: a service that says it takes new work and is not stopping, with no attempt or work in hand; contact current
    /// on both sides, so a missing Studio age never passes; a free place; no requirements; and that one reason alone.
    /// The report stays blocked and ineligible; this changes only how the menu reads it. Pairing, registration and a
    /// service issue are `derive`'s to check before it asks.
    static func awaitingWork(session: ServiceSessionSnapshot?, contact: NativeReadinessContact?, work: ServiceWork?) -> Bool {
        guard let session, session.mode == .accepting, !session.stopping, session.activeAttempt == nil, session.activeWorkID == nil,
              work.map({ $0.stage == .result }) ?? true,
              let contact, current(contact), let report = contact.report
        else { return false }
        return report.lease == .available && report.requirements == nil && report.blockers == [.requirementsUnknown]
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
        case .awaitingWork: "Connected — awaiting work"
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
        case .awaitingWork: "link"
        case .cannotTakeWork: "exclamationmark.octagon"
        case .eligible: AdmissionView.symbol(.released)
        case .unconfirmed: AdmissionView.symbol(.unknown)
        }
    }
    /// The three statuses that are a state of the one simulator place, drawn as that place is: held, free or one
    /// nothing confirms. The others are not about the place and draw no mark; the free place of a Mac awaiting work is
    /// the simulator place's own to show.
    var place: LeasePresentation? {
        switch self {
        case .working: .occupied
        case .eligible: .available
        case .unconfirmed: .unknown
        case .serviceProblem, .setup, .outOfContact, .awaitingWork, .cannotTakeWork: nil
        }
    }
}

/// The top of the real menu: this Mac's name beside its one status. Whether new work may start is the admission
/// line's to say, never an unconditional caption (S-47). Before the service has said the name, the app's own name
/// stands in for it.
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
        VStack(alignment: .leading, spacing: 0) {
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

/// Whether this Mac may take new work, as one line kept apart from the job in hand and the simulator place (S-47).
/// A free place is not permission: without the service's own permission evidence the line says it is unknown.
enum AdmissionReading: Equatable {
    /// New work is paused, stopping after current work, or the service was stopped, as the signed service said.
    case mode(DrainPhase)
    /// What a readiness report says stops new work, each with what would clear it. Empty: contact is not current.
    case blocked([ReadinessBlocker])
    /// New work is still stopped, only because the Studio has not yet sent job requirements (S-54). Said neutrally:
    /// there is no remedy to offer and nothing to count.
    case awaitingRequirements
    /// The service takes new work, and this is what is known of the permission to run it.
    case taking(Permission)
    /// The service has not said whether it takes new work (it reported no mode); only the permission is said.
    case permission(Permission)

    enum Permission: String, Equatable { case unknown, oneJob, none
        var key: String {
            switch self {
            case .unknown: "Permission unknown"
            case .oneJob: "One job permitted"
            case .none: "No job permitted"
            }
        }
    }

    /// The catalogue key of the line a Mac awaiting its first job requirements shows (S-54).
    static let awaitingKey = "No new work until the Studio sends job requirements"

    /// A permission report is evidence only of what it says: one ready grant is one job; a spent, expired or absent
    /// one is none; no report is unknown.
    static func permission(_ report: PermissionReport?) -> Permission {
        guard let report else { return .unknown }
        switch report.state {
        case .ready: return report.grant == nil ? .unknown : .oneJob
        case .none, .consumed, .expired: return .none
        }
    }

    /// Nil when no service has answered, or nothing has been observed; the status already says so. `status`, when the
    /// caller has it, is the menu's own: the wait for requirements is said only beside Connected — awaiting work.
    static func of(session: ServiceSessionSnapshot?, contact: NativeReadinessContact?, permission: PermissionReport? = nil,
                   status: MenuStatus? = nil) -> AdmissionReading? {
        // A service whose recovery could not start says so, and that no new work starts, in its own lines (B-37).
        guard let session, session.recoveryProblem == nil else { return nil }
        if let mode = session.mode, mode != .accepting { return .mode(mode) }
        guard let contact, let report = contact.report else { return nil }
        if (status ?? .awaitingWork) == .awaitingWork, MenuStatus.awaitingWork(session: session, contact: contact, work: session.work) {
            return .awaitingRequirements
        }
        // The place's own blocker is the place's to show.
        let blockers = report.blockers.filter { $0 != .capacityOccupied }
        if !blockers.isEmpty { return .blocked(blockers) }
        if !MenuStatus.current(contact) { return .blocked([]) }
        let known = Self.permission(permission)
        return session.mode == .accepting ? .taking(known) : .permission(known)
    }

    /// The line's symbol: the accepting tray where one job is permitted, a question mark where permission is
    /// unknown, a raised hand where none is.
    var symbol: String {
        switch self {
        case .taking(.oneJob), .permission(.oneJob): WorkerControlsView.symbol(DrainPhase.accepting)
        case .taking(.none), .permission(.none): "hand.raised"
        case .mode(let phase): WorkerControlsView.symbol(phase)
        case .awaitingRequirements: AdmissionView.symbol(.waiting)
        default: "questionmark.circle"
        }
    }
    /// The words of a line that is not a blocker list, as one sentence for sight and VoiceOver alike.
    func words(_ language: String) -> String? {
        switch self {
        case .mode(let phase): WorkerStrings.text(phase.label, language)
        case .taking(let permission): WorkerStrings.text(DrainPhase.accepting.label, language) + " · " + WorkerStrings.text(permission.key, language)
        case .permission(let permission): WorkerStrings.text(permission.key, language)
        case .awaitingRequirements: WorkerStrings.text(Self.awaitingKey, language)
        case .blocked: nil
        }
    }
}

/// The admission line as the menu draws it: the mode the service acknowledged, with whether a restart keeps it and
/// anything a pending stop still waits for; the blockers and their remedies; or taking work and the permission known.
struct AdmissionLine: View {
    let reading: AdmissionReading
    var recorded = true
    var holds: [DrainHold] = []
    var language = "en"
    var blockersExpanded = false
    var allowBattery: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch reading {
            case .mode(let phase):
                PausedStatus(language: language, recorded: recorded, phase: phase)
                // A pending stop says what it still waits for, as the service reported it, and nothing it did not.
                if !holds.isEmpty {
                    Text(WorkerStrings.text("Not stopped yet", language)).font(.caption.weight(.semibold))
                    ForEach(holds, id: \.self) { hold in
                        Label(WorkerStrings.text(hold.label, language), systemImage: "circle.dotted").font(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .blocked(let blockers):
                BlockerList(blockers: blockers, expanded: blockersExpanded, language: language, allowBattery: allowBattery)
            case .taking, .permission, .awaitingRequirements:
                // The wait for requirements is said in the text colour, as taking work is: nothing to repair (S-54).
                let words = reading.words(language) ?? ""
                Label(words, systemImage: reading.symbol).font(.callout)
                    .fixedSize(horizontal: false, vertical: true).accessibilityElement(children: .ignore).accessibilityLabel(words)
            }
        }
    }
}

/// What the menu says of a service whose recovery could not start (B-37): that it did not, why, and what would let it.
/// It is the service's problem, not one this menu can clear: no button is offered, and the app never moves or removes
/// the journal itself.
extension RecoveryProblem {
    static let titleKey = "Recovery could not start"
    /// The catalogue key of why.
    var reasonKey: String {
        switch self {
        case .folder: "The recovery record's folder is missing, or is not private to this user."
        case .locked: "Another copy of the Worker service holds the recovery record."
        case .unreadable: "The recovery record is there but cannot be read: it is damaged or was written by another version."
        case .unknown: "The service did not give a reason this menu knows."
        }
    }
    /// The catalogue key of what would let recovery start. Each says first that no new work starts.
    var remedyKey: String {
        switch self {
        case .folder: "No new work starts. Make sure ~/BuildDrive/SignalboxWorker is this user's own private folder, then log out and back in to restart the service."
        case .locked: "No new work starts. Log out and back in, or restart this Mac, so that one copy of the service starts alone."
        case .unreadable: "No new work starts, and this does not clear by itself. Its owner can set the record aside and start fresh, giving up what it recorded; the recovery guide says how."
        case .unknown: "No new work starts. Log out and back in to restart the service; if this stays, the recovery guide says what to check."
        }
    }
}
struct RecoveryProblemView: View {
    let problem: RecoveryProblem
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(text(RecoveryProblem.titleKey), systemImage: "externaldrive.badge.exclamationmark").font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore).accessibilityLabel(text(RecoveryProblem.titleKey))
            Text(text(problem.reasonKey)).font(.callout).fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(text(problem.reasonKey))
            Text(text(problem.remedyKey)).font(.caption)
                .fixedSize(horizontal: false, vertical: true).accessibilityLabel(text(problem.remedyKey))
        }
    }
}
