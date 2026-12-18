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
    var studioStale = false
    /// The older of the two contact ages when the place is not current, so old capacity carries its age (S-48).
    var age: UInt64? = nil

    /// The place as a readiness contact shows it. No contact, or no report, is a place nothing confirms.
    static func of(_ contact: NativeReadinessContact?) -> SimulatorPlace {
        guard let contact else { return .init(lease: .unknown, title: nil, current: false) }
        let current = MenuStatus.current(contact)
        let resources = contact.source.values.resources
        let title = resources.keys.sorted().lazy.compactMap { key in
            resources[key].flatMap { $0.identity.poolKind == "simulator" ? $0.jobKey : nil }
        }.first
        return .init(lease: contact.report?.lease ?? .unknown, title: title, current: current, studioStale: MenuStatus.outOfContact(contact),
                     age: current ? nil : ReadinessView.lastHeard(contact))
    }

    /// The place without its work line, where the menu already leads with the job in hand (S-47), so the project
    /// is said once.
    func withoutWork() -> SimulatorPlace {
        var place = SimulatorPlace(lease: lease, title: nil, current: current); place.studioStale = studioStale; place.age = age
        return place
    }

    /// The line that mutes a held or free place no current observation confirms: Last known, with the older age
    /// where one is known. Nil for a current place, and for one that already says Unknown.
    func ageLine(_ language: String) -> String? {
        guard !current, lease == .occupied || lease == .available else { return nil }
        guard let age else { return WorkerStrings.text("Last known", language) }
        return AttemptDetailView.count("Last known %lld s ago", Int(age / 1_000_000_000), language)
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

/// Only current, confirmed observations can start a change. Ignore the job and contact
/// timestamp so a heartbeat cannot restart an in-flight change.
struct PlaceTarget: Equatable {
    let held: Bool
    let confirmed: Bool
    let reduced: Bool

    init(_ place: SimulatorPlace, reduced: Bool) {
        held = place.lease == .occupied
        confirmed = place.current && !place.studioStale && !place.hatched
        self.reduced = reduced
    }

    var endpoint: Double { held ? 1 : 0 }

    func fill(from previous: PlaceTarget?, painted: Double, progress: Double) -> Double {
        guard !reduced, confirmed, let previous, previous.confirmed, previous.held != held else { return endpoint }
        return painted + (endpoint - painted) * min(1, max(0, progress))
    }
}

extension EnvironmentValues {
    @Entry var sampledPlaceFill: Double? = nil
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
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.sampledPlaceFill) private var sample
    @State private var previous: PlaceTarget?
    @State private var painted: Double = 0

    private func label(ink: LeasePresentation) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: place.symbol).font(.title2.weight(.semibold))
                .foregroundStyle(Palette.placeSymbol(ink).color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text("Simulator")).font(.caption).foregroundStyle(Palette.placeCaption(ink).color)
                Text(text(place.key)).font(.title3.weight(.semibold)).foregroundStyle(Palette.placeSymbol(ink).color)
                if let old = place.ageLine(language) {
                    Text(old).font(.callout.weight(.medium))
                        .foregroundStyle((ink == .occupied ? Palette.placeWork(ink) : Palette.contact(stale: true)).color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let line = place.workLine(language) {
                    Text(line).font(.callout).foregroundStyle(Palette.placeWork(ink).color)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).spoken(line)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background { if place.hatched { RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.surface.color) } }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: Self.minimumHeight, alignment: .leading)
    }

    var body: some View {
        let target = PlaceTarget(place, reduced: reduced)
        let fill = sample ?? (previous?.confirmed == true && target.confirmed && !reduced ? painted : target.endpoint)
        // Split only the ink at the fill edge. One selectable, spoken label spans both colours.
        let partial = fill > 0 && fill < 1
        let ink: LeasePresentation = place.hatched ? place.lease : fill == 1 ? .occupied : .available
        label(ink: ink)
        .mask { Rectangle().scaleEffect(x: partial ? 1 - fill : 1, anchor: .trailing) }
        .overlay {
            if partial {
                label(ink: .occupied)
                    .mask { Rectangle().scaleEffect(x: fill, anchor: .leading) }
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .background { PlaceGround(lease: place.lease, fill: fill).accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
        .task(id: target) {
            guard sample == nil else { return }
            let from = previous, start = painted, clock = ContinuousClock.now
            previous = target
            // A new target cancels this task and starts at the last painted value.
            while !Task.isCancelled {
                let progress = clock.duration(to: .now) / .milliseconds(240)
                painted = target.fill(from: from, painted: start, progress: progress)
                guard painted != target.endpoint else { return }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
        .onDisappear { previous = nil }
    }
}
