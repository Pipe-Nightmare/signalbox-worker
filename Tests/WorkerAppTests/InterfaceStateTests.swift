import Foundation
import AppKit
import SwiftUI
import SignalboxCore
import Testing
@testable import SignalboxWorker

/// An owned scratch area for the replays and for the files the launcher's export writes.
private final class Scratch {
    let root: String
    init() throws {
        // Storage roots must be canonical and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-interface-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
}

/// One thing VoiceOver is given in a drawn view: a heading, a line of text, a button, a field or a switch.
private struct Element: Equatable, CustomStringConvertible {
    let role: String
    let label: String
    let value: String
    let help: String
    let enabled: Bool
    let frame: NSRect
    /// What it says: a heading or a control by its label, a line of text by its value.
    var text: String { label.isEmpty ? value : label }
    var description: String { role + " “" + text + "”" + (enabled ? "" : " (off)") }
}

/// Reads the drawn view itself, through the same accessibility calls an assistive client makes. This is the
/// real composition after layout, with hidden decoration left out, and not a model of it.
@MainActor private enum Reader {
    /// SwiftUI builds what it tells assistive clients only once one has asked for it.
    static func switchOn() {
        // The attribute an assistive client sets has no typed setter, so it is set by name.
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
    }
    private static func string(_ object: NSObject, _ key: String) -> String {
        guard object.responds(to: NSSelectorFromString(key)), let value = object.value(forKey: key) else { return "" }
        return (value as? String) ?? (value as? NSAttributedString)?.string ?? "\(value)"
    }
    static func elements(_ root: Any) -> [Element] {
        guard let object = root as? NSObject else { return [] }
        var found: [Element] = []
        let role = string(object, "accessibilityRole")
        // A short-display scroll bar and its arrows and pages are the system's own, unnamed by design (S-53).
        if role == "AXScrollBar" { return [] }
        if !role.isEmpty, role != "AXGroup" {
            let enabled = object.responds(to: NSSelectorFromString("isAccessibilityEnabled")) ? (object.value(forKey: "isAccessibilityEnabled") as? Bool) ?? true : true
            let frame = object.responds(to: NSSelectorFromString("accessibilityFrame")) ? (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero : .zero
            // A menu button may give its name as a title rather than a label (S-49).
            let label = string(object, "accessibilityLabel")
            found.append(Element(role: role, label: label.isEmpty ? string(object, "accessibilityTitle") : label, value: string(object, "accessibilityValue"),
                                 help: string(object, "accessibilityHelp"), enabled: enabled, frame: frame))
        }
        let children = object.responds(to: NSSelectorFromString("accessibilityChildren")) ? (object.value(forKey: "accessibilityChildren") as? [Any]) ?? [] : []
        for child in children { found += elements(child) }
        return found
    }
    /// Presses the first button labelled `label`, as an assistive client does. False when there is none.
    static func press(_ root: Any, _ label: String) -> Bool {
        guard let object = root as? NSObject else { return false }
        if string(object, "accessibilityRole") == "AXButton", string(object, "accessibilityLabel") == label,
           object.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
            return (object.value(forKey: "accessibilityPerformPress") as? Bool) ?? true
        }
        let children = object.responds(to: NSSelectorFromString("accessibilityChildren")) ? (object.value(forKey: "accessibilityChildren") as? [Any]) ?? [] : []
        return children.contains { press($0, label) }
    }
}

/// One export as the launcher made it: the picture, the state record, and what the drawn view said.
private struct Drawn {
    let elements: [Element]
    let size: NSSize
    let image: NSBitmapImageRep
    let png: Data
    let record: Data
    var texts: [String] { elements.map(\.text) }
    func has(_ text: String) -> Bool { texts.contains(text) }
    func mentions(_ part: String) -> Bool { texts.contains { $0.contains(part) } }
    func all(_ role: String) -> [Element] { elements.filter { $0.role == role } }
    var headings: [String] { all("AXHeading").map(\.text) }
    var buttons: Set<String> { Set(all("AXButton").map(\.label)) }
    func button(_ label: String) -> Element? { all("AXButton").first { $0.label == label } }
    /// Nothing drawn reaches past the panel's edge. In a short-display picture (S-53) a line the scroll area cuts off
    /// may run past it, but only inside the scroll area: never over the footer, the heading or the edge.
    var fits: Bool {
        let panel = NSRect(origin: .zero, size: size).insetBy(dx: -0.5, dy: -0.5)
        let area = elements.first { $0.role == "AXScrollArea" }?.frame.insetBy(dx: -0.5, dy: -0.5)
        return elements.allSatisfy { element in
            let frame = element.frame
            guard frame.minX >= panel.minX && frame.maxX <= panel.maxX else { return false }
            if frame.minY >= panel.minY && frame.maxY <= panel.maxY { return true }
            // Past the panel's top or bottom only as scrolled content: within the scroll area's width and cut by its edge.
            guard let area else { return false }
            return frame.minX >= area.minX && frame.maxX <= area.maxX && (frame.minY < area.minY || frame.maxY > area.maxY)
        }
    }
}

/// How wide a kind of panel is drawn: both menus are 290 points since S-24, every other panel 440.
private func width(_ kind: ReviewKind) -> CGFloat { [.menu, .service, .place].contains(kind) ? MenuFooter.width : 440 }

@MainActor private func state(_ stem: String) throws -> ReviewState { try #require(InterfaceReview.states.first { $0.stem == stem }, "no state named \(stem)") }

/// Draws one state through the launcher's own arguments and export, and reads the view it drew.
@MainActor private func draw(_ state: ReviewState, language: String = "en", dark: Bool = false, in scratch: Scratch, also: ((NSView) -> Void)? = nil) async throws -> Drawn {
    Reader.switchOn()
    let stem = scratch.root + "/drawn-" + UUID().uuidString
    var elements: [Element] = [], size = NSSize.zero
    NativePairingCapture.inspector = { view in elements = Reader.elements(view); size = view.frame.size; also?(view) }
    defer { NativePairingCapture.inspector = nil; for kind in [".png", ".json"] { try? FileManager.default.removeItem(atPath: stem + kind) } }
    try await WorkerOptions.parse(state.arguments(scratch: scratch.root) + ["--language", language, "--appearance", dark ? "dark" : "light",
                                                                           "--capture", stem + ".png", "--state", stem + ".json"]).exportAll()
    let png = try Data(contentsOf: URL(fileURLWithPath: stem + ".png"))
    return Drawn(elements: elements, size: size, image: try #require(NSBitmapImageRep(data: png)), png: png,
                 record: try Data(contentsOf: URL(fileURLWithPath: stem + ".json")))
}

/// The section headings each kind of panel always carries, under the words that say it is a fixture.
private func sections(_ kind: ReviewKind) -> [String] {
    switch kind {
    case .menu: ["Signalbox Worker"]
    // Since S-18 the real menu opens on this Mac's name, or the app's own before the service has said it.
    // Since S-47 its readiness section is drawn only for contact that is late, lost or unknown.
    case .service, .place: []
    // The Settings window's four sections, in order (S-22).
    case .settings: WorkerSettingsView.sections
    case .pairing: []
    case .readiness: ["Readiness"]
    case .admission: ["Simulator admission"]
    case .artifact: ["Artifact transfer"]
    case .execution: ["Unit partition attempt"]
    case .receipt: ["Unit partition attempt", "Evidence receipt"]
    case .recovery: ["Unit partition attempt", "Recovery"]
    case .controls: ["Worker controls"]
    case .drain: ["Worker controls", "Unit partition attempt"]
    }
}

private final class SnapshotBox: ObservableObject {
    @Published var snapshot: PairingSnapshot
    init(_ snapshot: PairingSnapshot) { self.snapshot = snapshot }
}
private struct PairingHost: View {
    @ObservedObject var box: SnapshotBox
    var body: some View { PairingView(snapshot: box.snapshot, language: "en").padding(20).frame(width: 440, alignment: .leading) }
}
@MainActor private func textFields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(textFields) }

private let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
/// How far, in steps of 255 in any channel, a drawn pixel may sit from the palette value it was drawn in.
/// Measured, not assumed: the export renders into a device-RGB bitmap, and on this build Mac a palette value read
/// back from the picture's own bytes in the picture's own colour space comes back within this.
private let pixelTolerance = 1
private func steps(_ one: Palette.Value, _ other: Palette.Value) -> Int {
    [abs(one.red - other.red), abs(one.green - other.green), abs(one.blue - other.blue)].map { Int(($0 * 255).rounded()) }.max() ?? 0
}
/// One pixel of a drawn picture as sRGB, from the picture's own bytes in its own colour space.
private func pixel(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> Palette.Value {
    try #require(image.bitsPerSample == 8 && image.samplesPerPixel >= 3 && !image.isPlanar)
    let data = try #require(image.bitmapData)
    let offset = y * image.bytesPerRow + x * image.samplesPerPixel
    var parts = [CGFloat(data[offset]) / 255, CGFloat(data[offset + 1]) / 255, CGFloat(data[offset + 2]) / 255, 1]
    let colour = try #require(NSColor(colorSpace: image.colorSpace, components: &parts, count: 4).usingColorSpace(.sRGB))
    return Palette.Value(red: Double(colour.redComponent), green: Double(colour.greenComponent), blue: Double(colour.blueComponent))
}
/// A palette role's value as the picture's own colour space stores it, in bytes.
private func stored(_ role: Palette, dark: Bool, in image: NSBitmapImageRep) throws -> [Double] {
    let wanted = try #require(role.value(dark: dark))
    let colour = try #require(NSColor(srgbRed: wanted.red, green: wanted.green, blue: wanted.blue, alpha: 1).usingColorSpace(image.colorSpace))
    return [colour.redComponent, colour.greenComponent, colour.blueComponent].map { Double($0) * 255 }
}
/// Where in a picture a palette role was drawn on the surface: each pixel within the tolerance of the role mixed
/// with the surface, covering at least `coverage` of the pixel. A coverage of 1 is the role itself. Captions need
/// less: their strokes are thinner than two pixels and never cover one whole, so a caption's brightest pixels
/// stop a few steps short of its colour (measured: `#969CA4` drawn for `#9BA1A8`, dark). The mix keeps the
/// role's own tint, so text in the text colour, which is neutral, is not taken for a caption.
/// `on` names what the role is drawn on, the surface unless said otherwise (a symbol on the held fill).
private func pixels(_ image: NSBitmapImageRep, of role: Palette, on base: Palette = .surface, dark: Bool, coverage: Double = 1, band: Range<Int>? = nil) throws -> [(x: Int, y: Int)] {
    let target = try stored(role, dark: dark, in: image), ground = try stored(base, dark: dark, in: image)
    let span = (0..<3).map { target[$0] - ground[$0] }, length = span.reduce(0) { $0 + $1 * $1 }
    let data = try #require(image.bitmapData)
    // The same drawing is checked for several roles. Keep the channel arithmetic
    // scalar so the scan allocates only for matches, not for every pixel.
    let (r, g, b) = (ground[0], ground[1], ground[2])
    let (dr, dg, db) = (span[0], span[1], span[2])
    let tolerance = Double(pixelTolerance) + 0.5
    let width = image.pixelsWide, stride = image.samplesPerPixel, rowBytes = image.bytesPerRow
    var found: [(x: Int, y: Int)] = []
    for y in band ?? (0..<image.pixelsHigh) {
        let row = data.advanced(by: y * rowBytes)
        for x in 0..<width {
            let offset = x * stride
            let red = Double(row[offset]), green = Double(row[offset + 1]), blue = Double(row[offset + 2])
            let covered: Double
            if coverage >= 1 {
                covered = 1
            } else {
                let projection = (red - r) * dr + (green - g) * dg + (blue - b) * db
                covered = min(1, projection / length)
            }
            guard covered >= coverage,
                  abs(red - (r + covered * dr)) <= tolerance,
                  abs(green - (g + covered * dg)) <= tolerance,
                  abs(blue - (b + covered * db)) <= tolerance else { continue }
            found.append((x, y))
        }
    }
    return found
}

/// The pixel rows a drawn line covers. Its frame is in the offscreen window's own coordinates, whose origin is
/// at the bottom left, and the picture's rows run down from the top at two pixels to the point.
private func rows(_ element: Element, in drawn: Drawn) -> Range<Int> {
    let top = Int(((drawn.size.height - element.frame.maxY) * 2).rounded(.down)), bottom = Int(((drawn.size.height - element.frame.minY) * 2).rounded(.up))
    return max(0, top)..<max(max(0, top), min(drawn.image.pixelsHigh, bottom))
}
/// Every line that says exactly these words.
private func lines(_ drawn: Drawn, _ words: String) -> [Element] { drawn.elements.filter { $0.text == words } }
/// The pixel row under the real menu's header: its one status word and the mark beside it, with a margin for the
/// mark, which is taller than the word. Since S-47 the menu has no caption under the header to measure from.
@MainActor private func belowStatus(_ drawn: Drawn) throws -> Int {
    let words = Set(MenuStatus.allCases.map(\.key))
    let status = try #require(drawn.elements.first { words.contains($0.text) }, "\(drawn.texts)")
    return rows(status, in: drawn).upperBound + 12
}
/// Where the real menu's one status word is in what it says.
private func statusIndex(_ said: [String]) throws -> Int {
    let words = Set(MenuStatus.allCases.map(\.key))
    return try #require(said.firstIndex { words.contains($0) }, "\(said)")
}
/// How many pixels in a line's rows are drawn in a role, words found by their tint as captions are.
private func inked(_ drawn: Drawn, _ line: Element, _ role: Palette, dark: Bool) throws -> Int {
    let band = rows(line, in: drawn)
    return try pixels(drawn.image, of: role, dark: dark, coverage: 0.6, band: band).count
}
/// The smallest box holding a set of pixels.
private struct Box {
    let minX: Int, maxX: Int, minY: Int, maxY: Int
    init?(_ points: [(x: Int, y: Int)]) {
        guard let first = points.first else { return nil }
        var box = (first.x, first.x, first.y, first.y)
        for point in points { box = (min(box.0, point.x), max(box.1, point.x), min(box.2, point.y), max(box.3, point.y)) }
        (minX, maxX, minY, maxY) = box
    }
    var width: Int { maxX - minX + 1 }
    var height: Int { maxY - minY + 1 }
    /// A square about the place mark's side, at two pixels to the point.
    var isTheMark: Bool { abs(width - height) <= 3 && abs(width - Int(PlaceLabel.side * 2)) <= 3 }
}

/// The readiness panel's occupancy captions drawn in a picture, leaving out the line a held place's blocker draws in
/// the same words as the held caption. Since S-21 the real menu lists that blocker only when its list is open.
private func occupancyLines(_ drawn: Drawn) -> [String] {
    let captions = ["Simulator capacity occupied", "Simulator capacity observed available", "Occupancy unknown"]
    var said = drawn.texts.filter { captions.contains($0) }
    if let blocker = said.firstIndex(of: ReadinessBlocker.capacityOccupied.label) { said.remove(at: blocker) }
    return said
}

@Suite(.serialized) @MainActor struct InterfaceStateTests {
    private let scratch: Scratch
    init() throws { scratch = try Scratch() }

    @Test func theReviewSetNamesEveryFixtureOnceAndClaimsNoApproval() throws {
        for kind in ReviewKind.allCases {
            let shown = InterfaceReview.states.filter { $0.kind == kind }.map(\.fixture)
            #expect(shown.sorted() == kind.names.sorted(), "\(kind) shows \(shown), holds \(kind.names)")
        }
        #expect(Set(InterfaceReview.states.map(\.stem)).count == InterfaceReview.states.count)
        // Each family is read together, in the order the families are declared, and none is empty.
        let order = InterfaceReview.states.map { ReviewFamily.allCases.firstIndex(of: $0.family) ?? -1 }
        #expect(order == order.sorted() && Set(order) == Set(ReviewFamily.allCases.indices))
        // The states the specification asks for by name.
        for named in ["idle", "busy", "paused", "draining", "stale", "offline", "setup-failure", "failed-attempt", "long-titles", "storage-permission"] {
            #expect(ReviewFamily(rawValue: named) != nil, "\(named)")
        }
        #expect(InterfaceReview.acceptance == "pending")
        let lines = InterfaceReview.plan().split(separator: "\n", omittingEmptySubsequences: false).dropLast()
        #expect(lines.count == InterfaceReview.states.count && InterfaceReview.plan().hasSuffix("\n"))
        for (line, state) in zip(lines, InterfaceReview.states) {
            #expect(line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
                    == [state.stem, state.family.rawValue, state.family.title, state.kind.rawValue, state.kind.option, state.fixture,
                        state.kind.scratchOption ?? "-", state.kind.labelKey, state.shows])
            // The index is written as a table and as a page, so a sentence must be plain in both.
            #expect(!state.shows.isEmpty && state.shows.allSatisfy { !"\t\n<>&|\"".contains($0) }, "\(state.stem)")
            #expect(try WorkerOptions.parse(state.arguments(scratch: scratch.root) + ["--capture", "/dev/null"]).capture == "/dev/null")
            #expect((state.kind.scratchOption == nil) == (state.arguments(scratch: scratch.root).count == 2))
        }
    }

    @Test func theLauncherRefusesWhatItCannotDraw() async throws {
        let refused = [["--controls-fixture", "stopped", "--controls-scratch", scratch.root], ["--controls-fixture", "paused"], ["--controls-scratch", scratch.root],
                       ["--controls-fixture", "paused", "--controls-scratch", "relative"], ["--service-fixture", "installed"], ["--review-plan", "json"],
                       ["--review-plan", "tsv", "--capture", "/dev/null"], ["--fixture", "busy"], ["--settings-fixture", "connected-busy"]]
        for arguments in refused { #expect(throws: WorkerOptions.Invalid.self, "\(arguments)") { try WorkerOptions.parse(arguments) } }
        #expect(try WorkerOptions.parse(["--review-plan", "tsv"]).reviewPlan)
        #expect(try !WorkerOptions.parse(["--fixture", "idle"]).reviewPlan)
        // The real menu has to ask its connection first, so only the waiting export draws it.
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--service-fixture", "connected", "--capture", "/dev/null"]).export() }
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--settings-fixture", "connected", "--capture", "/dev/null"]).export() }
        await #expect(throws: WorkerOptions.Invalid.self) { _ = try await SettingsFixture.connection("connected-busy") }
        #expect(SettingsFixture.names.compactMap(SettingsFixture.service).allSatisfy(ServiceMenuFixture.names.contains) && SettingsFixture.service("paired") == nil)
        try await WorkerOptions.parse(["--service-fixture", "connected"]).exportAll()
        try await WorkerOptions.parse(["--service-fixture", "connected", "--capture", "/dev/null"]).exportAll()
        try await WorkerOptions.parse(["--controls-fixture", "paused", "--controls-scratch", scratch.root, "--language", "de", "--appearance", "dark", "--capture", "/dev/null"]).exportAll()
        #expect(throws: (any Error).self) { try ControlsFixture.run("stopped", scratch: URL(fileURLWithPath: scratch.root)) }
        #expect(throws: (any Error).self) { try ControlsFixture.run("paused", scratch: URL(fileURLWithPath: scratch.root + "/missing")) }
        await #expect(throws: WorkerOptions.Invalid.self) { _ = try await ServiceMenuFixture.connection("installed") }
        #expect(ControlsFixture.source("stopped") == nil && ServiceMenuFixture.registration("installed") == nil)
    }

    @Test func pausedAndDrainingAreTakenFromInsideTheRecordedRun() throws {
        let url = URL(fileURLWithPath: scratch.root)
        let working = try ControlsFixture.run("working", scratch: url), paused = try ControlsFixture.run("paused", scratch: url)
        let draining = try ControlsFixture.run("draining", scratch: url)
        #expect(working.status.phase == .accepting && working.status.activeAttempt != nil && working.answer == nil)
        #expect(Set(WorkerControlsView.offered(working.status)) == [.pause, .stopAfterCurrentWork, .stopCurrentWork])
        #expect(paused.status.phase == .paused && paused.status.activeAttempt != nil && paused.status.recorded && paused.answer == .blocked)
        #expect(Set(WorkerControlsView.offered(paused.status)) == [.resume, .stopAfterCurrentWork, .stopCurrentWork])
        #expect(draining.status.phase == .draining && draining.status.activeAttempt != nil && draining.answer == .blocked)
        #expect(draining.status.holds.contains(.attemptRunning))
        #expect(Set(WorkerControlsView.offered(draining.status)) == [.resume, .stopCurrentWork])
        for moment in [working, paused, draining] {
            #expect(!moment.executionEnabled && !moment.xcodeInvoked && !moment.processSignalled && !moment.serviceStopped)
            #expect(try JSONDecoder().decode(ControlsFixture.Moment.self, from: JSONEncoder().encode(moment)) == moment)
            #expect(ControlsFixture.source(moment.fixture)?.step == moment.step)
        }
        // Each replay cleans up after itself, as the drain fixtures do.
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: scratch.root)) ?? []).isEmpty)
        // The finished replays never end paused or draining with work in hand; that is why the moments exist.
        let ended = try DrainFixture.run("pause", scratch: url)
        #expect(ended.status.phase == .stopped && ended.status.activeAttempt == nil)
        // Watching a replay changes nothing it reports.
        #expect(try DrainFixture.run("drain", scratch: url) { _, _ in }.steps == DrainFixture.run("drain", scratch: url).steps)
    }

    @Test func theRealMenuIsShownInEachStateItsServiceCanBeIn() async throws {
        let expected: [(String, ServiceRegistration, String, MenuStatus, String)] = [
            // A service still to install or allow is setup step 1 since S-19, not a service problem.
            ("not-installed", .missing, "Service not installed", .setup, "Unpaired"),
            ("approval-required", .approvalRequired, "Service approval required", .setup, "Unpaired"),
            ("unavailable", .unavailable, "Service configuration unavailable", .serviceProblem, "Unpaired"),
            ("connected", .enabled, "Service connected", .eligible, "Paired controller"),
            ("connected-no-identity", .enabled, "Service connected", .setup, "Worker identity required"),
            ("connected-unpaired", .enabled, "Service connected", .setup, "Unpaired"),
            // A Studio's request to pair, still to compare and since refused (S-50).
            ("connected-pending", .enabled, "Service connected", .setup, "Compare both Macs"),
            ("connected-refused", .enabled, "Service connected", .setup, "Pairing failed"),
            // A paired Mac at work, and one whose lease cannot be read (S-20).
            ("connected-busy", .enabled, "Service connected", .working, "Paired controller"),
            ("connected-lease-unknown", .enabled, "Service connected", .cannotTakeWork, "Paired controller"),
            // A paired Mac with three blockers, its list drawn open (S-21).
            ("connected-blocked", .enabled, "Service connected", .cannotTakeWork, "Paired controller"),
            // A paired Mac the Studio last heard from 35 seconds ago (S-23).
            ("connected-stale", .enabled, "Service connected", .outOfContact, "Paired controller"),
            ("connected-ready", .enabled, "Service connected", .eligible, "Paired controller"),
            ("connected-paused", .enabled, "Service connected", .cannotTakeWork, "Paired controller"),
            // Linked and idle before the Studio sends job requirements, then the same on battery (S-54).
            ("connected-awaiting", .enabled, "Service connected", .awaitingWork, "Paired controller"),
            ("connected-awaiting-blocked", .enabled, "Service connected", .cannotTakeWork, "Paired controller"),
            // A service whose recovery could not start, for each reason it gives (B-37).
            ("connected-recovery-folder", .enabled, "Service connected", .serviceProblem, "Paired controller"),
            ("connected-recovery-locked", .enabled, "Service connected", .serviceProblem, "Paired controller"),
            ("connected-recovery-unreadable", .enabled, "Service connected", .serviceProblem, "Paired controller"),
            ("connected-recovery-unknown", .enabled, "Service connected", .serviceProblem, "Paired controller"),
            // Since S-47 a transfer is work in hand, whatever the sampled report says of the place.
            ("work-transfer", .enabled, "Service connected", .working, "Paired controller"),
            ("work-testing", .enabled, "Service connected", .working, "Paired controller"),
            ("work-paused", .enabled, "Service connected", .working, "Paired controller"),
            ("work-resumed", .enabled, "Service connected", .working, "Paired controller"),
            ("work-result", .enabled, "Service connected", .eligible, "Paired controller"),
            ("work-draining", .enabled, "Service connected", .working, "Paired controller"),
            ("work-restarted", .enabled, "Service connected", .cannotTakeWork, "Paired controller"),
            ("work-stopped", .enabled, "Service connected", .eligible, "Paired controller"),
            // An immediate stop asked and not confirmed, and one withdrawn because the attempt changed (S-49).
            ("work-confirm-stop", .enabled, "Service connected", .working, "Paired controller"),
            ("work-stop-changed", .enabled, "Service connected", .working, "Paired controller")]
        #expect(expected.map(\.0) == ServiceMenuFixture.names)
        for (name, registration, status, shown, pairing) in expected {
            let connection = try await ServiceMenuFixture.connection(name)
            let record = ServiceMenuFixture.record(name, connection)
            #expect(record.fixture == name && record.registration == registration && record.status == status, "\(name)")
            #expect(record.menuStatus == shown && MenuStatus.of(connection) == shown, "\(name): \(record.menuStatus)")
            #expect(!record.executionEnabled && !record.serviceRegistered && record.readiness?.executionEnabled != true)
            #expect((record.session != nil) == (registration == .enabled) && (record.readiness != nil) == (registration == .enabled))
            #expect(record.pairing.status == pairing, "\(name): \(record.pairing.status)")
            let decoded = try JSONDecoder().decode(ServiceMenuFixture.Record.self, from: JSONEncoder().encode(record))
            #expect(decoded.status == status && decoded.menuStatus == shown)
        }
        // The stand-ins refuse everything a real system or service could be asked to change.
        let transport = PreviewServiceTransport(pairing: .init(status: "Unpaired"))
        #expect(try await transport.stopIfIdle() == false)
        await #expect(throws: (any Error).self) { _ = try await transport.pairing(action: "approve", payload: Data()) }
        transport.close()
        let registrar = PreviewServiceRegistration(status: .missing)
        #expect(throws: (any Error).self) { try registrar.register() }
        await #expect(throws: (any Error).self) { try await registrar.unregister() }
        let missing = try await ServiceMenuFixture.connection("not-installed")
        await missing.install()
        #expect(missing.label == "Service registration failed" && missing.session == nil)
        let connected = try await ServiceMenuFixture.connection("connected")
        await connected.stop()
        #expect(connected.label == "Active work prevents stopping" && connected.session != nil)
    }

    @Test func everyStateIsDrawnLabelledInBothAppearances() async throws {
        for state in InterfaceReview.states {
            let name = state.stem
            let light = try await draw(state, in: scratch), dark = try await draw(state, dark: true, in: scratch)
            let wide = Int(width(state.kind) * 2)
            #expect(light.image.pixelsWide == wide && dark.image.pixelsWide == wide && light.image.pixelsHigh > 300, "\(name)")
            #expect(light.png != dark.png && light.size == NSSize(width: width(state.kind), height: CGFloat(light.image.pixelsHigh) / 2), "\(name)")
            // The same things in the same order, whichever appearance. A replay makes fresh keys and hashes each
            // time it runs, so the two are compared by what each line is and by every heading and control.
            #expect(light.elements.map(\.role) == dark.elements.map(\.role) && light.headings == dark.headings && light.buttons == dark.buttons,
                    "\(name): \(Set(light.texts).symmetricDifference(dark.texts))")
            // Each line is said once. Selectable text used to be reported twice, the first copy switched off.
            let twice = light.all("AXStaticText").filter { !$0.enabled }
            #expect(twice.isEmpty, "\(name): \(twice)")
            // It says it is a fixture, and that it runs nothing, in words a person can see.
            #expect(light.has(state.kind.labelKey) && light.has("Execution disabled"), "\(name): \(light.texts)")
            for section in sections(state.kind) { #expect(light.headings.contains(section), "\(name) has no heading \(section): \(light.headings)") }
            #expect(!light.headings.isEmpty && light.fits, "\(name)")
            for control in light.elements where ["AXButton", "AXTextField", "AXCheckBox"].contains(control.role) {
                #expect(!control.label.isEmpty, "\(name): \(control)")
            }
            let record = try #require(try JSONSerialization.jsonObject(with: light.record) as? [String: Any], "\(name)")
            #expect(record["executionEnabled"] as? Bool != true, "\(name)")
        }
    }

    @Test func eachStateKeepsItsTitleStageOccupancyContactAndFailure() async throws {
        func shown(_ stem: String) async throws -> Drawn { try await draw(state(stem), in: scratch) }
        // Work title, stage, occupancy and contact.
        let active = try await shown("active")
        // Since S-24 the fixture menu, like the real one, says Not paired in its footer.
        for text in ["Fixture work", "signalbox-worker", "A fixture job reaches the native menu", "Testing", "Contact unknown", "Occupancy unknown", "Not paired"] {
            #expect(active.has(text), "\(text): \(active.texts)")
        }
        let long = try await shown("long-title")
        let title = try #require(((try JSONSerialization.jsonObject(with: long.record) as? [String: Any])?["accessibleTitles"] as? [String])?.first)
        #expect(title.count > 150 && long.has(title) && long.size.height > active.size.height)
        let idle = try await shown("idle"), unknown = try await shown("unknown")
        #expect(idle.has("Idle") && idle.has("No fixture jobs"))
        #expect(unknown.has("Unknown") && unknown.has("Observation unknown") && !unknown.has("Idle") && !unknown.has("No fixture jobs"), "\(unknown.texts)")
        let competing = try await shown("admission-competing")
        for text in ["Simulators reserved: 1", "Unit partition 1 of 2 — supplied title", "Reservation released", "Local simulator job", "Simulator reserved"] {
            #expect(competing.has(text), "\(text): \(competing.texts)")
        }

        // Paused and draining, with the work still in hand and only the controls that can do something.
        let working = try await shown("controls-working"), paused = try await shown("controls-paused"), draining = try await shown("controls-draining")
        #expect(working.has("Taking new work") && working.buttons == ["Pause new work", "Stop service after current work", "Stop current work"], "\(working.elements)")
        #expect(paused.has("New work paused") && paused.has("Recorded — a restart keeps it") && paused.has("Paused from this Mac"), "\(paused.texts)")
        #expect(paused.buttons == ["Resume", "Stop service after current work", "Stop current work"], "\(paused.buttons)")
        #expect(draining.has("Stopping after current work") && draining.has("Not stopped yet") && draining.has(DrainHold.attemptRunning.label), "\(draining.texts)")
        #expect(draining.buttons == ["Resume", "Stop current work"], "\(draining.buttons)")
        for drawn in [working, paused, draining] {
            #expect(drawn.mentions("Current work: unit-residual") && drawn.headings.contains("Requests from this Mac") == (drawn.buttons != working.buttons))
            // Each control says what it will do, to someone who cannot see the line under it.
            for button in drawn.all("AXButton") { #expect(button.enabled && button.help.count > 20, "\(button) \(button.help)") }
        }
        let held = try await shown("drain-stop-held")
        #expect(held.has("Stopping after current work") && held.has(DrainHold.placeHeld.label) && held.mentions("Attempt fenced"), "\(held.texts)")

        // Stale and out of contact: what was known stays, marked old, and is never redrawn as healthy.
        let stale = try await shown("readiness-stale"), gone = try await shown("readiness-unavailable"), ready = try await shown("readiness-capabilities")
        #expect(ready.has("Current observation") && ready.has("Environment eligible — execution disabled") && ready.mentions("Xcode 26.1"), "\(ready.texts)")
        // Since S-23 late and lost contact are one line each, naming the older contact's age.
        #expect(stale.has("Last heard 35 s ago") && gone.has("Last heard 65 s ago"), "\(stale.texts) \(gone.texts)")
        for drawn in [stale, gone] {
            #expect(drawn.has("Last-known work: Supplied work — retain during contact gaps") && drawn.mentions("Can't take work"), "\(drawn.texts)")
            #expect(!drawn.has("Current observation") && !drawn.has("Environment eligible — execution disabled"))
        }

        // Setup failures name what is missing.
        let runtime = try await shown("readiness-missing-runtime"), power = try await shown("readiness-power-loss"), lease = try await shown("readiness-lease-unknown")
        // Since S-21 New work blocked is the one line Can't take work.
        #expect(runtime.mentions("Can't take work") && runtime.has(ReadinessBlocker.environmentMismatch.label) && runtime.has("Simulator runtimes: 0"), "\(runtime.texts)")
        #expect(power.mentions("Can't take work") && power.has(ReadinessBlocker.externalPowerRequired.label), "\(power.texts)")
        #expect(lease.mentions("Can't take work") && lease.has(ReadinessBlocker.leaseUnavailable.label) && lease.has("Occupancy unknown"), "\(lease.texts)")
        let absent = try await shown("service-not-installed"), approval = try await shown("service-approval-required")
        let lost = try await shown("service-unavailable"), connected = try await shown("service-connected")
        // Since S-19 the registration line and Install service give way to step 1 where there is one.
        // Since S-24 Refresh service and the Quitting caption are gone, and the footer says Not paired.
        // Since S-50 a Mac before its service shows its setup with no readiness, which nothing has observed yet.
        #expect(!absent.has("Service not installed") && !absent.has("Unpaired") && !absent.has("Observation unknown") && !absent.has("Quitting closes only this menu"), "\(absent.texts)")
        #expect(absent.buttons == ["Install the service", "Settings…", "Quit menu (service keeps running)"], "\(absent.elements)")
        #expect(lost.buttons == ["Install service", "Settings…", "Quit menu (service keeps running)"] && lost.has("Service configuration unavailable") && lost.has("Not paired") && !lost.has("Unpaired"), "\(lost.elements)")
        #expect(!approval.has("Service approval required") && approval.buttons == ["Open Login Items", "Settings…", "Quit menu (service keeps running)"], "\(approval.elements)")
        // Since S-18 a connected service is the status's to say, not a line of its own.
        // Since S-47 a free place grants no permission: the admission line says what is known, and claims nothing else.
        #expect(!connected.has("Service connected") && connected.has("Eligible") && connected.has("Paired controller") && connected.has("Permission unknown")
                && !connected.has("Environment eligible — execution disabled"), "\(connected.texts)")
        // Since S-22 Unpair controller, Stop idle service, the battery switch and the session are in Settings.
        #expect(connected.buttons == ["Settings…", "Quit menu (service keeps running)"] && connected.all("AXCheckBox").isEmpty, "\(connected.elements)")
        #expect(!connected.mentions("Service session") && !connected.mentions(PreviewServiceTransport.session.sessionID.uuidString), "\(connected.texts)")
        let identity = try await shown("pairing-error"), unpaired = try await shown("pairing-unpaired"), pending = try await shown("pairing-pending"), approved = try await shown("pairing-approved")
        #expect(identity.has("Worker identity required") && identity.buttons == ["Create this Mac's identity"], "\(identity.elements)")
        #expect(unpaired.all("AXTextField").map(\.label) == ["Studio address", "Port"] && unpaired.button("Request pairing")?.enabled == false, "\(unpaired.elements)")
        #expect(pending.has("Compare both Macs") && pending.has("Verification code: 42274C48") && pending.buttons == ["Codes match — approve controller", "Cancel pairing"], "\(pending.elements)")
        // The other Mac's key says whose it is.
        #expect(pending.has("Controller: " + String(repeating: "a", count: 64)), "\(pending.texts)")
        #expect(approved.has("Paired controller") && approved.buttons == ["Unpair controller"])
        let refused = try await shown("execution-refused"), escape = try await shown("artifact-escape")
        #expect(refused.has("Order refused") && refused.has("Simulator UI tests are not enabled"), "\(refused.texts)")
        #expect(escape.has("Artifact refused") && escape.has("Path not allowed") && escape.has("Refused path: Fixture.app/DepLink"), "\(escape.texts)")

        // A failed attempt keeps the evidence of the failure.
        let failed = try await shown("execution-failed"), receipt = try await shown("receipt-failed"), none = try await shown("execution-inconclusive")
        // Since S-52 one count line and each failure once; the exit code and files wait under Details.
        #expect(failed.has("Tests failed") && failed.has("3 tests run · 2 passed · 1 failed") && failed.has("Fixture.app · FixtureTests/testKeepsItsTicket()")
                && !failed.has("Exit code: 1") && failed.button("Details")?.value == "Collapsed", "\(failed.texts)")
        #expect(receipt.has("Tests failed") && receipt.texts.filter { $0 == "Fixture.app · FixtureTests/testKeepsItsTicket()" }.count == 1 && receipt.has("Evidence complete"), "\(receipt.texts)")
        #expect(none.has("Unable to verify") && none.mentions("Checks not met") && !none.has("Tests passed"), "\(none.texts)")
        let disconnect = try await shown("recovery-disconnect"), quarantined = try await shown("recovery-quarantined"), interrupted = try await shown("receipt-interrupted")
        #expect(disconnect.mentions("Attempt fenced: ") && disconnect.has("Its result cannot count toward a gate") && disconnect.has("Receipt withheld — attempt no longer current"), "\(disconnect.texts)")
        #expect(quarantined.has("Capacity quarantined — cleanup not confirmed") && quarantined.has("Order refused: workerQuarantined") && quarantined.has("Cleanup not confirmed"), "\(quarantined.texts)")
        #expect(interrupted.has("Upload interrupted — evidence kept on this Mac") && interrupted.has("Evidence complete"), "\(interrupted.texts)")
    }

    @Test func menuBarIconsSpeakTheirStatusInTheDrawnPreview() async throws {
        for name in ["connected-ready", "connected-busy", "connected-paused", "connected"] {
            for language in WorkerStrings.languages {
                let drawn = try await draw(state("service-" + name), language: language, in: scratch)
                let record = try JSONDecoder().decode(ServiceMenuFixture.Record.self, from: drawn.record)
                let bar = try #require(record.menuBarStatus)
                // Since S-48 the label adds what the menu says beside the status, in the same language.
                #expect(drawn.all("AXImage").contains { $0.label.hasPrefix(bar.spoken(language)) }, "\(name) \(language): \(drawn.elements)")
                if language == "en" { #expect(drawn.all("AXImage").contains { $0.label == record.menuBarSpoken }, "\(name): \(drawn.elements)") }
            }
        }
    }

    @Test func aMacAwaitingWorkReadsNeutrallyInTheMenuBarAndEveryLanguage() async throws {
        let status = MenuStatus.awaitingWork.key, admission = AdmissionReading.awaitingKey
        let setupWords = [ReadinessBlocker.requirementsUnknown.label, BlockerAdvice.remedy(.requirementsUnknown), "Can't take work", "Allow work on battery",
                          "Setup", "Eligible", "Ready", "Contact unknown", "Controller contact unknown", "Full reconciliation required"]
        let connection = try await ServiceMenuFixture.connection("connected-awaiting")
        let record = ServiceMenuFixture.record("connected-awaiting", connection)
        // The report the menu reads is still blocked and ineligible; the readiness panel has nothing to add.
        #expect(record.readiness?.report?.blockers == [.requirementsUnknown] && record.readiness?.report?.eligible == false && record.readiness?.executionEnabled == false)
        #expect(!ReadinessView.hasMenuLines(connection.readiness))
        // The bar is never Ready: the symbol of a connected idle Mac that may not run work, and the menu's status said.
        let idle = ServiceMenuFixture.record("connected", try await ServiceMenuFixture.connection("connected"))
        #expect(record.menuBarStatus == .unavailable && record.menuBarStatus?.symbol == idle.menuBarStatus?.symbol)
        #expect(MenuBarStatus.of(connection, simulateEnabled: true) == .unavailable)
        #expect(record.menuBarSpoken == "Signalbox Worker — Unavailable · Connected — awaiting work")
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            let drawn = try await draw(state("service-connected-awaiting"), dark: dark, in: scratch)
            let said = drawn.elements.filter { $0.role != "AXImage" }.map(\.text)
            // The status, then the free place, then the one admission line, each said once.
            let order = [status, "Simulator", admission].map { said.firstIndex(of: $0) }
            #expect(order.allSatisfy { $0 != nil } && order.compactMap { $0 } == order.compactMap { $0 }.sorted(), "\(look): \(said)")
            #expect(lines(drawn, status).count == 1 && lines(drawn, admission).count == 1, "\(look): \(said)")
            // No warning, issue count, setup advice or Ready claim, and nothing in attention or stale.
            for words in setupWords { #expect(!drawn.has(words), "\(look): \(words) in \(said)") }
            #expect(!drawn.mentions("more issue") && !drawn.mentions("Clears when"), "\(look): \(said)")
            #expect(try inked(drawn, try #require(lines(drawn, status).first), .attention, dark: dark) == 0, "\(look)")
            #expect(try inked(drawn, try #require(lines(drawn, admission).first), .attention, dark: dark) == 0, "\(look)")
            // Under the header, which keeps the logo, nothing is drawn in attention or stale.
            let below = try belowStatus(drawn)..<drawn.image.pixelsHigh
            #expect(try pixels(drawn.image, of: .attention, dark: dark, coverage: 0.6, band: below).count < 10, "\(look)")
            #expect(try pixels(drawn.image, of: .stale, dark: dark, coverage: 0.6, band: below).count < 10, "\(look)")
            // The bar's spoken label is the record's.
            #expect(drawn.all("AXImage").contains { $0.label == record.menuBarSpoken }, "\(look): \(drawn.elements)")
            // The same Mac on battery keeps its warning: the power blocker in attention, with its remedy and button.
            let blocked = try await draw(state("service-connected-awaiting-blocked"), dark: dark, in: scratch)
            let lead = try #require(lines(blocked, ReadinessBlocker.externalPowerRequired.label).first, "\(look): \(blocked.texts)")
            #expect(try inked(blocked, lead, .attention, dark: dark) >= 20, "\(look)")
            #expect(blocked.has(BlockerAdvice.remedy(.externalPowerRequired)) && blocked.button("Allow work on battery") != nil && blocked.button("1 more issue") != nil, "\(look): \(blocked.texts)")
            #expect(!blocked.has(status) && !blocked.has(admission) && blocked.has("Can't take work"), "\(look): \(blocked.texts)")
        }
        // Every language says the status and the line in its own words, aloud as drawn, and never a setup warning.
        var words: Set<String> = [], said: Set<String> = []
        for language in WorkerStrings.languages {
            let drawn = try await draw(state("service-connected-awaiting"), language: language, in: scratch)
            let shown = WorkerStrings.text(status, language), line = WorkerStrings.text(admission, language)
            #expect(drawn.has(shown) && drawn.has(line), "\(language): \(drawn.texts)")
            #expect(language == "en" || (shown != status && line != admission && !drawn.has(status) && !drawn.has(admission)), "\(language): \(drawn.texts)")
            for key in setupWords { #expect(!drawn.has(WorkerStrings.text(key, language)), "\(language): \(key) in \(drawn.texts)") }
            #expect(BlockerAdvice.more(1, language).map(drawn.has) == false, "\(language): \(drawn.texts)")
            let spoken = MenuBarReading.of(connection).spoken(language)
            #expect(spoken == MenuBarStatus.unavailable.spoken(language) + " · " + shown, "\(language): \(spoken)")
            #expect(drawn.all("AXImage").contains { $0.label == spoken }, "\(language): \(drawn.elements)")
            words.insert(shown); said.insert(line)
        }
        #expect(words.count == WorkerStrings.languages.count && said.count == WorkerStrings.languages.count, "\(words) \(said)")
        #expect(WorkerStrings.text(status, "ja") == "接続済み — 作業待ち")
    }
    /// B-37. A service whose recovery could not start says so, why and what would let it, in every language and aloud as
    /// drawn, under Service problem. It offers nothing to press beyond what the idle menu has, and no admission line.
    @Test func aServiceWhoseRecoveryCouldNotStartSaysWhyInEveryLanguage() async throws {
        let ordinary = try await draw(state("service-connected"), in: scratch).buttons
        var reasons: Set<String> = [], remedies: Set<String> = []
        for problem in RecoveryProblem.allCases {
            let name = "connected-recovery-" + problem.rawValue
            let connection = try await ServiceMenuFixture.connection(name)
            let record = ServiceMenuFixture.record(name, connection)
            let session = try #require(record.session)
            #expect(record.menuStatus == .serviceProblem && session.recoveryProblem == problem && session.mode == nil, "\(name)")
            // The same readiness without the reason reads as eligible: the status does not take readiness's word for it.
            var without = session; without.recoveryProblem = nil
            #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: without, pairing: connection.pairing, readiness: connection.readiness) == .eligible)
            #expect(AdmissionReading.of(session: session, contact: connection.readiness) == nil)
            #expect(connection.controls.isEmpty && connection.admissionAction == nil)
            #expect(record.menuBarStatus == .unavailable
                    && record.menuBarSpoken == "Signalbox Worker — Unavailable · Service problem · Recovery could not start", "\(name): \(record.menuBarSpoken ?? "")")
            reasons.insert(problem.reasonKey); remedies.insert(problem.remedyKey)
            for (language, dark) in WorkerStrings.languages.map({ ($0, false) }) + [("en", true)] {
                let look = "\(name) \(language) \(dark ? "dark" : "light")"
                let drawn = try await draw(state("service-" + name), language: language, dark: dark, in: scratch)
                func text(_ key: String) -> String { WorkerStrings.text(key, language) }
                let words = [MenuStatus.serviceProblem.key, RecoveryProblem.titleKey, problem.reasonKey, problem.remedyKey].map(text)
                // Each is said once, in this order, under the status.
                for line in words { #expect(lines(drawn, line).count == 1, "\(look): \(line) in \(drawn.texts)") }
                let order = words.map { drawn.texts.firstIndex(of: $0) }
                #expect(order.allSatisfy { $0 != nil } && order.compactMap { $0 } == order.compactMap { $0 }.sorted(), "\(look): \(drawn.texts)")
                if language != "en" {
                    for key in [RecoveryProblem.titleKey, problem.reasonKey, problem.remedyKey] {
                        #expect(text(key) != key && !drawn.has(key), "\(look): \(key) untranslated")
                    }
                } else {
                    #expect(drawn.buttons == ordinary, "\(look): \(drawn.buttons) beside \(ordinary)")
                }
                // No admission line: neither taking work nor a permission is claimed.
                for key in [DrainPhase.accepting.label, AdmissionReading.Permission.unknown.key, "Eligible"] {
                    #expect(!drawn.has(text(key)) && !drawn.mentions(text(key) + " ·"), "\(look): \(key) in \(drawn.texts)")
                }
                let spoken = MenuBarReading.of(connection).spoken(language)
                #expect(spoken == MenuBarStatus.unavailable.spoken(language) + " · " + words[0] + " · " + words[1], "\(look): \(spoken)")
                #expect(drawn.all("AXImage").contains { $0.label == spoken }, "\(look): \(drawn.elements)")
                #expect(drawn.fits, "\(look)")
            }
        }
        #expect(reasons.count == RecoveryProblem.allCases.count && remedies.count == RecoveryProblem.allCases.count)
    }
    @Test func everyStateFitsInAllFiveLanguages() async throws {
        #expect(WorkerStrings.languages == ["en", "es", "de", "fr", "ja"])
        for language in WorkerStrings.languages.dropFirst() {
            for state in InterfaceReview.states {
                let drawn = try await draw(state, language: language, in: scratch)
                let label = WorkerStrings.text(state.kind.labelKey, language), disabled = WorkerStrings.text("Execution disabled", language)
                #expect(label != state.kind.labelKey && drawn.has(label) && drawn.has(disabled), "\(state.stem) \(language): \(drawn.texts)")
                #expect(drawn.image.pixelsWide == Int(width(state.kind) * 2) && drawn.fits && !drawn.has(state.kind.labelKey), "\(state.stem) \(language)")
                for section in sections(state.kind) {
                    #expect(drawn.headings.contains(WorkerStrings.text(section, language)), "\(state.stem) \(language): \(drawn.headings)")
                }
                // The real menu's one status is written in this language, never in the English key.
                if state.kind == .service || state.kind == .place {
                    let shown = try JSONDecoder().decode(ServiceMenuFixture.Record.self, from: drawn.record).menuStatus
                    #expect(drawn.has(WorkerStrings.text(shown.key, language)) && !drawn.has(shown.key), "\(state.stem) \(language): \(drawn.texts)")
                }
            }
        }
        // A supplied title is never translated.
        let long = try await draw(state("long-title"), language: "ja", in: scratch)
        #expect(long.mentions("Keep this supplied repository and work title readable"), "\(long.texts)")
    }

    @Test func countsFollowEachLanguagesOwnRule() throws {
        let keys = ["%lld bytes", "%lld failed tests", "%lld raw result files", "%lld receipts kept for the Studio", "%lld receipts withheld", "%lld skipped tests",
                    "Last heard %lld s ago"]
        func words(_ key: String, _ value: Int, _ language: String) -> String {
            AttemptDetailView.count(key, value, language).replacingOccurrences(of: String(value), with: "#")
        }
        for key in keys {
            // English has one form for one and another for several.
            #expect(words(key, 1, "en") != words(key, 2, "en") && words(key, 2, "en") == words(key, 5, "en"), "\(key)")
            for language in WorkerStrings.languages {
                for value in [0, 1, 2, 5, 21] { #expect(AttemptDetailView.count(key, value, language).contains(String(value)), "\(key) \(language)") }
            }
            // Japanese has no plural, and none is made up for it.
            #expect(Set([0, 1, 2, 5, 21].map { words(key, $0, "ja") }).count == 1, "\(key)")
        }
        #expect(AttemptDetailView.count("%lld failed tests", 1, "en") == "1 failed test" && AttemptDetailView.count("%lld failed tests", 2, "en") == "2 failed tests")
        // The compiled Japanese table holds no category but the general one.
        if let path = Bundle.main.path(forResource: "Localizable", ofType: "stringsdict", inDirectory: nil, forLocalization: "ja"),
           let table = NSDictionary(contentsOfFile: path) {
            func categories(_ value: Any) -> [String] {
                guard let entries = value as? [String: Any] else { return [] }
                return entries.keys.filter { ["zero", "one", "two", "few", "many"].contains($0) } + entries.values.flatMap(categories)
            }
            #expect(categories(table).isEmpty, "\(categories(table))")
        }
    }

    @Test func anUpdateKeepsWhatWasTyped() async throws {
        Reader.switchOn()
        let box = SnapshotBox(try PairingFixture.record(mode: "unpaired").snapshot)
        let hosting = NSHostingView(rootView: PairingHost(box: box))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: hosting.fittingSize.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        func settle() async throws { await Task.yield(); try await Task.sleep(for: .milliseconds(60)); hosting.layoutSubtreeIfNeeded() }
        func seen() -> [Element] { Reader.elements(hosting) }
        try await settle()
        #expect(seen().first { $0.label == "Request pairing" }?.enabled == false)
        let field = try #require(textFields(hosting).first { $0.isEditable && $0.stringValue.isEmpty })
        if window.makeFirstResponder(field), let editor = field.currentEditor() as? NSTextView {
            editor.insertText("studio.local", replacementRange: NSRange(location: 0, length: 0))
        } else {
            field.stringValue = "studio.local"
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field, userInfo: ["NSFieldEditor": NSTextView()])
        }
        try await settle()
        #expect(seen().first { $0.label == "Request pairing" }?.enabled == true, "\(seen())")
        // The menu asks its service again every few seconds; what comes back must not clear the field.
        box.snapshot.workerName = "0ther-mac"
        try await settle()
        box.snapshot.identityFingerprint = String(repeating: "b", count: 64)
        try await settle()
        let after = seen()
        // The name heads the real menu since S-18, so the pairing panel no longer repeats it.
        #expect(!after.contains { $0.text.contains("0ther-mac") } && after.contains { $0.text == "This Mac's key fingerprint: " + String(repeating: "b", count: 64) }, "\(after)")
        #expect(after.first { $0.role == "AXTextField" && $0.label == "Studio address" }?.value == "studio.local", "\(after)")
        #expect(after.first { $0.label == "Request pairing" }?.enabled == true && field.stringValue == "studio.local")
    }

    @Test func increasedContrastAndLargerTextKeepTheSameWordsInTheSameOrder() async throws {
        // The real menu is held at its own width (S-24) beside panels at 440.
        for stem in ["controls-paused", "readiness-stale", "pairing-pending", "receipt-failed", "service-connected-blocked", "service-connected-unpaired"] {
            var contrast: [Element] = []
            let plain = try await draw(state(stem), in: scratch) { view in
                view.appearance = NSAppearance(named: .accessibilityHighContrastAqua); view.layoutSubtreeIfNeeded()
                contrast = Reader.elements(view)
            }
            #expect(!contrast.isEmpty && contrast.map(\.description) == plain.elements.map(\.description), "\(stem)")
            let kind = try state(stem).kind
            #expect(plain.image.pixelsWide == Int(width(kind) * 2) && plain.fits, "\(stem)")
        }
        let status = try ControlsFixture.run("paused", scratch: URL(fileURLWithPath: scratch.root)).status
        func measured(_ size: DynamicTypeSize) throws -> (said: [String], height: CGFloat, width: CGFloat) {
            var said: [String] = [], reach = CGFloat.zero, height = CGFloat.zero
            NativePairingCapture.inspector = { view in
                let elements = Reader.elements(view)
                said = elements.map(\.description); reach = elements.map(\.frame.maxX).max() ?? 0; height = view.frame.height
            }
            defer { NativePairingCapture.inspector = nil }
            _ = try NativePairingCapture.render(WorkerControlsView(status: status).dynamicTypeSize(size).padding(20).frame(width: 440, alignment: .leading))
            return (said, height, reach)
        }
        let usual = try measured(.large), largest = try measured(.accessibility5)
        #expect(!usual.said.isEmpty && usual.said == largest.said && largest.height >= usual.height && largest.width <= 440.5)
        // The real menu at its 290 points: larger text wraps and grows taller, it never reaches past the edge.
        let blocked = try await ServiceMenuFixture.connection("connected-blocked")
        func menu(_ size: DynamicTypeSize) throws -> (said: [String], height: CGFloat, width: CGFloat) {
            var said: [String] = [], reach = CGFloat.zero, height = CGFloat.zero
            NativePairingCapture.inspector = { view in
                let elements = Reader.elements(view)
                said = elements.map(\.description); reach = elements.map(\.frame.maxX).max() ?? 0; height = view.frame.height
            }
            defer { NativePairingCapture.inspector = nil }
            _ = try NativePairingCapture.render(WorkerServiceMenu(connection: blocked, language: "de", blockersExpanded: true).dynamicTypeSize(size), width: MenuFooter.width)
            return (said, height, reach)
        }
        let plainMenu = try menu(.large), largestMenu = try menu(.accessibility5)
        #expect(!plainMenu.said.isEmpty && plainMenu.said == largestMenu.said && largestMenu.height >= plainMenu.height && largestMenu.width <= MenuFooter.width + 0.5,
                "\(largestMenu.width) \(largestMenu.said)")
    }

    @Test func everyAdmissionStandingHasItsOwnSymbol() {
        let standings: [AdmissionState] = [.waiting, .admitted, .blocked, .refused, .cancelled, .released, .quarantined, .unknown]
        let symbols = standings.map { AdmissionView.symbol($0) }
        #expect(Set(symbols).count == standings.count)
        // A place that was given back is not drawn as one still waited for, nor as one still held.
        #expect(AdmissionView.symbol(.released) == "lock.open" && AdmissionView.symbol(.waiting) == "hourglass" && AdmissionView.symbol(.admitted) == "lock.fill")
        for symbol in symbols { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)") }
    }

    @Test func everyStateStandsOnTheStudiosSurfaceInBothAppearances() async throws {
        for state in InterfaceReview.states {
            for dark in [false, true] {
                let drawn = try await draw(state, dark: dark, in: scratch)
                let surface = try #require(Palette.surface.value(dark: dark))
                let right = drawn.image.pixelsWide - 1, bottom = drawn.image.pixelsHigh - 1
                for (x, y) in [(0, 0), (right, 0), (0, bottom), (right, bottom)] {
                    let seen = try pixel(drawn.image, x, y)
                    #expect(steps(seen, surface) <= pixelTolerance,
                            "\(state.stem) \(dark ? "dark" : "light") corner \(x),\(y) is \(seen.hex), not \(surface.hex) (\(steps(seen, surface)) steps)")
                }
            }
        }
    }

    @Test func theMenuWritesInTheStudiosTextCaptionAndHairlineColours() async throws {
        // The fixture menu and an admitted artifact each have a heading, captions and a divider.
        for stem in ["active", "artifact-admitted"] {
            for dark in [false, true] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let name = stem + (dark ? " dark" : " light")
                let text = try pixels(drawn.image, of: .text, dark: dark), caption = try pixels(drawn.image, of: .secondaryText, dark: dark, coverage: 0.6)
                #expect(text.count >= 200, "\(name): \(text.count) pixels in the text colour")
                #expect(caption.count >= 20, "\(name): \(caption.count) pixels in the caption colour")
                // A divider is a whole row in the hairline colour across the panel, inside its 20-point margins.
                let hairline = try pixels(drawn.image, of: .hairline, dark: dark)
                let rows = Dictionary(grouping: hairline, by: \.y).filter { _, row in Set(row.map(\.x)).isSuperset(of: 60..<(drawn.image.pixelsWide - 60)) }
                #expect(!rows.isEmpty, "\(name): no row drawn in the hairline colour")
            }
        }
    }

    @Test func noViewNamesASystemColour() throws {
        // A source scan: the views draw their surface, text, captions and dividers only through the palette.
        let views = repository.appendingPathComponent("Apps/Worker")
        let files = try FileManager.default.contentsOfDirectory(atPath: views.path).filter { $0.hasSuffix(".swift") }
        #expect(files.contains("Palette.swift") && files.contains("WorkerMenu.swift") && files.count > 10, "\(files)")
        let forbidden = [#"windowBackgroundColor"#, #"\.secondary\b"#, #"\.primary\b"#, #"\.tertiary\b"#, #"\.quaternary\b"#, #"\bColor\("#,
                         #"\bColor\."#, #"NSColor"#, #"\.foregroundColor\("#, #"\bDivider\(\)"#,
                         #"\.(red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|black|white|accentColor)\b"#]
        for file in files where file != "Palette.swift" {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            for pattern in forbidden {
                #expect(source.range(of: pattern, options: .regularExpression) == nil, "\(file) names \(pattern)")
            }
        }
        // The palette itself reads only the catalogue; the one colour it names is clear, which draws nothing.
        let palette = try String(contentsOf: views.appendingPathComponent("Palette.swift"), encoding: .utf8)
        #expect(palette.range(of: #"(windowBackground|label|separator|controlBackground|text|control)Color\b"#, options: .regularExpression) == nil)
        #expect(palette.range(of: #"\.(red|orange|yellow|green|blue|gray|black|white|accentColor|secondary|primary)\b"#, options: .regularExpression) == nil)
    }

    @Test func theSimulatorPlaceWearsTheStudiosTile() async throws {
        for dark in [false, true] {
            let name = dark ? "dark" : "light"
            // Held: the admission replay ends with one reservation (as `AdmissionTests` holds), and the square
            // left of its count is filled with the held colour, the symbol in heldText on it.
            let competing = try await draw(state("admission-competing"), dark: dark, in: scratch)
            let reserved = try #require(lines(competing, "Simulators reserved: 1").first, "\(competing.texts)")
            let held = try pixels(competing.image, of: .held, dark: dark)
            let fill = try #require(Box(held), "admission-competing \(name): nothing drawn in the held colour")
            #expect(fill.isTheMark && Double(held.count) >= 0.5 * Double(fill.width * fill.height),
                    "admission-competing \(name): held \(held.count) in \(fill.width)x\(fill.height)")
            let band = rows(reserved, in: competing)
            #expect(band.overlaps(fill.minY..<(fill.maxY + 1)), "admission-competing \(name): mark rows \(fill.minY)-\(fill.maxY), line rows \(band), frame \(reserved.frame)")
            // The words are to its right, in text, never in the held colour.
            let words = try pixels(competing.image, of: .text, dark: dark, coverage: 0.6).filter { band.contains($0.y) && $0.x > fill.maxX + 2 && $0.x < fill.maxX + 400 }
            #expect(words.count >= 50, "admission-competing \(name): \(words.count) text pixels right of the mark")
            // The symbol is written on the fill, so it is found by its tint along the held-to-heldText mix, as
            // captions are on the surface, and inside the square clear of its rounded corners only.
            let symbol = try pixels(competing.image, of: .heldText, on: .held, dark: dark, coverage: 0.6)
                .filter { ($0.x > fill.minX + 5 && $0.x < fill.maxX - 5) && ($0.y > fill.minY + 5 && $0.y < fill.maxY - 5) }
            #expect(symbol.count >= 10, "admission-competing \(name): \(symbol.count) heldText pixels in the mark")
            // Results stay neutral: the admitted record's own lock is not on a mark, so the held colour is only there.
            #expect(held.allSatisfy { $0.x >= fill.minX && $0.x <= fill.maxX && $0.y >= fill.minY && $0.y <= fill.maxY })

            // Free: the occupancy line's square has the free outline at its edge and the surface inside.
            let ready = try await draw(state("readiness-capabilities"), dark: dark, in: scratch)
            let occupancy = try #require(lines(ready, "Simulator capacity observed available").first, "\(ready.texts)")
            let outline = try pixels(ready.image, of: .freeOutline, dark: dark)
            let edge = try #require(Box(outline), "readiness-capabilities \(name): nothing drawn in the free outline")
            #expect(edge.isTheMark && outline.count >= 2 * edge.width, "readiness-capabilities \(name): \(outline.count) in \(edge.width)x\(edge.height)")
            #expect(rows(occupancy, in: ready).overlaps(edge.minY..<(edge.maxY + 1)), "readiness-capabilities \(name): \(edge.minY)-\(edge.maxY) vs \(rows(occupancy, in: ready))")
            let surface = try #require(Palette.surface.value(dark: dark))
            var inside = 0, ground = 0
            for y in (edge.minY + 5)...(edge.maxY - 5) {
                for x in (edge.minX + 5)...(edge.maxX - 5) {
                    inside += 1
                    if try steps(pixel(ready.image, x, y), surface) <= pixelTolerance { ground += 1 }
                }
            }
            #expect(Double(ground) >= 0.4 * Double(inside), "readiness-capabilities \(name): \(ground) of \(inside) inside the mark are the surface")
            #expect(try pixels(ready.image, of: .held, dark: dark).isEmpty, "readiness-capabilities \(name): a free place is never filled")

            // Unknown: the occupancy line, in the fixture menu and in readiness, is written in unconfirmed and its
            // mark's edge too, never the free outline.
            for stem in ["readiness-lease-unknown", "idle"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let line = try #require(lines(drawn, "Occupancy unknown").first, "\(stem): \(drawn.texts)")
                #expect(try inked(drawn, line, .unconfirmed, dark: dark) >= 20, "\(stem) \(name): Occupancy unknown is not in unconfirmed")
                #expect(try Box(pixels(drawn.image, of: .unconfirmed, dark: dark))?.width ?? 0 >= Int(PlaceLabel.side * 2) - 3, "\(stem) \(name)")
                #expect(try pixels(drawn.image, of: .freeOutline, dark: dark).count < 10 && pixels(drawn.image, of: .held, dark: dark).isEmpty, "\(stem) \(name)")
            }
        }
    }

    @Test func theStatesThatStopWorkWearTheirColoursAndResultsStayNeutral() async throws {
        for dark in [false, true] {
            let name = dark ? "dark" : "light"
            // Late and lost contact: the one line naming its age is drawn in stale (S-23), as the menu's Out of contact is.
            for (stem, words) in [("readiness-stale", "Last heard 35 s ago"), ("readiness-unavailable", "Last heard 65 s ago"), ("service-connected-stale", "Last known 35 s ago")] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let late = lines(drawn, words)
                #expect(late.count == 1, "\(stem): \(drawn.texts)")
                for line in late { #expect(try inked(drawn, line, .stale, dark: dark) >= 20, "\(stem) \(name): \(words) is not in stale") }
            }

            // A blocker stops new work: the line Can't take work (S-21, S-50) and every blocker's line take attention.
            for stem in ["readiness-missing-runtime", "readiness-power-loss"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let blocked = try #require(lines(drawn, "Can't take work").first, "\(stem): \(drawn.texts)")
                #expect(try inked(drawn, blocked, .attention, dark: dark) >= 20, "\(stem) \(name): Can't take work")
                let reasons = ReadinessBlocker.allCases.flatMap { lines(drawn, $0.label) }
                #expect(!reasons.isEmpty, "\(stem): \(drawn.texts)")
                for line in reasons { #expect(try inked(drawn, line, .attention, dark: dark) >= 20, "\(stem) \(name): \(line.text)") }
                // Execution disabled is this build's standing state, not a blocker.
                for line in lines(drawn, "Execution disabled") { #expect(try inked(drawn, line, .attention, dark: dark) == 0, "\(stem) \(name)") }
            }
            // An eligible environment is not coloured.
            let ready = try await draw(state("readiness-capabilities"), dark: dark, in: scratch)
            #expect(try pixels(ready.image, of: .attention, dark: dark, coverage: 0.6).count < 10 && pixels(ready.image, of: .stale, dark: dark, coverage: 0.6).count < 10, "readiness-capabilities \(name)")

            // Results and records stay neutral: a failed attempt, its receipt, recovery, an artifact refused.
            for stem in ["execution-failed", "receipt-failed", "recovery-quarantined", "artifact-escape", "controls-paused"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                for role in [Palette.held, .freeOutline, .unconfirmed, .attention, .stale, .waste] {
                    #expect(try pixels(drawn.image, of: role, dark: dark).count < 10, "\(stem) \(name) is drawn in \(role)")
                }
            }
        }
    }

    @Test func theRealMenuOpensOnThisMacsNameAndOneStatus() async throws {
        let name = try #require(PairingFixture.worker.name as String?)
        #expect(name.count == 8, "\(name)")
        let line = try #require(PairingView.nameLine(try PairingFixture.record(mode: "error").snapshot, language: "en"))
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Greg's screenshot state: connected, no link identity. It opens on the name, then Setup, then the
            // caption that this build runs nothing; the old status line and the identity sentence are gone.
            let setup = try await draw(state("service-connected-no-identity"), dark: dark, in: scratch)
            let said = setup.elements.filter { $0.role != "AXImage" }.map(\.text)
            // Since S-47 Execution disabled is the fixture's own caption above the menu, not the menu's claim.
            #expect(Array(said.prefix(4)) == ["Fixture preview", "Execution disabled", line, "Setup"], "\(look): \(said)")
            #expect(!setup.has("Service connected") && !setup.mentions("A local TLS identity is required before pairing"), "\(look): \(setup.texts)")
            #expect(setup.texts.filter { $0.contains(name) }.count == 1 && setup.texts.filter { $0 == "Execution disabled" }.count == 1, "\(look): \(setup.texts)")
            // Since S-19 the identity step's title is its button, so the status it already says is not repeated.
            #expect(!setup.has("Worker identity required") && setup.buttons.contains("Create this Mac's identity"), "\(look): \(setup.elements)")
            let word = try #require(lines(setup, "Setup").first)
            #expect(try inked(setup, word, .attention, dark: dark) >= 20, "\(look): Setup is not in attention")
            #expect(try inked(setup, try #require(lines(setup, "Execution disabled").first), .attention, dark: dark) == 0, "\(look)")

            // Paired and eligible: the name, then Eligible, drawn as a free place.
            let connected = try await draw(state("service-connected"), dark: dark, in: scratch)
            let shown = connected.elements.filter { $0.role != "AXImage" }.map(\.text)
            #expect(Array(shown.prefix(4)) == ["Fixture preview", "Execution disabled", line, "Eligible"], "\(look): \(shown)")
            #expect(try inked(connected, try #require(lines(connected, "Eligible").first), .attention, dark: dark) == 0, "\(look)")

            // With no service the name is not known yet: the app's own name stands in. A service still to install or
            // allow is Setup and its first step (S-19); a configuration the app cannot find is the problem, said.
            for (stem, shown, next) in [("service-not-installed", "Setup", "Install the service"), ("service-approval-required", "Setup", "Install the service"),
                                        ("service-unavailable", "Service problem", "Service configuration unavailable")] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let order = drawn.elements.filter { $0.role != "AXImage" }.map(\.text)
                #expect(Array(order.prefix(5)) == ["Fixture preview", "Execution disabled", "Signalbox Worker", shown, next], "\(stem) \(look): \(order)")
                #expect(try inked(drawn, try #require(lines(drawn, shown).first), .attention, dark: dark) >= 20, "\(stem) \(look)")
            }
        }
    }

    @Test func anUnpairedMacShowsSetupAsThreeSteps() async throws {
        let titles = SetupStep.allCases.map(\.key)
        let menu: Set = ["Settings…", "Quit menu (service keeps running)"]
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Each state lists the three titles in order straight after the caption, the current step's one button
            // (the title itself where the words are the same) and its standing given to VoiceOver with each title.
            let cases: [(String, [String], String, [SetupSteps.Standing])] = [
                ("service-not-installed", titles, "Install the service", [.current, .later, .later]),
                ("service-approval-required", [titles[0], "Open Login Items", titles[1], titles[2]], "Open Login Items", [.current, .later, .later]),
                ("service-connected-no-identity", titles, "Create this Mac's identity", [.done, .current, .later]),
                ("service-connected-unpaired", titles, "Request pairing", [.done, .done, .current])]
            for (stem, after, button, standings) in cases {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let said = drawn.elements.filter { $0.role != "AXImage" }.map(\.text)
                let caption = try statusIndex(said)
                #expect(Array(said.dropFirst(caption + 1).prefix(after.count)) == after, "\(stem) \(look): \(said)")
                #expect(drawn.buttons.subtracting(menu) == [button], "\(stem) \(look): \(drawn.buttons)")
                for (title, standing) in zip(titles, standings) {
                    let line = try #require(drawn.elements.first { $0.text == title }, "\(stem): \(title)")
                    #expect(line.value == standing.key, "\(stem) \(look): \(title) is \(line.value), not \(standing.key)")
                }
                // Nothing the titles already say is repeated under them.
                for repeated in ["Service not installed", "Service approval required", "Worker identity required", "Unpaired"] {
                    #expect(!drawn.has(repeated), "\(stem) \(look) repeats \(repeated)")
                }
            }
            // The current step's button is the one prominent control: the held fill, its words in heldText, and the
            // held colour nowhere else in the menu.
            for (stem, button) in [("service-not-installed", "Install the service"), ("service-approval-required", "Open Login Items"),
                                   ("service-connected-no-identity", "Create this Mac's identity")] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let control = try #require(drawn.button(button), "\(stem): \(drawn.elements)")
                let held = try pixels(drawn.image, of: .held, dark: dark)
                let fill = try #require(Box(held), "\(stem) \(look): nothing drawn in the held colour")
                #expect(Double(held.count) >= 0.6 * Double(fill.width * fill.height) && fill.width > 2 * fill.height, "\(stem) \(look): \(held.count) in \(fill.width)x\(fill.height)")
                #expect(rows(control, in: drawn).overlaps(fill.minY..<(fill.maxY + 1)), "\(stem) \(look): fill rows \(fill.minY)-\(fill.maxY), button \(rows(control, in: drawn))")
                let words = try pixels(drawn.image, of: .heldText, on: .held, dark: dark, coverage: 0.6)
                    .filter { $0.x > fill.minX + 5 && $0.x < fill.maxX - 5 && $0.y > fill.minY + 3 && $0.y < fill.maxY - 3 }
                #expect(words.count >= 30, "\(stem) \(look): \(words.count) heldText pixels on the fill")
            }
            // The third step goes straight to the address form, with its button off until an address is typed; this
            // Mac's key is in Settings since S-22.
            let unpaired = try await draw(state("service-connected-unpaired"), dark: dark, in: scratch)
            let after = unpaired.elements.filter { $0.role != "AXImage" }.map(\.text).drop { $0 != titles[2] }.dropFirst().first
            #expect(after == "Enter the Studio address to request pairing" && !unpaired.mentions("This Mac's key fingerprint"), "\(look): \(unpaired.texts)")
            #expect(unpaired.all("AXTextField").map(\.label) == ["Studio address", "Port"] && unpaired.button("Request pairing")?.enabled == false, "\(look): \(unpaired.elements)")
            #expect(unpaired.has("Enter the Studio address to request pairing"), "\(look): \(unpaired.texts)")
            // A paired Mac, and a configuration the app cannot find, show no steps.
            for stem in ["service-connected", "service-unavailable"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                #expect(titles.filter { drawn.has($0) }.isEmpty && drawn.buttons.isDisjoint(with: ["Open Login Items", "Install the service", "Create this Mac's identity"]), "\(stem) \(look): \(drawn.texts)")
                #expect(try pixels(drawn.image, of: .held, dark: dark).count < 10, "\(stem) \(look)")
            }
            // The pairing panel on its own is not a step: the code, the controller's key and both buttons, unchanged.
            let pending = try await draw(state("pairing-pending"), dark: dark, in: scratch)
            #expect(pending.has("Compare both Macs") && pending.has("Verification code: 42274C48") && pending.has("Controller: " + String(repeating: "a", count: 64)), "\(look): \(pending.texts)")
            #expect(pending.buttons == ["Codes match — approve controller", "Cancel pairing"] && titles.filter { pending.has($0) }.isEmpty, "\(look): \(pending.elements)")
            #expect(try pixels(pending.image, of: .held, dark: dark).count < 10, "pairing-pending \(look)")
        }
    }

    @Test func setupShowsProgressAndOneNextActionThroughApprovalAndRefusal() async throws {
        let titles = SetupStep.allCases.map(\.key)
        let menu: Set = ["Settings…", "Quit menu (service keeps running)"]
        let code = "Verification code: 42274C48", studio = "Controller: " + String(repeating: "a", count: 64)
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Before the service is installed or allowed, setup is its progress and one action, with no readiness to
            // call unknown (S-50).
            for stem in ["service-not-installed", "service-approval-required"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                #expect(titles.allSatisfy(drawn.has) && !drawn.has("Readiness") && !drawn.has("Observation unknown") && !drawn.mentions("Contact unknown"), "\(stem) \(look): \(drawn.texts)")
            }
            // Each state of setup offers one prominent action, in order: install, allow, make the identity, request
            // pairing, approve the code; the held fill sits on that button and nowhere else.
            let order: [(String, String)] = [("service-not-installed", "Install the service"), ("service-approval-required", "Open Login Items"),
                ("service-connected-no-identity", "Create this Mac's identity"), ("service-connected-pending", "Codes match — approve controller")]
            for (stem, action) in order {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let control = try #require(drawn.button(action), "\(stem) \(look): \(drawn.elements)")
                let held = try pixels(drawn.image, of: .held, dark: dark)
                let fill = try #require(Box(held), "\(stem) \(look): nothing drawn in the held colour")
                #expect(rows(control, in: drawn).overlaps(fill.minY..<(fill.maxY + 1)), "\(stem) \(look): fill \(fill.minY)-\(fill.maxY), button \(rows(control, in: drawn))")
                for other in drawn.all("AXButton") where other.label != action && !menu.contains(other.label) {
                    #expect(!rows(other, in: drawn).overlaps(fill.minY..<(fill.maxY + 1)), "\(stem) \(look): \(other.label) is also prominent")
                }
            }
            // Approval: the third step current, the code and both keys readable together, then the expiry and the two buttons.
            let pending = try await draw(state("service-connected-pending"), dark: dark, in: scratch)
            let said = pending.elements.filter { $0.role != "AXImage" }.map(\.text)
            let print = try #require(said.first { $0.hasPrefix("This Mac's key fingerprint: ") }, "\(look): \(said)")
            let at = try #require(said.firstIndex(of: code), "\(look): \(said)")
            #expect(Array(said.dropFirst(at).prefix(5)) == [code, studio, print, "Approval expires after two minutes", "Codes match — approve controller"], "\(look): \(said)")
            // Each fixture record makes its own key in memory, so the key is read for its shape, the whole of it.
            #expect(print.range(of: #"^This Mac's key fingerprint: [0-9a-f]{64}$"#, options: .regularExpression) != nil, "\(look): \(print)")
            #expect(pending.buttons.subtracting(menu) == ["Codes match — approve controller", "Cancel pairing"] && pending.all("AXTextField").isEmpty, "\(look): \(pending.elements)")
            let line = try #require(pending.elements.first { $0.text == titles[2] })
            #expect(line.value == SetupSteps.Standing.current.key && pending.has("Compare both Macs"), "\(look): \(line)")
            // In the menu a key is drawn in groups of eight, so it wraps between groups and never at an inserted hyphen.
            #expect(PairingView.grouped(String(repeating: "0123abcd", count: 8)) == Array(repeating: "0123abcd", count: 8).joined(separator: " "))
            #expect(PairingView.grouped("abc") == "abc" && PairingView.grouped("") == "")
            // Both keys and the code fit the 290-point menu without being cut.
            #expect(pending.fits && pending.size.width == MenuFooter.width, "\(look): \(pending.size)")
            // Refusal: the service's failure is said under the third step, nothing of the refused request is left to
            // approve, and the one way on is requesting pairing again.
            let refused = try await draw(state("service-connected-refused"), dark: dark, in: scratch)
            #expect(refused.has("Pairing failed") && !refused.has(code) && !refused.has(studio) && !refused.mentions("This Mac's key fingerprint") && !refused.has("Compare this code on both Macs before approving"), "\(look): \(refused.texts)")
            #expect(refused.buttons.subtracting(menu) == ["Request pairing"] && refused.all("AXTextField").map(\.label) == ["Studio address", "Port"], "\(look): \(refused.elements)")
            #expect(try #require(refused.elements.first { $0.text == titles[2] }).value == SetupSteps.Standing.current.key)
        }
        // The steps' own model: the next action in the pairing step is approving a code still compared, otherwise
        // requesting pairing, which is how a refused request is tried again.
        var stale = try PairingFixture.record(mode: "pending").snapshot
        #expect(SetupSteps.derive(registration: .enabled, session: PreviewServiceTransport.session, pairing: stale) == SetupSteps(current: .pair, action: .approve))
        stale.status = "Pairing failed"
        #expect(SetupSteps.derive(registration: .enabled, session: PreviewServiceTransport.session, pairing: stale) == SetupSteps(current: .pair, action: .pair) && PairingView.comparable(stale) == nil)
        // In every language the approval keeps the code and both keys under their own labels, in the language's words.
        for language in WorkerStrings.languages.dropFirst() {
            let drawn = try await draw(state("service-connected-pending"), language: language, in: scratch)
            for key in ["Verification code", "Controller", "This Mac's key fingerprint"] {
                #expect(drawn.texts.contains { $0.hasPrefix(WorkerStrings.text(key, language)) }, "\(language): \(key) \(drawn.texts)")
            }
            #expect(!drawn.has(code) && !drawn.mentions("This Mac's key fingerprint"), "\(language): \(drawn.texts)")
            #expect(drawn.button(WorkerStrings.text("Codes match — approve controller", language)) != nil && drawn.fits, "\(language): \(drawn.elements)")
            let refused = try await draw(state("service-connected-refused"), language: language, in: scratch)
            #expect(refused.has(WorkerStrings.text("Pairing failed", language)) && refused.button(WorkerStrings.text("Request pairing", language)) != nil && !refused.mentions("42274C48"), "\(language): \(refused.texts)")
        }
    }
    @Test func acquisitionCapturesKeepTheOrdinaryMenusSizeAndSpokenWork() async throws {
        for (fraction, stem) in [(0, "service-connected"), (1, "service-connected-busy")] {
            let frame = try await draw(state("place-\(fraction)"), in: scratch)
            let ordinary = try await draw(state(stem), in: scratch)
            #expect(frame.size == ordinary.size && frame.texts == ordinary.texts)
            #expect(ordinary.has(fraction == 0 ? "Free" : "Held"))
            #expect(ordinary.has(ServiceMenuFixture.busyWork) == (fraction == 1))
            let decoder = JSONDecoder()
            #expect(try decoder.decode(ServiceMenuFixture.Record.self, from: frame.record).placeFraction == Double(fraction))
            #expect(try decoder.decode(ServiceMenuFixture.Record.self, from: ordinary.record).placeFraction == nil)
        }
    }

    @Test func oneFillGrowsAndRecedesAndReducedMotionSkipsTheMiddle() async throws {
        for dark in [false, true] {
            var counts: [Int] = []
            var endpoints: [String: Data] = [:]
            for sample in PlaceSample.allCases {
                let frame = try await draw(state("place-" + sample.rawValue), dark: dark, in: scratch)
                let record = try JSONDecoder().decode(ServiceMenuFixture.Record.self, from: frame.record)
                #expect(record.placeFill == sample.fill && record.placeFraction == sample.progress)
                let header = try belowStatus(frame)
                let fill = try pixels(frame.image, of: .held, dark: dark).filter { $0.y >= header }
                counts.append(fill.count)
                if sample.fill == 0.5 {
                    let box = try #require(Box(fill))
                    #expect(abs(box.width - Int(MenuFooter.width - 40)) <= 4)
                    #expect(fill.count > box.width * box.height * 3 / 4)
                } else if let expected = endpoints[sample.serviceFixture] {
                    #expect(frame.png == expected)
                } else {
                    endpoints[sample.serviceFixture] = frame.png
                }
            }
            #expect(counts[0] == 0 && counts[1] > 0 && counts[1] < counts[2])
            #expect(counts[3] > counts[4] && counts[4] > 0 && counts[5] == 0)
            #expect(counts[6] == counts[2] && counts[7] == 0)
        }
    }

    @Test func movingFillKeepsCurrentWordsAndSpokenWork() async throws {
        for language in WorkerStrings.languages {
            for (stem, held) in [("place-half", true), ("place-release-half", false)] {
                var contrast: [Element] = []
                let frame = try await draw(state(stem), language: language, in: scratch) { view in
                    view.appearance = NSAppearance(named: .accessibilityHighContrastAqua)
                    view.layoutSubtreeIfNeeded()
                    contrast = Reader.elements(view)
                }
                #expect(frame.fits && frame.has(ServiceMenuFixture.busyWork) == held)
                let word = WorkerStrings.text(held ? "Held" : "Free", language)
                #expect(lines(frame, WorkerStrings.text("Simulator", language)).count == 1)
                #expect(frame.has(word))
                #expect(contrast.map(\.description) == frame.elements.map(\.description))
            }
        }
    }

    @Test func aPairedMacsOneSimulatorPlaceIsTheLargestThingInItsMenu() async throws {
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            let surface = try #require(Palette.surface.value(dark: dark))
            // Each paired state draws its place straight under the status: the caption naming it, then its one word.
            for (stem, lease) in [("service-connected", LeasePresentation.available), ("service-connected-busy", .occupied), ("service-connected-lease-unknown", .unknown)] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                let word = SimulatorPlace(lease: lease, title: nil, current: true).key
                let said = drawn.elements.filter { $0.role != "AXImage" }.map(\.text)
                let caption = try statusIndex(said)
                #expect(Array(said.dropFirst(caption + 1).prefix(2)) == ["Simulator", word], "\(stem) \(look): \(said)")
                // The place is found by its own colour below the status, whose small mark is drawn in the same roles.
                let header = try belowStatus(drawn)
                let found = try pixels(drawn.image, of: Palette.place(lease), dark: dark).filter { $0.y >= header }
                let place = try #require(Box(found), "\(stem) \(look): no place drawn in \(Palette.place(lease))")
                #expect(place.height >= Int(SimulatorPlaceView.minimumHeight * 2) - 2 && place.width >= Int((MenuFooter.width - 40) * 2) - 10, "\(stem) \(look): \(place.width)x\(place.height)")
                // It is the tallest thing in the menu: no line, button or field is as tall.
                let shown = drawn.elements.filter { ["AXStaticText", "AXHeading", "AXButton", "AXTextField", "AXCheckBox", "AXImage"].contains($0.role) }
                let tallest = try #require(shown.max { $0.frame.height < $1.frame.height })
                #expect(Int(tallest.frame.height * 2) < place.height, "\(stem) \(look): \(tallest) is \(tallest.frame.height) pt, the place \(place.height) px")
                // Its words are inside it.
                for line in [try #require(lines(drawn, "Simulator").first), try #require(lines(drawn, word).last)] {
                    let band = rows(line, in: drawn)
                    #expect(band.lowerBound >= place.minY && band.upperBound <= place.maxY + 1, "\(stem) \(look): \(line.text) rows \(band), place \(place.minY)-\(place.maxY)")
                }
                // A band across the top of its inside, clear of its edge and its words: the surface in a free place,
                // hatched in an unknown one, the fill in a held one.
                var band: [Palette.Value] = []
                for y in (place.minY + 4)..<(place.minY + 13) { for x in (place.minX + 24)..<(place.maxX - 24) { band.append(try pixel(drawn.image, x, y)) } }
                let ground = Double(band.filter { steps($0, surface) <= pixelTolerance }.count) / Double(band.count)
                switch lease {
                case .available:
                    #expect(ground >= 0.95 && found.count >= 2 * place.width, "\(stem) \(look): \(ground) of the inside is the surface, edge \(found.count)")
                    #expect(try pixels(drawn.image, of: .held, dark: dark).isEmpty, "\(stem) \(look): a free place is never filled")
                case .occupied:
                    #expect(Double(found.count) >= 0.6 * Double(place.width * place.height) && ground == 0, "\(stem) \(look): held \(found.count) in \(place.width)x\(place.height)")
                    // The job holding it, verbatim, in heldText on the fill.
                    let work = try #require(lines(drawn, ServiceMenuFixture.busyWork).first, "\(stem): \(drawn.texts)")
                    let workRows = rows(work, in: drawn)
                    #expect(workRows.lowerBound >= place.minY && workRows.upperBound <= place.maxY + 1, "\(stem) \(look)")
                    let written = try pixels(drawn.image, of: .heldText, on: .held, dark: dark, coverage: 0.6)
                        .filter { workRows.contains($0.y) && $0.x > place.minX + 5 && $0.x < place.maxX - 5 }
                    #expect(written.count >= 50, "\(stem) \(look): \(written.count) heldText pixels in the work line")
                    #expect(!drawn.mentions("Last known"), "\(stem) \(look): a current hold is not the last known")
                default:
                    let hatch = try pixels(drawn.image, of: .unconfirmed, dark: dark, coverage: 0.6)
                        .filter { $0.y >= place.minY + 4 && $0.y < place.minY + 13 && $0.x >= place.minX + 24 && $0.x < place.maxX - 24 }
                    #expect(ground <= 0.85 && Double(hatch.count) >= 0.1 * Double(band.count), "\(stem) \(look): \(ground) surface, \(hatch.count) of \(band.count) hatched")
                    #expect(try pixels(drawn.image, of: .held, dark: dark).isEmpty && pixels(drawn.image, of: .freeOutline, dark: dark).count < 10, "\(stem) \(look): unknown is never held or free")
                    // Its word is in the unconfirmed colour, and the work it last knew is said as the last known.
                    #expect(try inked(drawn, try #require(lines(drawn, word).last), .unconfirmed, dark: dark) >= 20, "\(stem) \(look)")
                    #expect(drawn.has("Last known: Supplied work — retain during contact gaps"), "\(stem) \(look): \(drawn.texts)")
                }
                // The place carries occupancy and the work, so the menu's readiness no longer repeats them. A held place
                // still raises its blocker, whose line reads as the old occupancy caption did; that line is S-21's.
                #expect(!drawn.mentions("Last-known work") && occupancyLines(drawn).isEmpty, "\(stem) \(look): \(drawn.texts)")
            }
            // A Mac still in setup has no place; the readiness pictures keep their own occupancy and work lines.
            for stem in ["service-not-installed", "service-connected-no-identity", "service-connected-unpaired", "service-unavailable"] {
                let drawn = try await draw(state(stem), dark: dark, in: scratch)
                #expect(!drawn.has("Simulator") && !drawn.mentions("Last-known work") && occupancyLines(drawn).isEmpty, "\(stem) \(look): \(drawn.texts)")
            }
            let ready = try await draw(state("readiness-capabilities"), dark: dark, in: scratch), stale = try await draw(state("readiness-stale"), dark: dark, in: scratch)
            #expect(occupancyLines(ready) == ["Simulator capacity observed available"] && stale.mentions("Last-known work: ") && !ready.has("Simulator"), "\(look)")
        }
    }

    @Test func aBlockedMenuLeadsWithOneRemedyAndCountsTheRest() async throws {
        let blockers: [ReadinessBlocker] = [.externalPowerRequired, .leaseUnavailable, .requirementsUnknown]
        let more = "2 more issues"
        func cause(_ blocker: ReadinessBlocker) -> [String] {
            [blocker.label, BlockerAdvice.remedy(blocker)] + (blocker == .externalPowerRequired ? ["Allow work on battery"] : [])
        }
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Drawn open (S-50): the status says Can't take work once; the power blocker leads with what would clear
            // it and its one button, then 2 more issues opens on the other two, the lead not listed again.
            let open = try await draw(state("service-connected-blocked"), dark: dark, in: scratch)
            let shown = open.elements.filter { $0.role != "AXImage" }
            let lead = try #require(shown.firstIndex { $0.text == blockers[0].label }, "\(look): \(open.texts)")
            let listed = cause(blockers[0]) + [more] + blockers.dropFirst().flatMap(cause)
            #expect(Array(shown.dropFirst(lead).prefix(listed.count).map(\.text)) == listed, "\(look): \(shown.map(\.text))")
            let line = try #require(open.button(more), "\(look): \(open.elements)")
            #expect(line.value == "Expanded" && lines(open, blockers[0].label).count == 1 && lines(open, "Can't take work").count == 1, "\(look): \(open.texts)")
            #expect(open.all("AXButton").filter { $0.label == "Allow work on battery" }.count == 1 && open.all("AXCheckBox").isEmpty, "\(look): \(open.elements)")
            #expect(!open.has("New work blocked") && !open.mentions("Can't take work ·"), "\(look): \(open.texts)")
            // Each blocker's own words take attention; what would clear it and the count are never attention.
            for blocker in blockers {
                let remedy = try #require(lines(open, BlockerAdvice.remedy(blocker)).first)
                #expect(try inked(open, remedy, .attention, dark: dark) == 0 && inked(open, try #require(lines(open, blocker.label).first), .attention, dark: dark) >= 20, "\(look): \(blocker)")
            }
            #expect(try inked(open, line, .attention, dark: dark) == 0, "\(look): \(more) is in attention")
            // The menu a person opens starts closed: the lead and its button are there, the other two only counted.
            let connection = try await ServiceMenuFixture.connection("connected-blocked")
            var closed: [Element] = []
            NativePairingCapture.inspector = { view in closed = Reader.elements(view) }
            defer { NativePairingCapture.inspector = nil }
            _ = try NativeServiceMenuCapture.png(connection: connection, language: "en", dark: dark)
            let said = closed.filter { $0.role != "AXImage" }.map(\.text)
            let at = try #require(said.firstIndex(of: blockers[0].label), "\(look): \(said)")
            #expect(Array(said.dropFirst(at).prefix(4)) == cause(blockers[0]) + [more], "\(look): \(said)")
            #expect(closed.first { $0.text == more }?.value == "Collapsed", "\(look): \(closed)")
            for blocker in blockers.dropFirst() { #expect(!said.contains(blocker.label) && !said.contains(BlockerAdvice.remedy(blocker)), "\(look): \(blocker)") }
        }
        // Every other real menu draws its list as the menu starts it: one cause leads with its remedy, nothing to count.
        let busy = try await draw(state("service-connected-busy"), in: scratch), unknown = try await draw(state("service-connected-lease-unknown"), in: scratch)
        // Since S-47 a held place's own blocker is the place's to show, never a reason this Mac cannot take work.
        #expect(!busy.mentions("Can't take work") && !busy.has(ReadinessBlocker.capacityOccupied.label) && !busy.mentions("more issue"), "\(busy.texts)")
        #expect(unknown.has(ReadinessBlocker.leaseUnavailable.label) && unknown.has(BlockerAdvice.remedy(.leaseUnavailable)) && !unknown.mentions("more issue"), "\(unknown.texts)")
        #expect(ServiceMenuFixture.names.filter(ServiceMenuFixture.drawnOpen) == ["connected-blocked"])
        // A readiness picture heads its list Can't take work, then the one cause and its remedy, and offers nothing to press.
        let power = try await draw(state("readiness-power-loss"), in: scratch)
        let said = power.elements.filter { $0.role != "AXImage" }.map(\.text)
        let at = try #require(said.firstIndex(of: "Can't take work"), "\(said)")
        #expect(Array(said.dropFirst(at + 1).prefix(2)) == [ReadinessBlocker.externalPowerRequired.label, BlockerAdvice.remedy(.externalPowerRequired)], "\(said)")
        #expect(power.buttons.isEmpty && power.has("External power required"), "\(power.elements)")
        // In every language the lead, its remedy and the count are that language's words, never the English key.
        for language in WorkerStrings.languages.dropFirst() {
            let drawn = try await draw(state("service-connected-blocked"), language: language, in: scratch)
            let count = try #require(BlockerAdvice.more(2, language))
            #expect(drawn.has(WorkerStrings.text(blockers[0].label, language)) && drawn.has(WorkerStrings.text(BlockerAdvice.remedy(.leaseUnavailable), language)) && drawn.button(count) != nil, "\(language): \(drawn.texts)")
            #expect(!drawn.has(more) && !drawn.has(BlockerAdvice.remedy(.leaseUnavailable)) && count != more, "\(language)")
        }
    }
    /// The list itself, hosted offscreen and read and pressed as an assistive client does: no window is shown.
    private func hosted(_ list: BlockerList) -> NSHostingView<AnyView> {
        Reader.switchOn()
        let hosting = NSHostingView(rootView: AnyView(list.padding(20).frame(width: 440, alignment: .topLeading)))
        hosting.frame = NSRect(x: 0, y: 0, width: 440, height: 600); hosting.layoutSubtreeIfNeeded()
        return hosting
    }
    @Test func anActionableRemedyLeadsAndTheRestAreCountedOnce() async throws {
        // Behind an informational cause the actionable one still leads: the battery button first, then a cause a person
        // can clear at this Mac, then whatever comes first.
        #expect(BlockerAdvice.reading([.requirementsUnknown, .externalPowerRequired]) == .init(lead: .externalPowerRequired, rest: [.requirementsUnknown]))
        #expect(BlockerAdvice.reading([.requirementsUnknown, .pressure, .leaseUnavailable, .storageLow]) == .init(lead: .leaseUnavailable, rest: [.requirementsUnknown, .pressure, .storageLow]))
        #expect(BlockerAdvice.reading([.pressureUnknown, .requirementsUnknown]) == .init(lead: .pressureUnknown, rest: [.requirementsUnknown]))
        // Normal occupancy is never a repair: it never leads, and alone nothing leads.
        #expect(BlockerAdvice.reading([.capacityOccupied, .requirementsUnknown]) == .init(lead: .requirementsUnknown, rest: [.capacityOccupied]))
        #expect(BlockerAdvice.reading([.capacityOccupied]).occupancyOnly && BlockerAdvice.reading([.capacityOccupied]).lead == nil)
        #expect(BlockerAdvice.reading([]) == .init(lead: nil, rest: []) && !BlockerAdvice.reading([]).occupancyOnly)
        // Every actionable blocker is one this Mac's person or owner can clear, and none that clears by waiting.
        #expect(ReadinessBlocker.allCases.filter { BlockerAdvice.action($0) != nil }.allSatisfy(BlockerAdvice.actionable))
        #expect(!BlockerAdvice.actionable(.capacityOccupied) && !BlockerAdvice.actionable(.requirementsUnknown) && BlockerAdvice.actionable(.leaseUnavailable))
        // Zero, one and several more causes: no line to open, 1 more issue, 3 more issues.
        final class Count { var value = 0 }
        let allowed = Count()
        for (blockers, more) in [([ReadinessBlocker.requirementsUnknown, .externalPowerRequired], "1 more issue"),
                                 ([.externalPowerRequired, .paused, .requirementsUnknown, .sleeping], "3 more issues")] {
            let lead = BlockerAdvice.reading(blockers).lead!, rest = BlockerAdvice.reading(blockers).rest
            let hosting = hosted(BlockerList(blockers: blockers, language: "en", allowBattery: { allowed.value += 1 }))
            let before = Reader.elements(hosting)
            #expect(before.map(\.text) == [lead.label, BlockerAdvice.remedy(lead), "Allow work on battery", more] && before.last?.value == "Collapsed", "\(before)")
            #expect(Reader.press(hosting, more))
            var after: [Element] = []
            for _ in 0..<20 where after.count <= before.count {
                try await Task.sleep(for: .milliseconds(50)); hosting.layoutSubtreeIfNeeded(); after = Reader.elements(hosting)
            }
            // Opened, every other cause is listed once with what would clear it, and the lead is not said again.
            #expect(after.map(\.text) == before.map(\.text) + rest.flatMap { [$0.label, BlockerAdvice.remedy($0)] }, "\(after)")
            #expect(after.first { $0.text == more }?.value == "Expanded" && after.filter { $0.text == lead.label }.count == 1)
            #expect(Set(after.map(\.text)).isSuperset(of: blockers.map(\.label)))
        }
        #expect(allowed.value == 0)
        #expect(Reader.press(hosted(BlockerList(blockers: [.externalPowerRequired], language: "en", allowBattery: { allowed.value += 1 })), "Allow work on battery"))
        #expect(allowed.value == 1)
        // One cause: it leads alone, with nothing to open; with nothing to set, the power blocker offers no button.
        let one = Reader.elements(hosted(BlockerList(blockers: [.externalPowerRequired], expanded: true, language: "en")))
        #expect(one.map(\.text) == [ReadinessBlocker.externalPowerRequired.label, BlockerAdvice.remedy(.externalPowerRequired)] && one.allSatisfy { $0.role != "AXButton" }, "\(one)")
        // A readiness picture heads it Can't take work.
        let headed = Reader.elements(hosted(BlockerList(blockers: [.leaseUnavailable], language: "en", headline: true)))
        #expect(headed.map(\.text) == ["Can't take work", ReadinessBlocker.leaseUnavailable.label, BlockerAdvice.remedy(.leaseUnavailable)], "\(headed)")
        // A held simulator alone asks for no repair: no Can't take work, no count and nothing to press, even headed.
        let held = Reader.elements(hosted(BlockerList(blockers: [.capacityOccupied], language: "en", headline: true)))
        #expect(held.map(\.text) == [ReadinessBlocker.capacityOccupied.label, BlockerAdvice.remedy(.capacityOccupied)] && held.allSatisfy { $0.role != "AXButton" }, "\(held)")
        // With no blocker to list, new work is still stopped: the words alone, with nothing to open.
        let none = Reader.elements(hosted(BlockerList(blockers: [], expanded: true, language: "en")))
        #expect(none.map(\.text) == ["Can't take work"] && none.allSatisfy { $0.role != "AXButton" }, "\(none)")
    }
    @Test func theCountAndItsDisclosureAreSpokenInEveryLanguage() async throws {
        let blockers: [ReadinessBlocker] = [.requirementsUnknown, .externalPowerRequired, .leaseUnavailable]
        for language in WorkerStrings.languages {
            let one = try #require(BlockerAdvice.more(1, language)), two = try #require(BlockerAdvice.more(2, language)), five = try #require(BlockerAdvice.more(5, language))
            #expect(BlockerAdvice.more(0, language) == nil)
            #expect(one.contains("1") && two.contains("2") && five.contains("5"), "\(language)")
            let shape = { (text: String, n: Int) in text.replacingOccurrences(of: String(n), with: "#") }
            // Each language's own plural; Japanese keeps one form for every count.
            #expect((shape(one, 1) == shape(two, 2)) == (language == "ja") && shape(two, 2) == shape(five, 5), "\(language): \(one) / \(two) / \(five)")
            #expect(language == "en" || shape(two, 2) != shape(BlockerAdvice.more(2, "en")!, 2), "\(language) falls back to English")
            // Read as VoiceOver reads it: the lead's words, then the count with its open or closed state, in the language.
            let hosting = hosted(BlockerList(blockers: blockers, language: language, allowBattery: {}))
            let said = Reader.elements(hosting)
            #expect(said.map(\.text) == [WorkerStrings.text(ReadinessBlocker.externalPowerRequired.label, language),
                                         WorkerStrings.text(BlockerAdvice.remedy(.externalPowerRequired), language),
                                         WorkerStrings.text("Allow work on battery", language), two], "\(language): \(said)")
            #expect(said.last?.value == WorkerStrings.text("Collapsed", language) && said.last?.role == "AXButton", "\(language): \(said)")
        }
        #expect(BlockerAdvice.more(2, "ja") == "ほかに問題 2 件" && BlockerAdvice.more(1, "ja") == "ほかに問題 1 件")
    }
    @Test func theMenuLeavesThisMacsDetailsToSettings() async throws {
        // What moved to the Settings window (S-22): the session identifier, this Mac's key, Xcode with its build, the
        // runtime identifiers and their count, storage, the battery switch, Unpair controller and Stop idle service.
        let uuid = #"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, key = #"[0-9a-fA-F]{64}"#
        let moved = [uuid, key, #"Xcode \d"#, #"com\.apple\.CoreSimulator"#, "Available storage", "Simulator runtimes", "Service session", "This Mac's key fingerprint"]
        for name in ServiceMenuFixture.names {
            for dark in [false, true] {
                let look = name + (dark ? " dark" : " light")
                let drawn = try await draw(state("service-" + name), dark: dark, in: scratch)
                // Every word given to VoiceOver, help included, not only what is drawn.
                let said = drawn.elements.flatMap { [$0.label, $0.value, $0.help] }
                // While a code is compared, both keys it covers are read with it (S-50); every other menu leaves them out.
                for pattern in moved where name != "connected-pending" || ![key, "This Mac's key fingerprint"].contains(pattern) {
                    #expect(!said.contains { $0.range(of: pattern, options: .regularExpression) != nil }, "\(look): \(pattern) in \(drawn.texts)")
                }
                #expect(drawn.all("AXCheckBox").isEmpty && drawn.buttons.isDisjoint(with: ["Unpair controller", "Stop idle service", "Copy"])
                        && !drawn.buttons.contains { $0.hasPrefix("Copy ") }, "\(look): \(drawn.elements)")
                // Each shows the one way to them.
                #expect(drawn.button("Settings…")?.enabled == true, "\(look): \(drawn.buttons)")
            }
        }
        // The window holds them, under its four headings, with the controls that left the menu.
        let settings = try await draw(state("settings-connected"), in: scratch)
        #expect(settings.headings == ["Fixture preview"] + WorkerSettingsView.sections, "\(settings.headings)")
        #expect(settings.has("Service session: " + PreviewServiceTransport.session.sessionID.uuidString) && settings.has("Xcode 26.1 (17B55)")
                && settings.mentions("This Mac's key fingerprint: ") && settings.has("Available storage: 50 GB"), "\(settings.texts)")
        // Since S-51 each identifier and path has its own Copy, and the two endings close the window.
        #expect(settings.buttons == ["Copy This Mac's key fingerprint", "Copy Controller", "Copy Service session", "Copy Cache folder", "Copy Working folder",
                                     "Copy Evidence folder", "Unpair controller", "Stop idle service"]
                && settings.all("AXCheckBox").map(\.label) == ["Allow work on battery"], "\(settings.elements)")
        // In every language the control is that language's words, never the English key.
        for language in WorkerStrings.languages.dropFirst() {
            let drawn = try await draw(state("service-connected"), language: language, in: scratch)
            let words = WorkerStrings.text("Settings…", language)
            #expect(words != "Settings…" && drawn.button(words) != nil && drawn.button("Settings…") == nil, "\(language): \(drawn.buttons)")
        }
    }

    @Test func theMenuIs290PointsWideAndEndsInOneFooter() async throws {
        #expect(MenuFooter.width == 290)
        // The short-display states hold this footer too; their scrolling is tested on its own (S-53).
        let menus = InterfaceReview.states.filter { [.menu, .service].contains($0.kind) && !$0.fixture.hasPrefix(ShortDisplay.prefix) }
        #expect(menus.count == ReviewKind.menu.names.count + ServiceMenuFixture.names.count)
        for state in menus {
            // What the footer must say of the Studio: the fixture menu has no service, so it is never paired.
            let studio = state.kind == .service
                ? MenuFooter.studio(try await ServiceMenuFixture.connection(state.fixture).pairing, language: "en") : MenuFooter.Studio(words: "Not paired")
            for dark in [false, true] {
                let look = state.stem + (dark ? " dark" : " light")
                let drawn = try await draw(state, dark: dark, in: scratch)
                #expect(drawn.image.pixelsWide == 580 && drawn.size.width == 290 && drawn.fits, "\(look): \(drawn.size)")
                // It ends in the one footer: the Studio, then Settings…, then Quit menu, and nothing after Quit menu.
                let said = drawn.elements.filter { $0.role != "AXImage" }
                let footer = Array(said.suffix(3))
                #expect(footer.map(\.text) == [studio.words, "Settings…", MenuFooter.quitKey] && footer.map(\.role) == ["AXStaticText", "AXButton", "AXButton"], "\(look): \(said)")
                #expect(said.filter { $0.text == MenuFooter.quitKey || $0.text == "Settings…" }.count == 2, "\(look): \(said)")
                // Since S-51 the Studio has its own line, and Settings… and Quit menu share the row under it; every
                // other element stands above the footer. Accessibility frames rise upward.
                let settings = footer[1], quit = footer[2]
                #expect(settings.frame.minY < quit.frame.maxY && settings.frame.maxY > quit.frame.minY && settings.frame.maxX <= quit.frame.minX,
                        "\(look): \(footer.map(\.frame)) is not one row")
                #expect(footer[0].frame.minY >= max(settings.frame.maxY, quit.frame.maxY) - 0.5, "\(look): the Studio shares the controls' row")
                let top = footer.map(\.frame.maxY).max() ?? 0
                for element in said.dropLast(3) { #expect(element.frame.minY >= top - 0.5, "\(look): \(element) is drawn below the footer") }
                // Quitting closes only the menu: the button says the service keeps running, and its help says so too.
                #expect(quit.enabled && quit.help == "Closes only this menu. The service keeps running.", "\(look): \(quit.help)")
                #expect(!drawn.buttons.contains("Refresh service") && !drawn.mentions("Quitting closes only this menu") && !drawn.has("Quit"), "\(look): \(drawn.elements)")
            }
        }
        // A paired Mac's footer is never a controller identifier: the fixtures carry no address, so their status names it.
        let connected = try await draw(state("service-connected"), in: scratch)
        #expect(connected.elements.filter { $0.role != "AXImage" }.suffix(3).first?.text == "Paired controller", "\(connected.texts)")
        // In every language the footer is that language's words, still last.
        for language in WorkerStrings.languages.dropFirst() {
            for stem in ["service-connected", "service-not-installed", "active"] {
                let drawn = try await draw(state(stem), language: language, in: scratch)
                let words = try #require(drawn.elements.filter { $0.role != "AXImage" }.suffix(3).map(\.text) as [String]?)
                let studio = WorkerStrings.text(stem == "service-connected" ? "Paired controller" : "Not paired", language)
                #expect(words == [studio, WorkerStrings.text("Settings…", language), WorkerStrings.text(MenuFooter.quitKey, language)] && drawn.fits, "\(stem) \(language): \(words)")
            }
            // At 290 points the app's name keeps one line: where it and the status do not fit side by side whole, the
            // status goes under the name rather than either being broken inside a word.
            let setup = try await draw(state("service-not-installed"), language: language, in: scratch)
            let name = try #require(lines(setup, "Signalbox Worker").first, "\(language): \(setup.texts)")
            let status = try #require(lines(setup, WorkerStrings.text("Setup", language)).first, "\(language): \(setup.texts)")
            #expect(name.frame.height < 36 && status.frame.height < 30, "\(language): name \(name.frame.height) pt, status \(status.frame.height) pt")
        }
    }

    @Test func theFooterNamesTheStudioByItsAddressOrItsPairingAndNeverByAnIdentifier() async throws {
        let approved = try PairingFixture.record(mode: "approved").snapshot, unpaired = try PairingFixture.record(mode: "unpaired").snapshot
        let pending = try PairingFixture.record(mode: "pending").snapshot
        #expect(approved.controller != nil && approved.address == nil && unpaired.controller == nil && pending.controller == nil)
        #expect(MenuFooter.studio(nil, language: "en") == .init(words: "Not paired"))
        #expect(MenuFooter.studio(unpaired, language: "en") == .init(words: "Not paired") && MenuFooter.studio(pending, language: "en") == .init(words: "Not paired"))
        // Paired with no address reported: the pairing's own status, never the controller's installation identifier.
        #expect(MenuFooter.studio(approved, language: "en") == .init(words: "Paired controller"))
        var gone = approved; gone.status = "Paired controller unavailable"
        #expect(MenuFooter.studio(gone, language: "en") == .init(words: "Paired controller unavailable"))
        var blank = approved; blank.address = ""
        #expect(MenuFooter.studio(blank, language: "en") == .init(words: "Paired controller"))
        // An address the service reports is the Studio's name in the footer, with the pairing status as help.
        var addressed = approved; addressed.address = "studio.example"
        #expect(MenuFooter.studio(addressed, language: "en") == .init(words: "studio.example", help: "Paired controller"))
        #expect(MenuFooter.studio(addressed, language: "de") == .init(words: "studio.example", help: "Gekoppelter Controller"))
        #expect(MenuFooter.studio(nil, language: "ja").words == WorkerStrings.text("Not paired", "ja"))
        // Drawn in the real menu, the address ends the menu's text and its status is the line's help.
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: PreviewServiceTransport(pairing: addressed))
        await connection.refresh()
        var elements: [Element] = []
        Reader.switchOn()
        NativePairingCapture.inspector = { view in elements = Reader.elements(view) }
        defer { NativePairingCapture.inspector = nil }
        _ = try NativeServiceMenuCapture.png(connection: connection, language: "en", dark: false)
        let footer = elements.filter { $0.role != "AXImage" }.suffix(3)
        #expect(footer.map(\.text) == ["studio.example", "Settings…", MenuFooter.quitKey] && footer.first?.help == "Paired controller", "\(elements)")
        #expect(!elements.contains { $0.text.contains(approved.controller?.machine.installationID.uuidString ?? "-") }, "\(elements)")
        connection.disconnect()
    }

    @Test func theFootersWordsAreInAllFiveLanguagesAndTheOldQuitIsGone() throws {
        for key in [MenuFooter.quitKey, "Not paired", "Closes only this menu. The service keeps running."] {
            for language in WorkerStrings.languages {
                let words = WorkerStrings.text(key, language)
                #expect(!words.isEmpty && (language == "en") == (words == key), "\(key) \(language): \(words)")
            }
        }
        // The scene's own Quit row moved into the footer as Quit menu, so nothing uses the old key and it left the catalogue;
        // since S-51 the button says the service keeps running, and the bare Quit menu key left too.
        let catalogue = try JSONSerialization.jsonObject(with: Data(contentsOf: repository.appendingPathComponent("Resources/Localizable.xcstrings"))) as? [String: Any]
        let keys = try #require(catalogue?["strings"] as? [String: Any])
        #expect(keys["Quit"] == nil && keys["Quit menu"] == nil && keys[MenuFooter.quitKey] != nil && keys["Not paired"] != nil)
        let views = repository.appendingPathComponent("Apps/Worker")
        for file in try FileManager.default.contentsOfDirectory(atPath: views.path) where file.hasSuffix(".swift") {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            #expect(source.range(of: #""Quit"\s*[,)]"#, options: .regularExpression) == nil, "\(file) still uses the old Quit key")
            #expect(!source.contains(#""Refresh service""#) && !source.contains(#""Quitting closes only this menu""#), "\(file)")
        }
    }

    @Test func agesAppearOnlyWhenContactIsStale() async throws {
        // Every line that says an age, in the old words or the new.
        func ages(_ drawn: [Element]) -> [String] {
            drawn.map(\.text).filter { text in ["seconds ago", "s ago", "Observation age", "Last controller contact", "Last heard"].contains { text.contains($0) } }
        }
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Current: no age line; the status, which already says this Mac is in contact, keeps the age as help.
            let connected = try await draw(state("service-connected"), dark: dark, in: scratch)
            #expect(ages(connected.elements).isEmpty && !connected.has("Current observation"), "\(look): \(connected.texts)")
            let eligible = try #require(lines(connected, "Eligible").first, "\(look): \(connected.texts)")
            #expect(eligible.help == "Last heard 0 s ago", "\(look): \(eligible) help “\(eligible.help)”")
            // Stale: Out of contact, then exactly one line naming the older contact's age (drawn in stale, which
            // theStatesThatStopWorkWearTheirColoursAndResultsStayNeutral holds); the status does not say it a second time.
            let stale = try await draw(state("service-connected-stale"), dark: dark, in: scratch)
            // Since S-48 the place carries it: old capacity is muted as Last known with that age, said once.
            #expect(ages(stale.elements) == ["Last known 35 s ago"], "\(look): \(stale.texts)")
            let out = try #require(lines(stale, "Out of contact").first, "\(look): \(stale.texts)")
            #expect(out.help.isEmpty, "\(look): \(out.help)")
        }
        // No other real menu says an age: each is current, or has no contact to age.
        for name in ServiceMenuFixture.names where name != "connected-stale" {
            let drawn = try await draw(state("service-" + name), in: scratch)
            #expect(ages(drawn.elements).isEmpty, "\(name): \(drawn.texts)")
        }
        // A readiness picture of current contact says so and keeps the age as help; lost contact says it over 60 s.
        let ready = try await draw(state("readiness-capabilities"), in: scratch), gone = try await draw(state("readiness-unavailable"), in: scratch)
        #expect(ages(ready.elements).isEmpty && lines(ready, "Current observation").first?.help == "Last heard 2 s ago", "\(ready.elements)")
        #expect(ages(gone.elements) == ["Last heard 65 s ago"] && !gone.has("Contact unknown"), "\(gone.texts)")
        // Contact nobody has heard of keeps its own words, and is neither aged nor shown as current.
        let unheard = NativeReadinessReceiver(source: ReadinessFixture.source).contact(clock: FixedMonotonicClock(nanoseconds: 1))
        #expect(ReadinessView.lastHeard(unheard) == nil && ReadinessView.currentHeard(unheard, "en") == nil && ReadinessView.currentHeard(nil, "en") == nil)
        var said: [Element] = []
        NativePairingCapture.inspector = { view in said = Reader.elements(view) }
        defer { NativePairingCapture.inspector = nil }
        _ = try NativeReadinessCapture.png(contact: unheard, language: "en", dark: false)
        #expect(said.contains { $0.text == "Contact unknown" } && said.contains { $0.text == "Controller contact unknown" }, "\(said.map(\.text))")
        #expect(ages(said).isEmpty && !said.contains { $0.text == "Current observation" }, "\(said.map(\.text))")
        // The older of the two contacts is the one named, and only a current contact's age becomes help.
        #expect(ReadinessView.currentHeard(ReadinessFixture.contact("stale"), "en") == nil && ReadinessView.currentHeard(ReadinessFixture.contact("capabilities"), "en") == "Last heard 2 s ago")
        let studioLate = NativeReadinessContact(report: nil, source: ReadinessFixture.contact("capabilities").source, controllerAgeNanoseconds: 41_500_000_000)
        #expect(ReadinessView.lastHeard(studioLate) == 41_500_000_000 && ReadinessView.heard(41_500_000_000, "en") == "Last heard 41 s ago")
        // One whole sentence in each language's own order and plural: the number sits where the language puts it.
        #expect(ReadinessView.heard(35_000_000_000, "en") == "Last heard 35 s ago" && ReadinessView.heard(1_000_000_000, "en") == "Last heard 1 second ago")
        #expect(ReadinessView.heard(35_000_000_000, "de") == "Zuletzt vor 35 s gehört" && ReadinessView.heard(1_000_000_000, "de") == "Zuletzt vor 1 Sekunde gehört")
        #expect(ReadinessView.heard(0, "fr") == "Dernier signal il y a 0 seconde" && ReadinessView.heard(35_000_000_000, "ja") == "最終応答は35秒前")
        for language in WorkerStrings.languages.dropFirst() {
            let drawn = try await draw(state("service-connected-stale"), language: language, in: scratch)
            // Since S-48 the stale menu says the age once, as the place's Last known line.
            let words = AttemptDetailView.count("Last known %lld s ago", Int(ServiceMenuFixture.staleContactNanoseconds / 1_000_000_000), language)
            #expect(words != "Last known 35 s ago" && words.contains("35") && drawn.has(words) && !drawn.has("Last known 35 s ago"), "\(language): \(drawn.texts)")
        }
    }

    @Test func noSentenceIsJoinedFromAWordAColonAndANumber() throws {
        // A source scan, as S-16's: a translated word, ": ", a number and more translated words, the way the age once
        // read "Observation age: 2 seconds ago", is English word order with no plural. An age is one whole key.
        let views = repository.appendingPathComponent("Apps/Worker")
        let files = try FileManager.default.contentsOfDirectory(atPath: views.path).filter { $0.hasSuffix(".swift") }
        #expect(files.contains("ReadinessView.swift") && files.count > 10, "\(files)")
        let joined = #"text\([^)]*\)\s*\+\s*": "\s*\+\s*String\([^\n]*\+\s*" "\s*\+\s*(WorkerStrings\.)?text\("#
        for file in files {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            for pattern in [joined, #""seconds ago""#, #""Observation age""#, #""Last controller contact""#] {
                #expect(source.range(of: pattern, options: .regularExpression) == nil, "\(file) has \(pattern)")
            }
        }
        // The pattern does find the shape it refuses.
        let old = #"Text(text("Observation age") + ": " + String(age / 1_000_000_000) + " " + text("seconds ago"))"#
        #expect(old.range(of: joined, options: .regularExpression) != nil)
        // Nor is a label joined to a number with an English ": " (B-10): such a line is one translated template, so
        // French keeps its space before the colon and Japanese its full-width colon (D-08). The four views that
        // drew these lines join no ": " at all.
        let counted = #"\)\s*\+\s*": "\s*\+\s*String\("#
        let colon = #"\+\s*": "|": "\s*\+"#
        for file in files {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            #expect(source.range(of: counted, options: .regularExpression) == nil, "\(file) joins a label and a number with \": \"")
            if ["AdmissionView.swift", "ArtifactView.swift", "AttemptDetailView.swift", "WorkerSettingsView.swift"].contains(file) {
                #expect(source.range(of: colon, options: .regularExpression) == nil, "\(file) joins a label and a value with \": \"")
            }
        }
        for line in [#"Label(text("Failed") + ": " + String(report.count(.failed)), systemImage: "xmark")"#,
                     #"Text(text("Available storage") + ": " + String(bytes / 1_000_000_000) + " GB")"#] {
            #expect(line.range(of: counted, options: .regularExpression) != nil && line.range(of: colon, options: .regularExpression) != nil, "\(line)")
        }
        #expect(#".spoken(text("Controller") + ": " + address)"#.range(of: colon, options: .regularExpression) != nil)
        let readiness = try String(contentsOf: views.appendingPathComponent("ReadinessView.swift"), encoding: .utf8)
        #expect(readiness.contains(#""Last heard %lld s ago""#))
    }

    /// B-10. A label and its value are one line in each language's own punctuation, from one template.
    @Test func labelAndValueLinesUseEachLanguagesOwnColon() async throws {
        let expected = ["en": "Label: 1", "es": "Label: 1", "de": "Label: 1", "fr": "Label : 1", "ja": "Label：1"]
        #expect(Set(expected.keys) == Set(WorkerStrings.languages))
        for language in WorkerStrings.languages {
            #expect(WorkerStrings.labelled("Label", "1", language) == expected[language], "\(language): \(WorkerStrings.labelled("Label", "1", language))")
        }
        let catalogue = try JSONSerialization.jsonObject(with: Data(contentsOf: repository.appendingPathComponent("Resources/Localizable.xcstrings"))) as? [String: Any]
        let template = try #require((catalogue?["strings"] as? [String: Any])?[WorkerStrings.labelTemplate] as? [String: Any])
        #expect(Set(((template["localizations"] as? [String: Any]) ?? [:]).keys) == Set(WorkerStrings.languages))
        // Drawn: the settings window's storage line and the admission panel's reservation count.
        for language in ["fr", "ja"] {
            let settings = try await draw(state("settings-connected"), language: language, in: scratch)
            let storage = WorkerStrings.labelled(WorkerStrings.text("Available storage", language), "50 GB", language)
            #expect(storage.hasSuffix(language == "fr" ? " : 50 GB" : "：50 GB") && settings.has(storage), "\(language): \(settings.texts)")
            #expect(!settings.texts.contains { $0.contains(WorkerStrings.text("Available storage", language) + ": ") }, "\(language): \(settings.texts)")
            let admission = try await draw(state("admission-competing"), language: language, in: scratch)
            let reserved = WorkerStrings.labelled(WorkerStrings.text("Simulators reserved", language), "1", language)
            #expect(admission.has(reserved), "\(language): \(admission.texts)")
        }
    }
    @Test func onlyThePlaceAndTheStatesThatStopWorkNameAStatusColour() throws {
        // A source scan: the status roles and their mappings are named only in the palette and the three views
        // that draw the place, contact and blockers, so every result and record stays neutral.
        let views = repository.appendingPathComponent("Apps/Worker")
        let files = try FileManager.default.contentsOfDirectory(atPath: views.path).filter { $0.hasSuffix(".swift") }
        // S-19's setup steps draw their one prominent control in the held fill with heldText on it.
        // S-20's large simulator place draws the place's roles on its own ground.
        let owners: Set = ["Palette.swift", "ReadinessView.swift", "AdmissionView.swift", "WorkerMenu.swift", "MenuStatus.swift", "SetupSteps.swift",
                           "SimulatorPlaceView.swift"]
        #expect(owners.isSubset(of: files), "\(files)")
        let status = #"\bPalette\s*\.\s*(held|heldText|freeOutline|unconfirmed|waste|attention|stale|place|placeWords|placeSymbol|blocker|contact|admission|status)\b"#
        let named = #"\.(held|heldText|freeOutline|unconfirmed|waste|attention|stale)\s*\.\s*color\b"#
        for file in files where !owners.contains(file) {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            for pattern in [status, named, #"\bPlaceLabel\b"#, #"\bPlaceGround\b"#, #"\bHatch\b"#] {
                #expect(source.range(of: pattern, options: .regularExpression) == nil, "\(file) names \(pattern)")
            }
        }
        // And each owner does draw with them, so the scan is not passing over an empty set: a place, or the setup
        // step's control in the held fill.
        for file in owners.subtracting(["Palette.swift"]) {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            let draws = file == "SetupSteps.swift" ? #"\bPalette\.held\.color\b"# : file == "SimulatorPlaceView.swift" ? #"\bPlaceGround\("# : #"\bPlaceLabel\("#
            #expect(source.range(of: draws, options: .regularExpression) != nil, "\(file)")
        }
    }
}

