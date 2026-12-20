import AppKit
import SwiftUI
import SignalboxCore

// The Studio app's palette in the Worker's menu (S-16, D-06). The roles, their colour-set names and every
// value are copied from `signalbox-control` S-26; the two repositories share no code. A test holds each set
// to the recorded copy of the Studio's values in the test bundle's `studio-palette.json`.
//
// The menu draws its surface, text, captions and dividers in these roles (S-16). Since S-17 (D-07) the one
// simulator place and the states that stop work wear the status roles too, mapped here so the views name a
// state and never a colour: results and records stay neutral.
enum Palette: String, CaseIterable {
    case surface, hairline, text, secondaryText, held, heldText, freeOutline, unconfirmed, waste, attention, stale

    /// The least contrast ratio between a role that colours words and what it is written on.
    static let minimumContrast = 4.5

    /// The role's colour set in the asset catalogue.
    var assetName: String { "Palette" + rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    /// The role as a view draws it, following the colour scheme it is drawn in. It is read through
    /// `NSColor(named:)` because `Color("name")` with no colour set draws nothing and says so only in a log;
    /// a missing set draws clear here too, and `value(dark:)` is nil for it, which a test catches.
    var color: Color { Color(nsColor: NSColor(named: assetName, bundle: .main) ?? .clear) }
    /// The role's value in one appearance, or nil when the catalogue holds no colour set for it.
    func value(dark: Bool) -> Value? { Self.value(named: assetName, dark: dark) }

    static func value(named name: String, dark: Bool) -> Value? {
        guard let catalogued = NSColor(named: name, bundle: .main),
              let drawing = NSAppearance(named: dark ? .darkAqua : .aqua) else { return nil }
        var value: Value?
        // A catalogue colour is read in the current drawing appearance, which is this Mac's own unless named.
        drawing.performAsCurrentDrawingAppearance {
            value = catalogued.usingColorSpace(.sRGB).map { Value(red: Double($0.redComponent), green: Double($0.greenComponent), blue: Double($0.blueComponent)) }
        }
        return value
    }

    /// One colour in sRGB, each part from 0 to 1.
    struct Value: Equatable {
        let red, green, blue: Double

        /// As the catalogue and the record write it: `#111315`.
        var hex: String { String(format: "#%02X%02X%02X", Self.step(red), Self.step(green), Self.step(blue)) }
        private static func step(_ part: Double) -> Int { Int((min(1, max(0, part)) * 255).rounded()) }
        /// Relative luminance: 0 for black, 1 for white.
        var luminance: Double {
            func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        /// The contrast ratio between two colours, from 1 for the same colour to 21 for black on white.
        func contrast(with other: Value) -> Double {
            (max(luminance, other.luminance) + 0.05) / (min(luminance, other.luminance) + 0.05)
        }
    }
}

// What each state is drawn in (S-17, D-07), following the Studio's own mapping in `ResourceRows`.
extension Palette {
    /// The role a simulator place is drawn in: held, the outline of a free place, or one nothing confirms.
    static func place(_ lease: LeasePresentation) -> Palette {
        switch lease {
        case .occupied: .held
        case .available: .freeOutline
        case .unknown, .conflicting: .unconfirmed
        }
    }
    /// The words beside a place. The held colour fills the mark and never colours words: it cannot be read
    /// on the light surface, so a held or free place is written in text and only one nothing confirms is not.
    static func placeWords(_ lease: LeasePresentation) -> Palette { place(lease) == .unconfirmed ? .unconfirmed : .text }
    /// The symbol inside the mark: on the held fill it is written in `heldText`, since text on the yellow
    /// cannot be read in either appearance.
    static func placeSymbol(_ lease: LeasePresentation) -> Palette {
        switch place(lease) { case .held: .heldText; case .unconfirmed: .unconfirmed; default: .text }
    }
    /// Inside the menu's large place (S-20) its word is written as its symbol is; the caption naming it and the
    /// work in it are in `heldText` on the held fill, and otherwise on the surface in the caption and text colours.
    static func placeCaption(_ lease: LeasePresentation) -> Palette { place(lease) == .held ? .heldText : .secondaryText }
    static func placeWork(_ lease: LeasePresentation) -> Palette { place(lease) == .held ? .heldText : .text }
    /// Every blocker stops new and waiting work (`AdmissionCoordinator.handle`), so each takes attention. The
    /// switch names every case, so a blocker Core adds has to be given its colour here before this builds.
    static func blocker(_ blocker: ReadinessBlocker) -> Palette {
        switch blocker {
        case .requirementsUnknown, .environmentMismatch, .capabilitiesUnavailable, .runtimeInventoryIncomplete,
             .toolsUnavailable, .storageUnavailable, .storageLow, .leaseUnavailable, .capacityOccupied,
             .pressure, .pressureUnknown, .externalPowerRequired, .powerUnknown, .sleeping, .presenceUnknown,
             .executionUserUnavailable, .paused, .draining: .attention
        }
    }
    /// A contact line: stale while contact is late or lost, otherwise the text colour. Since S-23 late and lost contact
    /// share one line, Last heard N s ago, in stale, as the menu's Out of contact status is; contact that is unknown
    /// is a record of what is known and stays neutral.
    static func contact(stale: Bool) -> Palette { stale ? .stale : .text }
    /// Whether readiness lets new work in: a line saying it is blocked takes attention.
    static func admission(blocked: Bool) -> Palette { blocked ? .attention : .text }
    /// The menu's one status (S-18): a problem, setup still to do and work refused take attention; lost contact is
    /// stale; the three that are a state of the simulator place are drawn as that place is. A Mac awaiting its first
    /// job requirements has nothing to repair, so it is written in text (S-54).
    static func status(_ status: MenuStatus) -> Palette {
        switch status {
        case .serviceProblem, .setup, .cannotTakeWork: .attention
        case .awaitingWork: .text
        case .outOfContact: .stale
        case .working, .eligible, .unconfirmed: place(status.place ?? .unknown)
        }
    }
}

/// One simulator place as a line: its words, and its symbol on a small rounded square, a Studio tile in
/// miniature (D-07). Held fills the square; free draws only its edge, so the surface shows through; a place
/// nothing confirms has its edge, symbol and words in the unconfirmed colour and is never drawn as free.
struct PlaceLabel: View {
    let words: String
    let symbol: String
    let lease: LeasePresentation
    /// The square's side and the width of a hollow square's edge, in points.
    static let side: CGFloat = 18, edge: CGFloat = 1.5
    init(words: String, symbol: String, lease: LeasePresentation) { self.words = words; self.symbol = symbol; self.lease = lease }
    /// A place whose occupancy nobody has observed.
    init(unknown words: String, symbol: String) { self.init(words: words, symbol: symbol, lease: .unknown) }
    var body: some View {
        Label {
            Text(words).foregroundStyle(Palette.placeWords(lease).color)
        } icon: {
            Image(systemName: symbol).imageScale(.small).foregroundStyle(Palette.placeSymbol(lease).color)
                .frame(width: Self.side, height: Self.side)
                .background { mark.accessibilityHidden(true) }
        }
    }
    @ViewBuilder private var mark: some View {
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        if Palette.place(lease) == .held {
            shape.fill(Palette.held.color)
        } else {
            shape.strokeBorder(Palette.place(lease).color, lineWidth: Self.edge)
        }
    }
}

/// The ground of the menu's large simulator place (S-20), the Studio tile at full size: the held fill; the free
/// outline with the surface inside; or, for a place nothing confirms, an unconfirmed edge hatched across inside, so
/// unknown is never drawn hollow as free is.
struct PlaceGround: View {
    let lease: LeasePresentation
    let fill: Double
    static let corner: CGFloat = 8, edge: CGFloat = 1.5
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        switch Palette.place(lease) {
        case .held, .freeOutline:
            if fill < 1 {
                shape.strokeBorder(Palette.freeOutline.color, lineWidth: Self.edge)
            }
            if fill > 0 {
                shape.fill(Palette.held.color)
                    .mask(alignment: .leading) { Rectangle().scaleEffect(x: fill, anchor: .leading) }
            }
        default:
            ZStack {
                Hatch().stroke(Palette.unconfirmed.color, lineWidth: Hatch.line).clipShape(shape)
                shape.strokeBorder(Palette.unconfirmed.color, lineWidth: Self.edge)
            }
        }
    }
}

/// Parallel lines rising to the right at 45 degrees, `spacing` points apart, across the whole rectangle.
struct Hatch: Shape {
    static let spacing: CGFloat = 8, line: CGFloat = 1.5
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += Self.spacing
        }
        return path
    }
}

/// A divider drawn in the hairline role, where the menu drew a system divider.
struct Hairline: View {
    var body: some View { Divider().overlay(Palette.hairline.color) }
}
