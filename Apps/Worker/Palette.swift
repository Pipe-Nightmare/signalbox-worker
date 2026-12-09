import AppKit
import SwiftUI

// The Studio app's palette in the Worker's menu (S-16, D-06). The roles, their colour-set names and every
// value are copied from `signalbox-control` S-26; the two repositories share no code. A test holds each set
// to the recorded copy of the Studio's values in the test bundle's `studio-palette.json`.
//
// The menu draws its surface, text, captions and dividers in these roles. The status roles are defined and
// unused: no Worker state gains a colour here (D-07 is S-17's).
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

/// A divider drawn in the hairline role, where the menu drew a system divider.
struct Hairline: View {
    var body: some View { Divider().overlay(Palette.hairline.color) }
}
