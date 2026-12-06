import SwiftUI
import AppKit
import SignalboxCore

struct ReadinessView: View {
    let contact: ReadinessContact?
    var language = "en"
    var setBattery: ((Bool) -> Void)?
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Readiness")).font(.headline)
            if let contact {
                let current = contact.source.status == .current || contact.source.status == .empty
                Label(text(contact.source.snapshotRequired ? "Full reconciliation required" : current ? "Current observation" : contact.source.status == .stale ? "Contact stale" : "Contact unavailable"), systemImage: current ? "checkmark.circle" : "exclamationmark.triangle")
                if let age = contact.source.ageNanoseconds {
                    Text(text("Observation age") + ": " + String(age / 1_000_000_000) + " " + text("seconds ago"))
                } else { Text(text("Contact unknown")) }
                if let age = contact.controllerAgeNanoseconds {
                    Label(text(age >= 60_000_000_000 ? "Contact unavailable" : age >= 30_000_000_000 ? "Contact stale" : "Controller contact current"), systemImage: "network")
                    Text(text("Last controller contact") + ": " + String(age / 1_000_000_000) + " " + text("seconds ago"))
                } else { Text(text("Controller contact unknown")) }
                if let report = contact.report {
                    Label(text(report.eligible && current ? "Environment eligible — execution disabled" : "New work blocked"), systemImage: "hand.raised")
                    ForEach(report.blockers, id: \.self) { blocker in
                        Text(text(blocker)).fixedSize(horizontal: false, vertical: true)
                    }
                    if let capabilities = report.host.capabilities {
                        Text(capabilities.architecture + " · " + capabilities.operatingSystemVersion).font(.caption)
                        Text("Xcode " + capabilities.xcodeVersion + " (" + capabilities.xcodeBuild + ")").font(.caption.monospaced())
                        Text(text("Simulator runtimes") + ": " + String(capabilities.simulators.count)).font(.caption)
                        ForEach(capabilities.simulators, id: \.runtimeIdentifier) { runtime in
                            Text(runtime.runtimeIdentifier + " (" + runtime.runtimeBuild + ")").font(.caption.monospaced())
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(text("Available storage") + ": " + String(capabilities.availableStorageBytes / 1_000_000_000) + " GB").font(.caption)
                    }
                    if let lease = report.lease {
                        Text(text("Occupied simulator slots") + ": " + String(lease.occupied) + " / 1").font(.caption)
                    } else { Text(text("Occupancy unknown")).font(.caption) }
                    if let setBattery {
                        Toggle(text("Allow work on battery"), isOn: Binding(get: { report.batteryAllowed }, set: setBattery))
                    } else { Text(text(report.batteryAllowed ? "Battery work allowed" : "External power required")).font(.caption) }
                }
                ForEach(contact.source.values.resources.keys.sorted(), id: \.self) { key in
                    if let title = contact.source.values.resources[key]?.jobKey {
                        Text(text("Last-known work") + ": " + title).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else { Text(text("Observation unknown")) }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeReadinessCapture {
    static func png(contact: ReadinessContact, language: String, dark: Bool, fixture: Bool = true) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text(fixture ? "Fixture preview" : "Local read-only observation", language)).font(.headline)
            ReadinessView(contact: contact, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
