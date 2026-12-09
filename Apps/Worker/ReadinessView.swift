import SwiftUI
import AppKit
import SignalboxCore

struct ReadinessView: View {
    let contact: NativeReadinessContact?
    var language = "en"
    /// Whether the panel draws the occupancy line and the last-known work. The real menu of a paired Mac draws them
    /// as its one simulator place (S-20), and no longer as lines here; readiness pictures keep their own.
    var showsPlace = true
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
                    Label(text(report.eligible && current ? "Environment eligible — execution disabled" : "New work blocked"), systemImage: "hand.raised")
                        .foregroundStyle(Palette.admission(blocked: !(report.eligible && current)).color)
                    ForEach(report.blockers, id: \.self) { blocker in
                        Label(text(blocker.label), systemImage: "exclamationmark.octagon").fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(Palette.blocker(blocker).color)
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
                    if let setBattery {
                        Toggle(text("Allow work on battery"), isOn: Binding(get: { report.batteryAllowed }, set: setBattery))
                    } else { Text(text(report.batteryAllowed ? "Battery work allowed" : "External power required")).font(.caption) }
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
@MainActor enum NativeReadinessCapture {
    static func png(contact: NativeReadinessContact, language: String, dark: Bool, fixture: Bool = true) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text(fixture ? "Fixture preview" : "Local read-only observation", language)).font(.headline).accessibilityAddTraits(.isHeader)
            ReadinessView(contact: contact, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
