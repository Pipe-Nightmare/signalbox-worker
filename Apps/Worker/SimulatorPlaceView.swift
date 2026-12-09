import SwiftUI
import SignalboxCore

// The one simulator place, the largest thing in a paired Mac's menu (S-20, F-09). Greg's brief of 2026-12-08:
// utilisation is the subject of the screen. There is one simulator, globally, and the Worker never compiles, so
// the place is never a count of several and never a build slot.

/// What the place says: whether the one simulator is held, free or unknown, and the last-known work in it.
struct SimulatorPlace: Equatable, Sendable {
    /// The report's lease, as S-17 maps it: held, free, or unknown for one nothing confirms and one in conflict.
    let lease: LeasePresentation
    /// The last-known work on the simulator, verbatim as the service reported it. A supplied title is never translated.
    let title: String?
    /// Whether the observation the place is drawn from is current. Work from one that is not reads Last known.
    let current: Bool

    /// The place as a readiness contact shows it. No contact, or no report, is a place nothing confirms.
    static func of(_ contact: NativeReadinessContact?) -> SimulatorPlace {
        guard let contact else { return .init(lease: .unknown, title: nil, current: false) }
        let current = !contact.source.snapshotRequired && (contact.source.status == .current || contact.source.status == .empty)
        let resources = contact.source.values.resources
        let title = resources.keys.sorted().lazy.compactMap { key in
            resources[key].flatMap { $0.identity.poolKind == "simulator" ? $0.jobKey : nil }
        }.first
        return .init(lease: contact.report?.lease ?? .unknown, title: title, current: current)
    }

    /// The catalogue key of the one word inside the place.
    var key: String {
        switch lease {
        case .occupied: "Held"
        case .available: "Free"
        case .unknown, .conflicting: "Unknown"
        }
    }
    /// The place's symbol: a closed lock, an open one, a question mark, as the admission panel draws them.
    var symbol: String { ReadinessView.occupancySymbol(lease) }
    /// A place nothing confirms is hatched and says Unknown; it is never drawn hollow, as a free one is.
    var hatched: Bool { Palette.place(lease) == .unconfirmed }
    /// The line naming the work: the job holding the place, read as live only from a current observation. A place
    /// a current observation finds free names none, since whatever ran there has gone. Anywhere else the work is
    /// what was last known and says so: through a contact gap the last-known work stays on screen (SPEC.md,
    /// readiness), and a place nothing confirms is never shown as held by it.
    func workLine(_ language: String) -> String? {
        guard let title else { return nil }
        if current { if lease == .occupied { return title }; if lease == .available { return nil } }
        return WorkerStrings.text("Last known", language) + ": " + title
    }
}

/// The place as the menu draws it: at least 56 points tall and as wide as the menu, its symbol and word inside it.
/// Held fills it in the held yellow, its words in `heldText`; free draws only its edge, so the surface shows through;
/// unknown is hatched in the unconfirmed colour, its words on a plate of the surface so they can be read.
struct SimulatorPlaceView: View {
    let place: SimulatorPlace
    var language = "en"
    /// The least height of the place, in points: taller than any line of the menu.
    static let minimumHeight: CGFloat = 56
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: place.symbol).font(.title2.weight(.semibold))
                .foregroundStyle(Palette.placeSymbol(place.lease).color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("Simulator")).font(.caption).foregroundStyle(Palette.placeCaption(place.lease).color)
                Text(text(place.key)).font(.title3.weight(.semibold)).foregroundStyle(Palette.placeSymbol(place.lease).color)
                if let line = place.workLine(language) {
                    Text(line).font(.callout).foregroundStyle(Palette.placeWork(place.lease).color)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).spoken(line)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background { if place.hatched { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.surface.color) } }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: Self.minimumHeight, alignment: .leading)
        .background { PlaceGround(lease: place.lease).accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
    }
}
