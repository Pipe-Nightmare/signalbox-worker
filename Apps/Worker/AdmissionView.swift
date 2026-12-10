import SwiftUI
import AppKit
import SignalboxCore

/// Last-known reservations and tickets. Supplied work titles and backend evidence stay
/// verbatim; the private backend token and process identity are never shown.
struct AdmissionView: View {
    let snapshot: AdmissionSnapshot
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// One symbol for each standing, so none is told from another by its words alone.
    static func symbol(_ state: AdmissionState) -> String {
        switch state {
        case .waiting: "hourglass"
        case .admitted: "lock.fill"
        case .blocked: "hand.raised"
        case .refused: "xmark.octagon"
        case .cancelled: "xmark.circle"
        case .released: "lock.open"
        case .quarantined: "lock.trianglebadge.exclamationmark"
        case .unknown: "questionmark.circle"
        }
    }
    /// The one simulator place as the last-known reservations show it: held while a current snapshot counts a
    /// reservation, free while a current one counts none, and unconfirmed when the snapshot is not current.
    static func place(_ snapshot: AdmissionSnapshot) -> LeasePresentation {
        guard snapshot.current else { return .unknown }
        return snapshot.reserved > 0 ? .occupied : .available
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Simulator admission")).font(.headline).accessibilityAddTraits(.isHeader)
            if !snapshot.current {
                Label(text("Current reservations unknown"), systemImage: "exclamationmark.triangle").foregroundStyle(Palette.unconfirmed.color)
            }
            PlaceLabel(words: WorkerStrings.labelled(text("Simulators reserved"), String(snapshot.reserved), language), symbol: "lock", lease: Self.place(snapshot))
            Label(WorkerStrings.labelled(text("Requests waiting"), String(snapshot.waiting), language), systemImage: "clock")
            if snapshot.records.isEmpty { Text(text("No reservations")).foregroundStyle(Palette.secondaryText.color) }
            ForEach(Array(snapshot.records.enumerated()), id: \.offset) { _, record in
                VStack(alignment: .leading, spacing: 4) {
                    Text(record.label).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled).spoken(record.label)
                    Text(text(record.origin == .controller ? "Controller request" : "Local request")).font(.caption)
                    Label(text(record.state.label), systemImage: Self.symbol(record.state)).font(.callout)
                    if let order = record.order { Text(WorkerStrings.labelled(text("Queue order"), String(order), language)).font(.caption) }
                    if let position = record.position { Text(WorkerStrings.labelled(text("Queue position"), String(position), language)).font(.caption) }
                    if let ticket = record.ticket {
                        Text(WorkerStrings.labelled(text("Reservation ticket"), ticket.uuidString, language)).font(.caption.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(record.diagnostics, id: \.self) { detail in
                        Text(detail).font(.caption).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeAdmissionCapture {
    static func png(replay: AdmissionFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded backend replay", language)).font(.headline).accessibilityAddTraits(.isHeader)
            AdmissionView(snapshot: replay.snapshot, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
