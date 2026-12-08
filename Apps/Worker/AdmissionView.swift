import SwiftUI
import AppKit
import SignalboxCore

/// Last-known reservations and tickets. Supplied work titles and backend evidence stay
/// verbatim; the private backend token and process identity are never shown.
struct AdmissionView: View {
    let snapshot: AdmissionSnapshot
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Simulator admission")).font(.headline)
            if !snapshot.current {
                Label(text("Current reservations unknown"), systemImage: "exclamationmark.triangle")
            }
            Label(text("Simulators reserved") + ": " + String(snapshot.reserved), systemImage: "lock")
            Label(text("Requests waiting") + ": " + String(snapshot.waiting), systemImage: "clock")
            if snapshot.records.isEmpty { Text(text("No reservations")).foregroundStyle(.secondary) }
            ForEach(Array(snapshot.records.enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.label).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(record.label).textSelection(.enabled)
                    Text(text(record.origin == .controller ? "Controller request" : "Local request")).font(.caption)
                    Label(text(record.state.label), systemImage: record.holdsCapacity ? "lock.fill" : "hourglass").font(.callout)
                    if let order = record.order { Text(text("Queue order") + ": " + String(order)).font(.caption) }
                    if let position = record.position { Text(text("Queue position") + ": " + String(position)).font(.caption) }
                    if let ticket = record.ticket {
                        Text(text("Reservation ticket") + ": " + ticket.uuidString).font(.caption.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(record.diagnostics, id: \.self) { detail in
                        Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeAdmissionCapture {
    static func png(replay: AdmissionFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded backend replay", language)).font(.headline)
            AdmissionView(snapshot: replay.snapshot, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