extension InterfaceStateTests {
    @Test func liveMenuSpeaksAndAcceptsTheShortcutInEveryLanguage() async throws {
        Reader.switchOn()
        for language in WorkerStrings.languages {
            let menu = try await ServiceMenuFixture.connection("work-testing")
            let hosting = NSHostingView(rootView: WorkerServiceMenu(connection: menu, language: language))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 290, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = hosting
            defer { window.contentView = nil; window.close() }
            let actions: [(WorkerControl, String, UInt16)] = [
                (.pause, "p", 35), (.resume, "p", 35), (.stopAfterCurrentWork, "d", 2), (.stopCurrentWork, ".", 47)
            ]
            for (index, entry) in actions.enumerated() {
                let (action, character, code) = entry
                let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                    charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
                let spoken = WorkerStrings.text(action.label, language)
                hosting.layoutSubtreeIfNeeded()
                let nodes = Reader.elements(hosting)
                #expect(nodes.contains { $0.text == ServiceMenuFixture.busyWork })
                // Both stops share one Stop menu (S-49); Pause or Resume keeps its own button.
                let control = action == .pause || action == .resume ? spoken : WorkerStrings.text("Stop…", language)
                #expect(nodes.contains { ["AXButton", "AXMenuButton"].contains($0.role) && $0.label == control && $0.enabled }, "\(nodes)")
                #expect(language == "en" || spoken != action.label)
                try #require(window.performKeyEquivalent(with: key), "\(language) \(action)")
                if action == .stopCurrentWork {
                    // The shortcut only asks, naming the job; Stop now sends it.
                    #expect(menu.stopConfirmation?.work.title == ServiceMenuFixture.busyWork && menu.preview?.replies.count == index)
                    await menu.confirmStopNow()
                }
                for _ in 0..<20 where menu.preview?.replies.count == index { try await Task.sleep(for: .milliseconds(10)) }
                #expect(!menu.controls.contains(action))
                #expect(menu.preview?.replies.last?.action == action.rawValue)
            }
            #expect(ServiceMenuFixture.record("shortcut", menu).replies.map(\.action) == actions.map { $0.0.rawValue })
        }
    }

