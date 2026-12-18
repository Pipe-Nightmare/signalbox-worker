import SwiftUI
import AppKit
import SignalboxCore

struct ReadinessView: View {
    let contact: NativeReadinessContact?
    var language = "en"
    /// Whether the panel draws the occupancy line and the last-known work. The real menu of a paired Mac draws them
    /// as its one simulator place (S-20), and no longer as lines here; readiness pictures keep their own.
    var showsPlace = true
    /// Whether the list of blockers starts open. The real menu starts it closed, on its one summary line (S-21); a
    /// capture draws it open so the reasons and what would clear them can be seen.
    var blockersExpanded = false
    /// Whether the panel draws this Mac's facts and its battery standing. The real menu leaves both to the Settings
    /// window (S-22); readiness pictures keep them, as what one observation found.
    var showsDetails = true
    /// Whether the panel says how old late or lost contact is. The real menu leaves it to the simulator place when
    /// the place carries that age itself (S-48), so it is said once.
    var showsAge = true
    /// Whether the panel says if new work may start: eligible, or the blockers and their remedies. The real menu
    /// says it in its own admission line (S-47); readiness pictures keep it.
    var showsAdmission = true
    /// The menu's battery preference, offered beside the power blocker; nil where nothing may be changed.
    var setBattery: ((Bool) -> Void)?
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The occupancy line's symbol: the admission panel's own for a held place, a free one and an unknown one.
    static func occupancySymbol(_ lease: LeasePresentation) -> String {
        switch lease {
        case .occupied: AdmissionView.symbol(.admitted)
        case .available: AdmissionView.symbol(.released)
        case .unknown, .conflicting: AdmissionView.symbol(.unknown)
        }
    }
    /// How long ago this Mac last heard from the side it heard from least recently: the observation it reports, or
    /// the Studio. Nil when it has heard from neither (S-23).
    static func lastHeard(_ contact: NativeReadinessContact) -> UInt64? {
        [contact.source.ageNanoseconds, contact.controllerAgeNanoseconds].compactMap { $0 }.max()
    }
    /// That age as one whole sentence, Last heard 35 s ago, in the language's own order and plural.
    static func heard(_ nanoseconds: UInt64, _ language: String) -> String {
        AttemptDetailView.count("Last heard %lld s ago", Int(nanoseconds / 1_000_000_000), language)
    }
    /// The age a current contact keeps as help on the menu's status. Nil when contact is late or lost, whose own
    /// line says it, and when nothing has been heard.
    static func currentHeard(_ contact: NativeReadinessContact?, _ language: String) -> String? {
        guard let contact, !MenuStatus.outOfContact(contact), let age = lastHeard(contact) else { return nil }
        return heard(age, language)
    }
    /// Whether the real menu's panel, without place, details or admission, has anything to say: contact that is
    /// late, lost, owed a reconciliation or unknown, or no observation at all.
    static func hasMenuLines(_ contact: NativeReadinessContact?, showsAge: Bool = true) -> Bool {
        guard let contact else { return true }
        return contact.source.snapshotRequired || (showsAge && MenuStatus.outOfContact(contact) && lastHeard(contact) != nil)
            || contact.source.ageNanoseconds == nil || contact.controllerAgeNanoseconds == nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Readiness")).font(.headline).accessibilityAddTraits(.isHeader)
            if let contact {
                let current = contact.source.status == .current || contact.source.status == .empty
                let late = MenuStatus.outOfContact(contact)
                if contact.source.snapshotRequired {
                    Label(text("Full reconciliation required"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.contact(stale: false).color)
                }
                // Ages appear only when contact is late or lost (S-23): one line, the older of the two contacts, as one
                // sentence in the language's own order and plural. Current contact draws no line in the real menu,
                // whose status already says it, and keeps its age as help; a readiness picture still says it is current.
                if late, showsAge, let age = Self.lastHeard(contact) {
                    Label(Self.heard(age, language), systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(Palette.contact(stale: true).color).fixedSize(horizontal: false, vertical: true)
                } else if !late && showsDetails && current && !contact.source.snapshotRequired {
                    Label(text("Current observation"), systemImage: "checkmark.circle")
                        .help(Self.lastHeard(contact).map { Self.heard($0, language) } ?? "")
                }
                // Contact nobody has heard of keeps its own words: it is not stale, and never shown as current.
                if contact.source.ageNanoseconds == nil { Text(text("Contact unknown")) }
                if contact.controllerAgeNanoseconds == nil { Text(text("Controller contact unknown")) }
                if let report = contact.report {
                    if showsAdmission && report.eligible && current {
                        // It wraps at the menu's 290 points (S-24); fixed to its wrapped height, it is measured as drawn.
                        Label(text("Environment eligible — execution disabled"), systemImage: "hand.raised")
                            .foregroundStyle(Palette.admission(blocked: false).color).fixedSize(horizontal: false, vertical: true)
                    } else if showsAdmission {
                        // One line that opens on what would clear each reason, in place of a line per blocker (S-21).
                        BlockerList(blockers: report.blockers, expanded: blockersExpanded, language: language, headline: true,
                                    allowBattery: setBattery.map { set in { set(true) } })
                    }
                    if showsDetails, let capabilities = report.capabilities {
                        MacFactsView(capabilities: capabilities, language: language)
                    }
                    if showsPlace {
                        PlaceLabel(words: text(report.lease == .occupied ? "Simulator capacity occupied" : report.lease == .available ? "Simulator capacity observed available" : "Occupancy unknown"),
                                   symbol: Self.occupancySymbol(report.lease), lease: report.lease).font(.caption)
                    }
                    // The battery switch lives in Settings (S-22); the menu keeps only the list's button beside the power blocker.
                    if showsDetails { Text(text(report.batteryAllowed ? "Battery work allowed" : "External power required")).font(.caption) }
                }
                if showsPlace {
                    ForEach(contact.source.values.resources.keys.sorted(), id: \.self) { key in
                        if let title = contact.source.values.resources[key]?.jobKey {
                            Text(text("Last-known work") + ": " + title).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else { Text(text("Observation unknown")) }
        }.accessibilityElement(children: .contain)
    }
}
/// Why this Mac cannot take work (S-21, S-50): the one remedy to try first, with what would clear it and the one
/// action a blocker has (Allow work on battery beside the power blocker), then the other causes counted on one line
/// that opens on each of them. The lead is never listed again under it. A held simulator alone is normal occupancy:
/// it is said in the text colour and asks for no repair. A readiness picture heads the list with Can't take work;
/// the real menu's own status already says it.
struct BlockerList: View {
    let blockers: [ReadinessBlocker]
    let language: String
    /// The menu's battery preference, set to allow; nil where nothing may be changed, as in a readiness picture.
    let allowBattery: (() -> Void)?
    /// Whether Can't take work heads the list. With no blocker to list it is always said: it is then the only line.
    let headline: Bool
    @State private var open: Bool
    init(blockers: [ReadinessBlocker], expanded: Bool = false, language: String = "en", headline: Bool = false, allowBattery: (() -> Void)? = nil) {
        self.blockers = blockers; self.language = language; self.headline = headline; self.allowBattery = allowBattery
        _open = State(initialValue: expanded)
    }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        let reading = BlockerAdvice.reading(blockers)
        VStack(alignment: .leading, spacing: 8) {
            if blockers.isEmpty || (headline && !reading.occupancyOnly) {
                // With nothing to list, new work is stopped because contact is not current.
                Label(text("Can't take work"), systemImage: "exclamationmark.octagon").foregroundStyle(Palette.admission(blocked: true).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if reading.occupancyOnly {
                ForEach(reading.rest, id: \.self) { blocker in
                    cause(blocker, symbol: ReadinessView.occupancySymbol(.occupied), colour: .text)
                }
            } else if let lead = reading.lead {
                cause(lead, symbol: "exclamationmark.octagon", colour: Palette.blocker(lead))
                if let more = BlockerAdvice.more(reading.rest.count, language) {
                    Button { open.toggle() } label: {
                        HStack(spacing: 6) {
                            Text(more).fixedSize(horizontal: false, vertical: true)
                            Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold))
                        }.padding(.leading, 26).contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.callout).foregroundStyle(Palette.secondaryText.color)
                        .accessibilityLabel(more).accessibilityValue(text(open ? "Expanded" : "Collapsed"))
                    if open {
                        ForEach(reading.rest, id: \.self) { blocker in
                            cause(blocker, symbol: "exclamationmark.octagon", colour: Palette.blocker(blocker))
                        }
                    }
                }
            }
        }
    }
    /// One cause in its own words, the one sentence saying what would clear it, and its action where it has one.
    @ViewBuilder private func cause(_ blocker: ReadinessBlocker, symbol: String, colour: Palette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(text(blocker.label), systemImage: symbol).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(colour.color)
            Text(text(BlockerAdvice.remedy(blocker))).font(.caption).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Palette.secondaryText.color).padding(.leading, 26)
            if let action = BlockerAdvice.action(blocker), let allowBattery {
                Button(text(action.key), action: allowBattery).padding(.leading, 26)
            }
        }
    }
}
@MainActor enum NativeReadinessCapture {
    static func png(contact: NativeReadinessContact, language: String, dark: Bool, fixture: Bool = true) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text(fixture ? "Fixture preview" : "Local read-only observation", language)).font(.headline).accessibilityAddTraits(.isHeader)
            // A readiness picture shows every blocker and what would clear it.
            ReadinessView(contact: contact, language: language, blockersExpanded: true)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
