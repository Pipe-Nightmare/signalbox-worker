import AppKit
import Foundation
import SwiftUI
import SignalboxCore
import Testing
@testable import SignalboxWorker

// The Studio app's palette in the Worker's menu (S-16): every role resolves from this repository's own colour
// sets to exactly the value recorded from the Studio, the catalogue holds no palette set the record lacks, and
// the words drawn on the surface can be read. Since S-17 (D-07): the simulator place and the states that stop
// work are mapped to the Studio's status roles, as its own `ResourceRows` maps a lease, and those can be read.

private final class PaletteRecordBundle: NSObject {}
private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

/// The recorded copy of the Studio's palette, a resource of the test bundle only.
private struct Record: Decodable {
    struct Source: Decodable { let repository: String; let slice: String; let commit: String; let read: [String] }
    struct Role: Decodable { let role: String; let set: String; let dark: String; let light: String }
    let source: Source
    let colorSpace: String
    let roles: [Role]
    static func load() throws -> Record {
        let url = try #require(Bundle(for: PaletteRecordBundle.self).url(forResource: "studio-palette", withExtension: "json"))
        return try JSONDecoder().decode(Record.self, from: Data(contentsOf: url))
    }
}
private func value(_ hex: String) -> Palette.Value {
    let parts = stride(from: 1, to: 7, by: 2).map { offset -> Double in
        let start = hex.index(hex.startIndex, offsetBy: offset)
        return Double(Int(hex[start..<hex.index(start, offsetBy: 2)], radix: 16) ?? 0) / 255
    }
    return Palette.Value(red: parts[0], green: parts[1], blue: parts[2])
}
/// What a SwiftUI colour draws in one appearance, read back through AppKit.
private func drawn(_ colour: Color, dark: Bool) throws -> Palette.Value {
    let appearance = try #require(NSAppearance(named: dark ? .darkAqua : .aqua))
    var seen: NSColor?
    appearance.performAsCurrentDrawingAppearance { seen = NSColor(colour).usingColorSpace(.sRGB) }
    let colour = try #require(seen)
    return Palette.Value(red: Double(colour.redComponent), green: Double(colour.greenComponent), blue: Double(colour.blueComponent))
}