    @Test func staleServiceWorkIsLastKnown() async throws {
        let preview = PreviewServiceTransport(pairing: try PairingFixture.record(mode: "approved").snapshot,
                                              readiness: ServiceMenuFixture.readiness("connected-stale"))
        preview.value.work = ServiceWork(partition: "unit-a", title: nil, stage: .transfer)
        let menu = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: preview)
        await menu.refresh()
        Reader.switchOn()
        var lines: [String] = []
        NativePairingCapture.inspector = { lines = Reader.elements($0).map(\.text) }
        defer { NativePairingCapture.inspector = nil }
        for _ in 0..<2 {
            _ = try NativeServiceMenuCapture.png(connection: menu, language: "en", dark: false)
            #expect(lines.contains("Last known: Receiving artifact") && lines.contains("Partition · unit-a"), "\(lines)")
            #expect(MenuBarStatus.of(menu) == .unavailable && menu.admissionAction == nil)
            menu.disconnect()
        }
    }
    // MARK: S-52 — whether a recorded result counts
    private func hosted(_ detail: AttemptDetailView) -> NSHostingView<AnyView> {
        Reader.switchOn()
        let hosting = NSHostingView(rootView: AnyView(detail.padding(20).frame(width: 440, alignment: .topLeading)))
        hosting.frame = NSRect(x: 0, y: 0, width: 440, height: 1600); hosting.layoutSubtreeIfNeeded()
        return hosting
    }
    /// What the drawn attempt says before and after Details is pressed, as VoiceOver reads it.
    private func opened(_ detail: AttemptDetailView, language: String = "en") async throws -> (before: [Element], after: [Element]) {
        let hosting = hosted(detail)
        let before = Reader.elements(hosting)
        #expect(Reader.press(hosting, WorkerStrings.text("Details", language)), "\(before)")
        var after: [Element] = []
        for _ in 0..<20 where after.count <= before.count {
            try await Task.sleep(for: .milliseconds(50)); hosting.layoutSubtreeIfNeeded(); after = Reader.elements(hosting)
        }
        return (before, after)
    }
    @Test func aResultSaysOneOutcomeOneCountAndEachFailureOnce() async throws {
        let root = URL(fileURLWithPath: scratch.root)
        let passed = try UnitExecutionFixture.run("passed", scratch: root), failed = try ReceiptFixture.run("failed", scratch: root)
        let refused = try UnitExecutionFixture.run("refused", scratch: root), delivered = try ReceiptFixture.run("delivered", scratch: root)
        let verdicts = Set(ExecutionVerdict.allCases.map(\.label)), stages = Set(ExecutionStage.allCases.map(\.label))
        let old = ["Tests executed", "Passed", "Failed", "Skipped", "Failed tests"].map { $0 + ": " }
        for (name, detail, outcome, summary) in [
            ("passed", AttemptDetailView(report: passed.report), "Tests passed", "4 tests run · 3 passed · 1 skipped"),
            ("delivered", AttemptDetailView(report: delivered.report, receipt: delivered.receipt, upload: delivered.upload), "Tests passed", "4 tests run · 3 passed · 1 skipped"),
            ("failed", AttemptDetailView(report: failed.report, receipt: failed.receipt, upload: failed.upload), "Tests failed", "3 tests run · 2 passed · 1 failed"),
        ] {
            let said = Reader.elements(hosted(detail)).map(\.text)
            // One outcome: the verdict alone, with no stage line beside it.
            #expect(said.filter { verdicts.contains($0) || stages.contains($0) } == [outcome], "\(name): \(said)")
            // One count summary, in one line, and none of the old per-outcome lines.
            #expect(said.filter { $0.contains("tests run") || $0.contains("test run") } == [summary], "\(name): \(said)")
            #expect(!said.contains { line in old.contains { line.hasPrefix($0) } } && !said.contains { $0.contains("failed test") || $0.contains("skipped test") }, "\(name): \(said)")
        }
        // The attempt and its receipt both name the failure; it is said once.
        let failure = "Fixture.app · FixtureTests/testKeepsItsTicket()"
        #expect(failed.report.tests.contains { $0.outcome == .failed } && failed.receipt.failed.count == 1)
        let said = Reader.elements(hosted(AttemptDetailView(report: failed.report, receipt: failed.receipt, upload: failed.upload))).map(\.text)
        #expect(said.filter { $0.contains("testKeepsItsTicket") } == [failure], "\(said)")
        var crowd = failed.report
        crowd.tests = (0..<12).map { UnitExecutionFixture.test("testNumber\($0)()", .failed) } + crowd.tests
        let crowded = AttemptDetailView.outcome(crowd, failed.receipt, language: "en").map(\.text)
        #expect(crowded.filter { $0.hasPrefix("Fixture.app · ") }.count == AttemptDetailView.shownFailures && crowded.contains("+5")
                && AttemptDetailView.failures(crowd, failed.receipt).count == 13, "\(crowded)")
        // A refusal ran no tests: it is refused and why, with no count and no failure invented for it.
        let turnedAway = Reader.elements(hosted(AttemptDetailView(report: refused.report))).map(\.text)
        #expect(turnedAway.contains("Order refused") && turnedAway.contains("Simulator UI tests are not enabled"), "\(turnedAway)")
        #expect(!turnedAway.contains { $0.contains("run") || $0.contains("failed") || $0.contains("passed") } && AttemptDetailView.summary(refused.report, language: "en") == nil, "\(turnedAway)")
        var early = failed.report
        early.beforeAnyTest = true
        #expect(AttemptDetailView.summary(early, language: "en") == nil && AttemptDetailView.summary(ExecutionReport(), language: "en") == nil)
        // A finished run with no tests says so, as a count of none, and claims nothing passed.
        let none = try UnitExecutionFixture.run("inconclusive", scratch: root)
        #expect(AttemptDetailView.summary(none.report, language: "en") == "0 tests run")
    }
    @Test func deliveryStaysDistinctAndNoReceiptClaimsAGate() throws {
        let root = URL(fileURLWithPath: scratch.root)
        let delivered = try ReceiptFixture.run("delivered", scratch: root), interrupted = try ReceiptFixture.run("interrupted", scratch: root)
        let late = try RecoveryFixture.run("late-success", scratch: root)
        let receipt = delivered.receipt
        func delivery(_ upload: UploadReport?) -> String { AttemptDetailView.evidence(receipt, upload, language: "en")[1].text }
        // Received, still sending, withheld, and no word at all: four different lines.
        let said = [delivery(delivered.upload), delivery(UploadReport(stage: .sending)), delivery(try #require(late.uploads.last)), delivery(nil)]
        #expect(said == ["Studio holds the receipt", "Sending receipt", "Receipt withheld — attempt no longer current", "Receipt not sent"] && Set(said).count == 4, "\(said)")
        #expect(Set(UploadStage.allCases.map(\.label)).count == UploadStage.allCases.count && delivery(interrupted.upload) == UploadStage.interrupted.label)
        // The Studio's word, never this Mac's: a passing receipt the Studio holds is pending, an unsent one unknown.
        let claims = ["Gate passed", "Landed", "Accepted"]
        for (name, report, receipt, upload) in [("delivered", delivered.report, delivered.receipt, delivered.upload),
                                                ("interrupted", interrupted.report, interrupted.receipt, interrupted.upload),
                                                ("late-success", late.report, try #require(late.receipt), late.uploads.last)] {
            let lines = (AttemptDetailView.outcome(report, receipt, language: "en") + AttemptDetailView.evidence(receipt, upload, language: "en")
                         + AttemptDetailView.details(report, receipt, upload, language: "en")).map(\.text)
            #expect(!lines.contains { claims.contains($0) }, "\(name): \(lines)")
            #expect(receipt.fullGateProof == false)
        }
        #expect(AttemptDetailView.evidence(receipt, delivered.upload, language: "en").suffix(3).map(\.text) == ["Gate pending", "Landing pending", "Acceptance pending"])
        #expect(AttemptDetailView.evidence(receipt, interrupted.upload, language: "en").suffix(3).map(\.text) == ["Gate status unknown", "Landing status unknown", "Acceptance status unknown"])
        // With no receipt there is no delivery and no gate line at all.
        let passed = try UnitExecutionFixture.run("passed", scratch: root)
        let alone = Reader.elements(hosted(AttemptDetailView(report: passed.report))).map(\.text)
        #expect(!alone.contains { $0.hasPrefix("Gate") || $0.hasPrefix("Landing") || $0.hasPrefix("Acceptance") || $0.contains("Receipt") }, "\(alone)")
    }
    @Test func fencingLeadsAndOutstandingCleanupSurvivesAPass() async throws {
        let root = URL(fileURLWithPath: scratch.root)
        // A quarantined attempt whose tests passed: why it cannot count comes first, then its one test summary, beside the
        // receipt and the cleanup.
        let quarantined = try await draw(state("recovery-quarantined"), in: scratch)
        let texts = quarantined.texts
        let start = try #require(texts.firstIndex(of: "Unit partition attempt"), "\(texts)")
        #expect(Array(texts[(start + 1)...].prefix(4)) == ["Attempt fenced: Authorization expired", "Its result cannot count toward a gate", "Unable to verify",
                                                         "Checks not met: cleanup, authority"], "\(texts)")
        #expect(quarantined.has("4 tests run · 3 passed · 1 skipped") && quarantined.has("Cleanup not confirmed")
                && quarantined.has("Receipt withheld — attempt no longer current") && quarantined.has("Evidence complete"), "\(texts)")
        // The same order for every replay that fences its attempt, collapsed.
        for stem in ["recovery-disconnect", "recovery-late-success", "drain-stop-current"] {
            let drawn = try await draw(state(stem), in: scratch)
            let at = try #require(drawn.texts.firstIndex(of: "Unit partition attempt"), "\(stem): \(drawn.texts)")
            #expect(drawn.texts[at + 1].hasPrefix("Attempt fenced: ") && drawn.texts[at + 2] == "Its result cannot count toward a gate", "\(stem): \(drawn.texts)")
            #expect(drawn.texts.contains { $0.contains("tests run") }, "\(stem): \(drawn.texts)")
        }
        // A pass with its cleanup outstanding keeps saying so.
        var pass = try UnitExecutionFixture.run("passed", scratch: root).report
        pass.cleanupConfirmed = false
        let outstanding = AttemptDetailView.outcome(pass, nil, language: "en").map(\.text)
        #expect(outstanding.first == "Tests passed" && outstanding.last == "Cleanup not confirmed", "\(outstanding)")
        #expect(AttemptDetailView.eligibility(pass, language: "en").isEmpty)
        // Recovery names the fence before the attempt it fenced.
        let recovery = try RecoveryFixture.run("quarantined", scratch: root).recovery
        let lines = RecoveryView.lines(recovery, language: "en").map(\.text)
        let fence = try #require(lines.firstIndex(of: "Attempt fenced: Authorization expired")), which = try #require(lines.firstIndex { $0.hasPrefix("unit-residual · ") })
        #expect(lines.first == "Capacity quarantined — cleanup not confirmed" && fence < which && lines.contains("Cleanup not confirmed"), "\(lines)")
    }
    @Test func detailsOpenOnTheRecordedFactsWithoutRepeatingThem() async throws {
        let root = URL(fileURLWithPath: scratch.root)
        for stem in ["receipt-failed", "recovery-quarantined", "receipt-delivered"] {
            // The replay as the export records it, and the same replay drawn, closed and then opened.
            let drawn = try await draw(state(stem), in: scratch)
            #expect(drawn.button("Details")?.value == "Collapsed", "\(stem): \(drawn.elements)")
            let report: ExecutionReport, receipt: EvidenceReceipt, upload: UploadReport?
            if stem.hasPrefix("receipt-") {
                let replay = try JSONDecoder().decode(ReceiptFixture.Replay.self, from: drawn.record); report = replay.report; receipt = replay.receipt; upload = replay.upload
            } else {
                let replay = try JSONDecoder().decode(RecoveryFixture.Replay.self, from: drawn.record)
                report = replay.report; receipt = try #require(replay.receipt); upload = replay.uploads.last
            }
            let (before, after) = try await opened(AttemptDetailView(report: report, receipt: receipt, upload: upload))
            #expect(before.map(\.text) == Array(drawn.texts.drop { $0 != "Unit partition attempt" }.prefix(before.count)), "\(stem): \(before) \(drawn.texts)")
            let disclosed = Array(after.map(\.text).dropFirst(before.count))
            #expect(after.first { $0.text == "Details" }?.value == "Expanded" && disclosed == AttemptDetailView.details(report, receipt, upload, language: "en").map(\.text), "\(stem): \(disclosed)")
            // Nothing opened is said above it, and everything recorded is there: each file with its size and checksum,
            // the identifiers and the transfer.
            #expect(Set(disclosed).isDisjoint(with: before.map(\.text)), "\(stem)")
            for item in receipt.items {
                #expect(disclosed.contains { $0.hasPrefix(item.path + " · ") } && disclosed.contains("SHA-256: " + item.sha256), "\(stem): \(item.path)")
            }
            let attempt = try #require(report.attempt)
            for line in ["Partition: " + attempt.partitionID, "Attempt generation: " + String(attempt.generation), "Exit code: " + String(try #require(report.exitCode)),
                         "Candidate: " + (try #require(report.candidateTree)), "Manifest hash: " + (try #require(report.manifestDigest))] {
                #expect(disclosed.contains(line), "\(stem) lacks \(line): \(disclosed)")
            }
            #expect(disclosed.contains { $0.hasPrefix("Receipt reference: ") } == (upload?.reference != nil), "\(stem)")
            #expect(disclosed.contains { $0.contains("sent · ") } == (upload.map { $0.stage != .notSent && $0.stage != .withheld } ?? false), "\(stem)")
            // A long checksum is drawn in groups of eight and spoken whole.
            let sum = try #require(AttemptDetailView.details(report, receipt, upload, language: "en").first { $0.text.hasPrefix("SHA-256: ") })
            #expect(sum.drawn == "SHA-256: " + PairingView.grouped(String(sum.text.dropFirst(9))) && !(sum.drawn ?? "").dropFirst(9).contains("-"))
            // Drawn closed and open, kept with the test's results for the record.
            let closed = try NativePairingCapture.render(AttemptDetailView(report: report, receipt: receipt, upload: upload).padding(20).frame(width: 440, alignment: .leading)
                .foregroundStyle(Palette.text.color).background(Palette.surface.color))
            let open = try NativePairingCapture.render(AttemptDetailView(report: report, receipt: receipt, upload: upload, expanded: true).padding(20).frame(width: 440, alignment: .leading)
                .foregroundStyle(Palette.text.color).background(Palette.surface.color))
            #expect(try #require(NSBitmapImageRep(data: open)).pixelsHigh > (try #require(NSBitmapImageRep(data: closed))).pixelsHigh + 200, "\(stem)")
            Attachment.record(closed, named: stem + "-collapsed.png")
            Attachment.record(open, named: stem + "-expanded.png")
        }
        // Missing details stay absent: nothing to open for an attempt that recorded none, only the code for a refusal.
        #expect(AttemptDetailView.details(ExecutionReport(), nil, nil, language: "en").isEmpty)
        #expect(!Reader.elements(hosted(AttemptDetailView(report: ExecutionReport()))).contains { $0.role == "AXButton" })
        let refused = try UnitExecutionFixture.run("refused", scratch: root).report
        let code = AttemptDetailView.details(refused, nil, nil, language: "en").map(\.text)
        #expect(code.allSatisfy { !$0.hasPrefix("Exit code") && !$0.hasPrefix("SHA-256") && !$0.hasPrefix("Receipt reference") } && code.contains("simulatorUI"), "\(code)")
    }
    @Test func resultWordsAreSpokenInEveryLanguageWithItsOwnPlurals() async throws {
        let root = URL(fileURLWithPath: scratch.root)
        let failed = try ReceiptFixture.run("failed", scratch: root)
        let shape = { (text: String, n: Int) in text.replacingOccurrences(of: String(n), with: "#") }
        for language in WorkerStrings.languages {
            for key in ["%lld tests run", "%lld passed", "%lld failed", "%lld skipped", "%lld items sent"] {
                let one = AttemptDetailView.count(key, 1, language), two = AttemptDetailView.count(key, 2, language), five = AttemptDetailView.count(key, 5, language)
                #expect(one.contains("1") && two.contains("2") && !one.contains("%") && !one.contains("lld") && shape(two, 2) == shape(five, 5), "\(language): \(key)")
                if language != "en" { #expect(shape(two, 2) != shape(AttemptDetailView.count(key, 2, "en"), 2), "\(language) falls back to English for \(key)") }
                // Japanese keeps one form for every count; English, Spanish, French and German count nouns in two.
                if language == "ja" || (language == "de" && key != "%lld tests run" && key != "%lld items sent") || (language == "en" && !["%lld tests run", "%lld items sent"].contains(key)) {
                    #expect(shape(one, 1) == shape(two, 2), "\(language): \(key)")
                } else {
                    #expect(shape(one, 1) != shape(two, 2), "\(language): \(key)")
                }
            }
            // Drawn and read as VoiceOver reads it, in the language: the summary, then Details closed.
            let summary = try #require(AttemptDetailView.summary(failed.report, language: language))
            let (before, after) = try await opened(AttemptDetailView(report: failed.report, language: language, receipt: failed.receipt, upload: failed.upload), language: language)
            #expect(before.contains { $0.text == summary } && before.last?.value == WorkerStrings.text("Collapsed", language) && before.last?.text == WorkerStrings.text("Details", language),
                    "\(language): \(before)")
            #expect(after.count > before.count + 5 && after.contains { $0.value == WorkerStrings.text("Expanded", language) }, "\(language): \(after)")
        }
        #expect(AttemptDetailView.summary(failed.report, language: "ja") == "実行 3 件 · 成功 2 件 · 失敗 1 件")
        #expect(AttemptDetailView.summary(failed.report, language: "fr") == "3 tests exécutés · 2 réussis · 1 échoué")
        #expect(AttemptDetailView.summary(failed.report, language: "de") == "3 Tests ausgeführt · 2 bestanden · 1 fehlgeschlagen")
        #expect(AttemptDetailView.summary(failed.report, language: "es") == "3 pruebas ejecutadas · 2 superadas · 1 fallida")
        #expect(AttemptDetailView.count("%lld tests run", 0, "fr") == "0 test exécuté" && AttemptDetailView.count("%lld tests run", 1, "en") == "1 test run")
    }
}

/// A menu or Settings window hosted in its own offscreen window at the height it asks for, read as an assistive client
/// reads it (S-53). Nothing is ordered on screen and the pointer is never moved.
@MainActor private final class ShortHost {
    let hosting: NSHostingView<AnyView>
    let window: NSWindow
    init<V: View>(_ view: V, width: CGFloat) {
        hosting = NSHostingView(rootView: AnyView(view))
        let height = ceil(hosting.fittingSize.height)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        hosting.layoutSubtreeIfNeeded()
    }
    func close() { window.contentView = nil; window.close() }
    var size: NSSize { hosting.frame.size }
    /// What it says, without the scroll area and its bars, which carry no words.
    var said: [Element] { Reader.elements(hosting).filter { !["AXScrollArea", "AXScrollBar", "AXImage", "AXValueIndicator"].contains($0.role) } }
    var scrollArea: Element? { Reader.elements(hosting).first { $0.role == "AXScrollArea" } }
    private func scrollViews(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews) }
    var scrollView: NSScrollView? { scrollViews(hosting).first }
    /// Scrolls the body to its end, as a person does with the wheel or the scroll bar.
    func scrollToEnd() async throws {
        let scroll = try #require(scrollView)
        let document = try #require(scroll.documentView)
        let bottom = document.isFlipped ? max(0, document.frame.height - scroll.contentView.bounds.height) : 0
        scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom)); scroll.reflectScrolledClipView(scroll.contentView)
        try await settle()
    }
    func settle() async throws { await Task.yield(); try await Task.sleep(for: .milliseconds(60)); hosting.layoutSubtreeIfNeeded() }
    /// Inside the window, with half a point for rounding.
    func inside(_ frame: NSRect) -> Bool { frame.minX >= -0.5 && frame.maxX <= size.width + 0.5 && frame.minY >= -0.5 && frame.maxY <= size.height + 0.5 }
}

