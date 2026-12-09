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
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Readiness")).font(.headline).accessibilityAddTraits(.isHeader)
            if let contact {
                let current = contact.source.status == .current || contact.source.status == .empty
                let sourceStale = !contact.source.snapshotRequired && !current && contact.source.status == .stale
                Label(text(contact.source.snapshotRequired ? "Full reconciliation required" : current ? "Current observation" : contact.source.status == .stale ? "Contact stale" : "Contact unavailable"), systemImage: current ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(Palette.contact(stale: sourceStale).color)
                if let age = contact.source.ageNanoseconds {
                    Text(text("Observation age") + ": " + String(age / 1_000_000_000) + " " + text("seconds ago"))
                } else { Text(text("Contact unknown")) }
                if let age = contact.controllerAgeNanoseconds {
                    Label(text(age >= 60_000_000_000 ? "Contact unavailable" : age >= 30_000_000_000 ? "Contact stale" : "Controller contact current"), systemImage: "network")
                        .foregroundStyle(Palette.contact(stale: age >= 30_000_000_000 && age < 60_000_000_000).color)
                    Text(text("Last controller contact") + ": " + String(age / 1_000_000_000) + " " + text("seconds ago"))
                } else { Text(text("Controller contact unknown")) }
                if let report = contact.report {
                    if report.eligible && current {
                        Label(text("Environment eligible — execution disabled"), systemImage: "hand.raised")
                            .foregroundStyle(Palette.admission(blocked: false).color)
                    } else {
                        // One line that opens on what would clear each reason, in place of a line per blocker (S-21).
                        BlockerList(blockers: report.blockers, expanded: blockersExpanded, language: language,
                                    allowBattery: setBattery.map { set in { set(true) } })
                    }
                    if let capabilities = report.capabilities {
                        Text(capabilities.architecture + " · " + capabilities.operatingSystemVersion).font(.caption)
                        Text("Xcode " + capabilities.xcodeVersion + " (" + capabilities.xcodeBuild + ")").font(.caption.monospaced())
                        Text(text("Simulator runtimes") + ": " + String(capabilities.simulators.count)).font(.caption)
                        ForEach(capabilities.simulators, id: \.runtimeIdentifier) { runtime in
                            Text(runtime.runtimeIdentifier + " (" + runtime.runtimeBuild + ")").font(.caption.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(text("Available storage") + ": " + String(capabilities.availableStorageBytes / 1_000_000_000) + " GB").font(.caption)
                    }
                    if showsPlace {
                        PlaceLabel(words: text(report.lease == .occupied ? "Simulator capacity occupied" : report.lease == .available ? "Simulator capacity observed available" : "Occupancy unknown"),
                                   symbol: Self.occupancySymbol(report.lease), lease: report.lease).font(.caption)
                    }
                    // Beside the power blocker the list offers Allow work on battery itself, so the switch is not
                    // drawn a second time with the same words.
                    if let setBattery, !report.blockers.contains(.externalPowerRequired) {
                        Toggle(text("Allow work on battery"), isOn: Binding(get: { report.batteryAllowed }, set: setBattery))
                    } else if setBattery == nil { Text(text(report.batteryAllowed ? "Battery work allowed" : "External power required")).font(.caption) }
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
/// Why this Mac cannot take work, folded into one line (S-21): Can't take work and its count of issues, in the
/// attention colour with a symbol. Opened, it lists each blocker with the one sentence saying what would clear it, and
/// beside the power blocker the one action a blocker has, Allow work on battery.
struct BlockerList: View {
    let blockers: [ReadinessBlocker]
    let language: String
    /// The menu's battery preference, set to allow; nil where nothing may be changed, as in a readiness picture.
    let allowBattery: (() -> Void)?
    @State private var open: Bool
    init(blockers: [ReadinessBlocker], expanded: Bool = false, language: String = "en", allowBattery: (() -> Void)? = nil) {
        self.blockers = blockers; self.language = language; self.allowBattery = allowBattery
        _open = State(initialValue: expanded)
    }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        let summary = BlockerAdvice.summary(blockers, language)
        VStack(alignment: .leading, spacing: 8) {
            if blockers.isEmpty {
                // Nothing to list: new work is stopped because contact is not current.
                Label(summary, systemImage: "exclamationmark.octagon").foregroundStyle(Palette.admission(blocked: true).color)
            } else {
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        Label(summary, systemImage: "exclamationmark.octagon").fixedSize(horizontal: false, vertical: true)
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Palette.admission(blocked: true).color)
                    .accessibilityLabel(summary).accessibilityValue(text(open ? "Expanded" : "Collapsed"))
                if open {
                    ForEach(blockers, id: \.self) { blocker in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(text(blocker.label), systemImage: "exclamationmark.octagon").fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(Palette.blocker(blocker).color)
                            Text(text(BlockerAdvice.remedy(blocker))).font(.caption).fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(Palette.secondaryText.color).padding(.leading, 26)
                            if let action = BlockerAdvice.action(blocker), let allowBattery {
                                Button(text(action.key), action: allowBattery).padding(.leading, 26)
                            }
                        }
                    }
                }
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