@Suite @MainActor struct PaletteTests {
    @Test func everyRecordedRoleResolvesToItsRecordedValueAndTheCatalogueHoldsNoOther() throws {
        let record = try Record.load()
        #expect(record.source.repository == "signalbox-control" && record.source.slice == "S-26" && record.colorSpace == "sRGB")
        #expect(record.source.commit.count == 40 && record.source.commit.allSatisfy(\.isHexDigit) && !record.source.read.isEmpty)
        // The roles that landed in the Studio are the set, in its order: eleven, `heldText` among them.
        #expect(record.roles.map(\.role) == Palette.allCases.map(\.rawValue) && Palette.allCases.count == 11)
        for entry in record.roles {
            let role = try #require(Palette(rawValue: entry.role))
            #expect(role.assetName == entry.set, Comment(rawValue: entry.role))
            #expect(role.value(dark: true)?.hex == entry.dark, Comment(rawValue: entry.role + " dark"))
            #expect(role.value(dark: false)?.hex == entry.light, Comment(rawValue: entry.role + " light"))
            // What a view draws is the catalogue's value, in each appearance.
            #expect(try drawn(role.color, dark: true).hex == entry.dark && drawn(role.color, dark: false).hex == entry.light, Comment(rawValue: entry.role))
        }
        // The catalogue holds one colour set a role and no other palette set; the logo, the menu bar image and
        // the icon are not colour sets, and no accent colour set was added.
        let catalogue = repository.appendingPathComponent("Resources/Assets.xcassets")
        let sets = try FileManager.default.contentsOfDirectory(atPath: catalogue.path).filter { $0.hasSuffix(".colorset") }
        #expect(Set(sets) == Set(record.roles.map { $0.set + ".colorset" }), "\(sets)")
        // Each set has a default (light) and a dark value and no other variant, written in sRGB, opaque, as recorded.
        func written(_ entry: [String: Any]) throws -> String {
            let colour = try #require(entry["color"] as? [String: Any])
            #expect(colour["color-space"] as? String == "srgb")
            let parts = try #require(colour["components"] as? [String: String])
            #expect(parts["alpha"] == "1.000")
            return "#" + (try ["red", "green", "blue"].map { try #require(parts[$0]).replacingOccurrences(of: "0x", with: "") }).joined()
        }
        for entry in record.roles {
            let file = catalogue.appendingPathComponent(entry.set + ".colorset/Contents.json")
            let contents = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            let colours = try #require(contents["colors"] as? [[String: Any]])
            #expect(colours.count == 2, Comment(rawValue: entry.set))
            let light = try #require(colours.first { $0["appearances"] == nil }, Comment(rawValue: entry.set))
            let dark = try #require(colours.first { ($0["appearances"] as? [[String: String]]) == [["appearance": "luminosity", "value": "dark"]] },
                                    Comment(rawValue: entry.set))
            #expect(try written(light) == entry.light && written(dark) == entry.dark, Comment(rawValue: entry.set))
        }
    }

    @Test func darkIsTheStudiosNearBlackSurfaceAndItsYellow() {
        // Whatever the record says, these two are the brand's.
        #expect(Palette.surface.value(dark: true)?.hex == "#111315")
        #expect(Palette.held.value(dark: true)?.hex == "#FFD400")
        #expect(Palette.surface.assetName == "PaletteSurface" && Palette.secondaryText.assetName == "PaletteSecondaryText")
    }

    @Test func aNameWithNoColourSetResolvesToNothing() {
        for dark in [true, false] {
            #expect(Palette.value(named: "PaletteNoSuchRole", dark: dark) == nil)
            #expect(Palette.value(named: "", dark: dark) == nil)
            // The build setting names an accent colour; the catalogue holds none, so system controls keep theirs.
            #expect(Palette.value(named: "AccentColor", dark: dark) == nil)
        }
        #expect(Palette(rawValue: "noSuchRole") == nil && !Palette.allCases.map(\.assetName).contains("PaletteNoSuchRole"))
    }

    @Test func wordsOnTheSurfaceCanBeRead() throws {
        // The measure itself: black on white is 21 to 1, and a colour on itself is 1 to 1.
        #expect(abs(value("#000000").contrast(with: value("#FFFFFF")) - 21) < 0.001)
        #expect(abs(value("#111315").contrast(with: value("#111315")) - 1) < 0.001)
        #expect(value("#111315").hex == "#111315" && Palette.Value(red: 1.2, green: -0.1, blue: 0.5).hex == "#FF0080")
        let review = try String(contentsOf: repository.appendingPathComponent("docs/REVIEW.md"), encoding: .utf8)
        for dark in [true, false] {
            let surface = try #require(Palette.surface.value(dark: dark)), text = try #require(Palette.text.value(dark: dark))
            let held = try #require(Palette.held.value(dark: dark)), heldText = try #require(Palette.heldText.value(dark: dark))
            let secondary = try #require(Palette.secondaryText.value(dark: dark))
            #expect(text.contrast(with: surface) >= Palette.minimumContrast, "\(dark)")
            #expect(heldText.contrast(with: held) >= Palette.minimumContrast, "\(dark)")
            // Captions are not forced to a ratio: theirs is written down for Greg to read.
            let ratio = String(format: "%.1f to 1", secondary.contrast(with: surface))
            #expect(review.contains(ratio), "docs/REVIEW.md does not give \(ratio) for secondary text, \(dark ? "dark" : "light")")
        }
    }

    @Test func thePlaceIsDrawnAsTheStudioDrawsALease() throws {
        let leases: [LeasePresentation] = [.occupied, .available, .unknown, .conflicting]
        #expect(leases.map(Palette.place) == [.held, .freeOutline, .unconfirmed, .unconfirmed])
        // The held colour fills the mark and never colours words or the symbol: a held line is written in text,
        // its symbol in the colour written on the held fill.
        #expect(leases.map(Palette.placeWords) == [.text, .text, .unconfirmed, .unconfirmed])
        #expect(leases.map(Palette.placeSymbol) == [.heldText, .text, .unconfirmed, .unconfirmed])
        #expect(!leases.contains { Palette.placeWords($0) == .held || Palette.placeSymbol($0) == .held })
        // The occupancy line carries the admission panel's own symbols for held, free and unknown.
        #expect(leases.map(ReadinessView.occupancySymbol) == ["lock.fill", "lock.open", "questionmark.circle", "questionmark.circle"])
        // The admission panel's place: held while a current snapshot counts a reservation, free while a current
        // one counts none, unconfirmed whenever it is not current, whatever it last counted.
        let competing = try AdmissionFixture.replay("competing").snapshot, empty = try AdmissionFixture.replay("unknown").snapshot
        #expect(competing.current && competing.reserved == 1 && AdmissionView.place(competing) == .occupied)
        #expect(empty.current && empty.reserved == 0 && AdmissionView.place(empty) == .available)
        var lost = competing; lost.current = false
        var lostEmpty = empty; lostEmpty.current = false
        #expect(AdmissionView.place(lost) == .unknown && AdmissionView.place(lostEmpty) == .unknown)
    }

    @Test func everyBlockerStopsNewWorkAndTakesAttention() {
        // Every blocker Core reports stops new and waiting work, `paused`, `draining` and `capacityOccupied`
        // included, so none may fall neutral; a blocker Core adds fails to build until it is given a colour.
        #expect(ReadinessBlocker.allCases.count == 18)
        for blocker in ReadinessBlocker.allCases { #expect(Palette.blocker(blocker) == .attention, "\(blocker)") }
        #expect(Palette.admission(blocked: true) == .attention && Palette.admission(blocked: false) == .text)
        // Late contact is stale; contact that is current, unavailable or unknown is not coloured.
        #expect(Palette.contact(stale: true) == .stale && Palette.contact(stale: false) == .text)
    }

    @Test func theStatusColoursCanBeRead() throws {
        let review = try String(contentsOf: repository.appendingPathComponent("docs/REVIEW.md"), encoding: .utf8)
        for dark in [true, false] {
            let surface = try #require(Palette.surface.value(dark: dark))
            // Words and symbols are written in these three, so each is held to the floor for text.
            for role in [Palette.unconfirmed, .stale, .attention] {
                let ratio = try #require(role.value(dark: dark)).contrast(with: surface)
                #expect(ratio >= Palette.minimumContrast, "\(role) \(dark ? "dark" : "light"): \(ratio)")
            }
            let held = try #require(Palette.held.value(dark: dark))
            #expect(try #require(Palette.heldText.value(dark: dark)).contrast(with: held) >= Palette.minimumContrast)
            // Text on the yellow cannot be read in dark; that is why the held symbol is written in heldText.
            if dark { #expect(try #require(Palette.text.value(dark: true)).contrast(with: held) < 3) }
            // The free edge and the held fill are shapes, not words: their ratios are written down, not forced.
            for role in [Palette.freeOutline, .held] {
                let ratio = String(format: "%.1f to 1", try #require(role.value(dark: dark)).contrast(with: surface))
                #expect(review.contains(ratio), "docs/REVIEW.md does not give \(ratio) for \(role), \(dark ? "dark" : "light")")
            }
        }
    }
}