extension InterfaceStateTests {
    /// The menu states S-53 holds to a short display: idle, blocked, transfer, testing, paused testing, draining, stale,
    /// offline, unpaired and setup, and the replay outcomes the menu shows.
    @MainActor private func shortMenus() async throws -> [(String, ServiceConnection)] {
        var menus: [(String, ServiceConnection)] = []
        for name in ["connected", "connected-blocked", "work-transfer", "work-testing", "work-paused", "work-draining", "connected-stale", "connected-unpaired",
                     "not-installed", "work-result", "work-stopped", "work-restarted", "work-confirm-stop"] {
            menus.append((name, try await ServiceMenuFixture.connection(name)))
        }
        // Offline: the Studio last heard from this Mac 65 seconds ago, past stale.
        let base = ReadinessFixture.publication("capabilities")
        let offline = PreviewServiceTransport(pairing: try PairingFixture.record(mode: "approved").snapshot,
                                              readiness: .init(report: base.report, event: base.event, controllerContactAgeNanoseconds: 65_000_000_000))
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: offline)
        await connection.refresh()
        menus.append(("offline", connection))
        return menus
    }

    @Test func aShortDisplayScrollsTheMenuToItsLastActionAndKeepsItsFooter() async throws {
        Reader.switchOn()
        let budget = ShortDisplay.reviewBudget
        #expect(MenuFooter.width == 290 && budget == 480)
        var scrolled: Set<String> = []
        for language in WorkerStrings.languages {
            for (name, connection) in try await shortMenus() {
                let look = "\(name) \(language)"
                let whole = ShortHost(WorkerServiceMenu(connection: connection, language: language, blockersExpanded: name == "connected-blocked")
                    .environment(\.shortDisplay, .unlimited), width: MenuFooter.width)
                let short = ShortHost(WorkerServiceMenu(connection: connection, language: language, blockersExpanded: name == "connected-blocked")
                    .environment(\.shortDisplay, .budget(budget)), width: MenuFooter.width)
                defer { whole.close(); short.close() }
                // A menu that fits keeps its own height, with no space added; one that does not is the budget, never more.
                if whole.size.height <= budget {
                    #expect(abs(short.size.height - whole.size.height) <= 1, "\(look): \(short.size.height) for \(whole.size.height)")
                } else {
                    #expect(abs(short.size.height - budget) <= 0.5, "\(look): \(short.size.height)")
                    scrolled.insert(name)
                }
                // The same words in the same order: keyboard and VoiceOver order do not change when the body scrolls.
                let words = whole.said.map(\.description)
                #expect(!words.isEmpty && short.said.map(\.description) == words, "\(look): \(short.said) against \(whole.said)")
                // The footer is whole and last: the Studio, Settings… and Quit menu, inside the window at every scroll.
                let footer = Array(short.said.suffix(3))
                #expect(footer.map(\.text).suffix(2) == [WorkerStrings.text("Settings…", language), WorkerStrings.text(MenuFooter.quitKey, language)], "\(look): \(footer)")
                for element in footer { #expect(short.inside(element.frame) && element.frame.height > 4, "\(look): \(element) \(element.frame) in \(short.size)") }
                guard whole.size.height > budget else { continue }
                // Scrolled to its end, the body's last line or action is whole above the footer and inside the scroll area.
                try await short.scrollToEnd()
                let area = try #require(short.scrollArea?.frame, "\(look): no scroll area")
                let ended = short.said
                let last = try #require(ended.dropLast(3).last, "\(look)")
                #expect(last.text == whole.said.dropLast(3).last?.text, "\(look): \(last)")
                #expect(last.frame.minY >= area.minY - 0.5 && last.frame.maxY <= area.maxY + 0.5 && last.frame.minY >= ended.suffix(3).map(\.frame.maxY).max()! - 0.5,
                        "\(look): \(last) \(last.frame) in \(area)")
                for element in ended.suffix(3) { #expect(short.inside(element.frame), "\(look): \(element) after scrolling") }
            }
        }
        // The short display has to be needed: the tall states scroll in every language, including long German and Japanese.
        #expect(scrolled.isSuperset(of: ["connected-blocked", "work-confirm-stop"]), "\(scrolled)")
        #expect(!scrolled.contains("connected"), "the idle menu scrolled")
    }

    @Test func shortcutsAndFocusWorkWhileTheMenuScrolls() async throws {
        Reader.switchOn()
        for language in ["de", "ja"] {
            let menu = try await ServiceMenuFixture.connection("work-testing")
            // The testing menu fits 480 points, so it is held to 300 here to make it scroll.
            let short = ShortHost(WorkerServiceMenu(connection: menu, language: language).environment(\.shortDisplay, .budget(300)), width: MenuFooter.width)
            defer { short.close() }
            #expect(short.scrollView != nil && abs(short.size.height - 300) <= 0.5, "\(language): \(short.size)")
            func key(_ character: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [.command, .shift]) throws -> NSEvent {
                try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: short.window.windowNumber,
                                              context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
            }
            // At the top of the body, Pause new work answers its shortcut though it is scrolled out of view.
            try #require(short.window.performKeyEquivalent(with: try key("p", 35)), "\(language) pause")
            for _ in 0..<20 where menu.preview?.replies.isEmpty == true { try await Task.sleep(for: .milliseconds(10)) }
            #expect(menu.preview?.replies.last?.action == "pause", "\(language)")
            try await short.settle()
            // Stop current work now asks, naming the job, and Cancel withdraws it without sending anything.
            try #require(short.window.performKeyEquivalent(with: try key(".", 47)), "\(language) stop")
            try await short.settle()
            #expect(menu.stopConfirmation?.work.title == ServiceMenuFixture.busyWork && menu.preview?.replies.count == 1, "\(language)")
            let asked = short.said
            #expect(asked.contains { $0.text == WorkerStrings.text("Cancel", language) } && asked.contains { $0.text.hasPrefix(WorkerStrings.text("Stop now", language)) }, "\(language): \(asked)")
            try #require(short.window.performKeyEquivalent(with: try key("\u{1b}", 53, [])), "\(language) cancel")
            try await short.settle()
            #expect(menu.stopConfirmation == nil && menu.preview?.replies.count == 1, "\(language)")
            // Back to the Stop menu, in the order it had, and the footer still whole.
            let after = short.said
            #expect(after.contains { $0.role == "AXMenuButton" && $0.text == WorkerStrings.text("Stop…", language) && $0.enabled }, "\(language): \(after)")
            for element in after.suffix(3) { #expect(short.inside(element.frame), "\(language): \(element)") }
        }
    }

    @Test func shortSettingsScrollsToItsLastActionsAndTheIdleMenuKeepsItsSize() async throws {
        Reader.switchOn()
        let budget = ShortDisplay.reviewBudget
        for language in WorkerStrings.languages {
            for name in ["connected", "unpaired", "not-installed"] {
                let connection = try await SettingsFixture.connection(name)
                let whole = ShortHost(WorkerSettingsView(connection: connection, language: language).environment(\.shortDisplay, .unlimited), width: 440)
                let short = ShortHost(WorkerSettingsView(connection: connection, language: language).environment(\.shortDisplay, .budget(budget)), width: 440)
                defer { whole.close(); short.close() }
                let look = "settings \(name) \(language)"
                #expect(short.said.map(\.description) == whole.said.map(\.description), "\(look)")
                #expect(abs(short.size.height - min(budget, whole.size.height)) <= 1, "\(look): \(short.size.height) for \(whole.size.height)")
                guard whole.size.height > budget else { continue }
                try await short.scrollToEnd()
                // Its last action, Stop idle service, is whole inside the window once scrolled.
                let last = try #require(short.said.last, "\(look)")
                #expect(last.role == "AXButton" && last.text == WorkerStrings.text("Stop idle service", language) && short.inside(last.frame), "\(look): \(last) \(last.frame)")
            }
        }
        // The real app's budget is the screen's room under the menu bar, never under the floor.
        #expect(ShortDisplay.fit(900) == 888 && ShortDisplay.fit(900, chrome: ShortDisplay.windowChrome) == 848 && ShortDisplay.fit(100) == ShortDisplay.minimum)
        #expect(ShortDisplay.unlimited.points() == nil && ShortDisplay.budget(480).points(chrome: 40) == 480)
        // The review names: short-<fixture> at the review budget, -end scrolled to the end; anything else is itself.
        #expect(ShortDisplay.fixture("short-work-testing-end") == ("work-testing", .budget(480), true) as (String, ShortDisplay, Bool))
        #expect(ShortDisplay.fixture("short-connected").base == "connected" && ShortDisplay.fixture("short-connected").end == false)
        #expect(ShortDisplay.fixture("work-testing").height == .unlimited)
        #expect(ServiceMenuFixture.shortNames.allSatisfy { ServiceMenuFixture.names.contains(ShortDisplay.fixture($0).base) && ServiceMenuFixture.accepts($0) })
        #expect(SettingsFixture.shortNames.allSatisfy { SettingsFixture.names.contains(ShortDisplay.fixture($0).base) && SettingsFixture.accepts($0) })
        #expect(!ServiceMenuFixture.accepts("short-nothing") && !SettingsFixture.accepts("short-"))
        // Drawn by the launcher: the idle menu at the budget is the same picture size as without one; the tall menu
        // and Settings are held to the budget under their fixture heading.
        let idle = try await draw(state("service-connected"), in: scratch), shortIdle = try await draw(state("service-short-connected"), in: scratch)
        #expect(idle.size == shortIdle.size && idle.texts == shortIdle.texts.filter { !$0.isEmpty }, "\(idle.size) \(shortIdle.size)")
        for stem in ["service-short-work-testing", "service-short-work-confirm-stop", "service-short-work-confirm-stop-end", "service-short-connected-blocked-end",
                     "settings-short-connected", "settings-short-connected-end"] {
            for language in ["en", "de", "ja"] {
                let drawn = try await draw(state(stem), language: language, in: scratch)
                // The testing menu fits and keeps its size; the others are held to the budget under the fixture's own lines.
                let held = stem != "service-short-work-testing"
                #expect(drawn.size.height <= budget + 80 && (!held || drawn.size.height >= budget) && drawn.fits, "\(stem) \(language): \(drawn.size)")
                #expect(drawn.texts.contains(WorkerStrings.text(stem.hasPrefix("settings") ? "Stop idle service" : MenuFooter.quitKey, language)), "\(stem) \(language)")
            }
        }
    }
}
