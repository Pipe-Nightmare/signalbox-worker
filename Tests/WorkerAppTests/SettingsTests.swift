import AppKit
import Foundation
import SignalboxCore
import SwiftUI
import Testing
@testable import SignalboxWorker

// The Settings window (S-22), built from the real menu's stand-in connections and read through the accessibility
// calls an assistive client makes. Its buttons are pressed offscreen, as VoiceOver presses them: no window is shown,
// nothing reaches the pasteboard and no real service is asked anything.

/// One thing VoiceOver is given: its role, label, value and help.
private struct Said: Equatable, CustomStringConvertible {
    let role: String, label: String, value: String, help: String
    let frame: CGRect
    var text: String { label.isEmpty ? value : label }
    var description: String { role + " “" + text + "”" }
}
@MainActor private enum Assistive {
    static func switchOn() {
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
    }
    private static func string(_ object: NSObject, _ key: String) -> String {
        guard object.responds(to: NSSelectorFromString(key)), let value = object.value(forKey: key) else { return "" }
        return (value as? String) ?? "\(value)"
    }
    private static func children(_ object: NSObject) -> [Any] {
        object.responds(to: NSSelectorFromString("accessibilityChildren")) ? (object.value(forKey: "accessibilityChildren") as? [Any]) ?? [] : []
    }
    static func read(_ root: Any) -> [Said] {
        guard let object = root as? NSObject else { return [] }
        let role = string(object, "accessibilityRole")
        // The window's content scrolls on a short display (S-53); the scroll area and its bar say no words.
        if role == "AXScrollBar" { return [] }
        let own = role.isEmpty || role == "AXGroup" || role == "AXImage" || role == "AXScrollArea" ? [] : [Said(role: role, label: string(object, "accessibilityLabel"),
                                                                                      value: string(object, "accessibilityValue"), help: string(object, "accessibilityHelp"),
                                                                                      frame: object.responds(to: NSSelectorFromString("accessibilityFrame")) ? (object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue ?? .zero : .zero)]
        return own + children(object).flatMap(read)
    }
    /// Presses the first control labelled `label`, button or switch. False when there is none.
    static func press(_ root: Any, _ label: String) -> Bool {
        guard let object = root as? NSObject else { return false }
        if ["AXButton", "AXCheckBox"].contains(string(object, "accessibilityRole")), string(object, "accessibilityLabel") == label,
           object.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
            return (object.value(forKey: "accessibilityPerformPress") as? Bool) ?? true
        }
        return children(object).contains { press($0, label) }
    }
}
/// What a view says, hosted offscreen as the capture hosts it, in an unordered window. It does not use the capture's
/// own inspector: that is one shared seam, and the interface tests set it across an await while these run.
@MainActor private func said(_ view: some View, width: CGFloat = 440) -> [Said] {
    Assistive.switchOn()
    let hosting = NSHostingView(rootView: view)
    let frame = NSRect(x: 0, y: 0, width: width, height: ceil(hosting.fittingSize.height))
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false; window.contentView = hosting
    defer { window.contentView = nil; window.close() }
    hosting.frame = frame; hosting.layoutSubtreeIfNeeded()
    return Assistive.read(hosting)
}
@MainActor private func said(_ connection: ServiceConnection) -> [Said] { said(WorkerSettingsView(connection: connection, language: "en")) }

/// A stand-in service that answers as the menu's stand-in does and writes down every request it is sent.
private final class RecordingTransport: ServiceTransport {
    private(set) var asked: [String] = []
    let paired: PairingSnapshot
    init(pairing: PairingSnapshot) { paired = pairing }
    func forget() { asked = [] }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication {
        if action != "snapshot" { asked.append("readiness " + action + " " + String(decoding: payload, as: UTF8.self)) }
        return ReadinessFixture.publication("capabilities")
    }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot {
        asked.append("pairing " + action)
        return action == "snapshot" ? paired : .init(status: "Unpaired")
    }
    var session = PreviewServiceTransport.session
    func snapshot() async throws -> ServiceSessionSnapshot { asked.append("snapshot"); return session }
    func stopIfIdle() async throws -> Bool { asked.append("stopIfIdle"); return false }
    func close() {}
}

/// A stand-in for the system's registration that writes down every change it is asked for.
@MainActor private final class RecordingRegistrar: ServiceRegistering {
    private(set) var asked: [String] = []
    let status = ServiceRegistration.enabled
    func register() throws { asked.append("register") }
    func unregister() async throws { asked.append("unregister") }
}
/// A connection whose service reports `pairing`, as the menu's stand-in answers.
@MainActor private func connected(_ pairing: PairingSnapshot) async -> ServiceConnection {
    let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: PreviewServiceTransport(pairing: pairing))
    await connection.refresh()
    return connection
}
@Suite(.serialized) @MainActor struct SettingsTests {
    @Test func aPairedMacLeadsWithNamesBatteryAndServiceThenCopyableDetails() async throws {
        let connection = try await ServiceMenuFixture.connection("connected")
        let fingerprint = try #require(connection.pairing.identityFingerprint)
        let report = try #require(connection.readiness?.report)
        let studio = PairingFixture.peer.identity.machine.installationID.uuidString
        let shown = said(connection)
        // The everyday choices first (S-51): names, the battery policy and the service's state. Then Details, each
        // identifier and path with its own Copy, then the two ways to end something, apart from the battery switch.
        #expect(shown.map(\.text) == [
            "Pairing", "This Mac's name: " + PairingFixture.worker.name, "Paired controller", "Controller: " + String(studio.prefix(8)),
            "Work", "Allow work on battery",
            "Service", "Service connected",
            "Details", "This Mac's key fingerprint: " + fingerprint, "Copy This Mac's key fingerprint",
            "Controller: " + studio, "Copy Controller",
            "Service session: " + PreviewServiceTransport.session.sessionID.uuidString, "Copy Service session",
            "arm64 · macOS 26.1", "Xcode 26.1 (17B55)", "Simulator runtimes: 1", "iOS 26.1 (23B74)", "Available storage: 50 GB",
            "Cache folder: /Volumes/Build/SignalboxWorker/cache", "Copy Cache folder",
            "Working folder: /Volumes/Build/SignalboxWorker/arena", "Copy Working folder",
            "Evidence folder: /Volumes/Verification/Shared engineering workspace/Local builds/Worker data/evidence/SignalboxWorker", "Copy Evidence folder",
            "Unpair controller", "Stop idle service"], "\(shown)")
        #expect(shown.filter { $0.role == "AXHeading" }.map(\.text) == WorkerSettingsView.sections, "\(shown)")
        let battery = try #require(shown.first { $0.role == "AXCheckBox" }, "\(shown)")
        #expect(battery.label == "Allow work on battery" && battery.value == (report.batteryAllowed ? "1" : "0"), "\(battery) \(battery.value)")
        // Nothing that is copied or ended is drawn before the battery switch and the service's state.
        let routine = try #require(shown.firstIndex { $0.text == "Service connected" })
        #expect(shown.prefix(routine).allSatisfy { $0.role != "AXButton" && !$0.text.contains(fingerprint) && !$0.text.contains(studio) }, "\(shown)")
        #expect(shown.allSatisfy { $0.frame.maxX <= 440.5 }, "\(shown.map(\.frame))")
    }
    @Test func theKeyIsDrawnInGroupsOfEightAndSpokenWhole() async throws {
        let connection = try await ServiceMenuFixture.connection("connected")
        let fingerprint = try #require(connection.pairing.identityFingerprint)
        // Beside its Copy the key wraps; drawn as one word it was broken with a hyphen that is not part of it (S-51
        // capture). The spoken label replaces the drawn text in the accessibility tree and no AppKit text view is
        // reachable under the hosting view, so the drawn form is read from the source, as the folder test does.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Apps/Worker/WorkerSettingsView.swift"), encoding: .utf8)
        #expect(source.contains(#"copyable("This Mac's key fingerprint", print.value, drawn: PairingView.grouped(print.value))"#))
        #expect(PairingView.grouped(fingerprint).split(separator: " ").map(\.count) == Array(repeating: 8, count: 8))
        // VoiceOver hears the key whole, and Copy gives it whole (the controls test presses it).
        #expect(said(connection).contains { $0.text == "This Mac's key fingerprint: " + fingerprint })
    }
    @Test func foldersAreSpokenInFullOnlyInSettings() async throws {
        let connection = try await SettingsFixture.connection("connected")
        let storage = try #require(connection.storage)
        let paths = [try #require(storage.cache), try #require(storage.arena), try #require(storage.evidence)]
        for language in WorkerStrings.languages {
            let shown = said(WorkerSettingsView(connection: connection, language: language))
            let menu = said(WorkerServiceMenu(connection: connection, language: language), width: 290)
            let rows = try zip(["Cache folder", "Working folder", "Evidence folder"], paths).map { key, path in
                let label = WorkerStrings.text(key, language)
                if language != "en" { #expect(label != key) }
                let words = WorkerStrings.labelled(label, path, language)
                #expect(!menu.flatMap { [$0.label, $0.value, $0.help] }.contains { $0.contains(path) || $0.contains(label) })
                return try #require(shown.first { $0.text == words })
            }
            #expect(rows[2].frame.height > rows[0].frame.height)
            #expect(rows[2].frame.width <= 400)
        }
    }

    @Test func folderValuesEnableNativeTextSelection() throws {
        // The spoken label replaces the selectable text in the accessibility tree. Check the
        // shared path renderer directly without dragging the pointer or touching the pasteboard.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Apps/Worker/WorkerSettingsView.swift"), encoding: .utf8)
        let selection = #"Text\(verbatim: drawn \?\? value\)[^{]*\.textSelection\(\.enabled\)"#
        #expect(source.range(of: selection, options: .regularExpression) != nil)
    }

    @Test func missingFoldersAndLostServiceNeverReuseEarlierPaths() async throws {
        let transport = RecordingTransport(pairing: try PairingFixture.record(mode: "approved").snapshot)
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: transport)
        await connection.refresh()
        #expect(said(connection).contains { $0.text.contains("/Volumes/") })
        transport.session.storage = .init(cache: nil, arena: "/custom/work", evidence: nil)
        await connection.refresh()
        let folders = said(connection).filter { $0.text.contains("folder") }.map(\.text)
        #expect(folders == ["Cache folder: Unavailable", "Working folder: /custom/work", "Copy Working folder", "Evidence folder: Unavailable"], "\(folders)")
        connection.disconnect()
        let after = said(connection)
        #expect(after.contains { $0.text == "Folder locations unavailable" } && !after.contains { $0.text.hasPrefix("Copy ") && $0.text.hasSuffix("folder") })
        #expect(!after.contains { $0.text.contains("/") })
        transport.session.storage = nil
        await connection.refresh()
        #expect(said(connection).contains { $0.text == "Folder locations unavailable" })
    }

    @Test func aRuntimeIsNamedForPeopleAndKeepsItsIdentifierAsHelp() async throws {
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        let named = [("iOS-27-0", "24A434", "iOS 27.0 (24A434)"), ("iOS-26-1", "23B74", "iOS 26.1 (23B74)"), ("watchOS-11-2", "22S99", "watchOS 11.2 (22S99)"),
                     ("tvOS-18-0-1", "22J1", "tvOS 18.0.1 (22J1)"), ("xrOS-2-0", "22N1", "visionOS 2.0 (22N1)"), ("visionOS-26-0", "23O1", "visionOS 26.0 (23O1)")]
        for (identifier, build, words) in named { #expect(MacFactsView.runtimeName(prefix + identifier, build: build) == words, "\(identifier)") }
        // Any other shape is shown as it is, with its build: never a guessed name.
        for raw in [prefix + "iOS", prefix + "iOS-26-beta", prefix + "macOS-15-0", prefix + "iOS--1", prefix + "iOS-26-", prefix + "iOS-٢٦-1",
                    "com.example.SimRuntime.iOS-26-1", "iOS-26-1", ""] {
            #expect(MacFactsView.runtimeName(raw, build: "B1") == raw + " (B1)", "\(raw)")
        }
        // Drawn, the line is the name, and VoiceOver's help is the identifier the service reported.
        let connection = try await ServiceMenuFixture.connection("connected")
        let line = try #require(said(connection).first { $0.text == "iOS 26.1 (23B74)" })
        #expect(line.help == "com.apple.CoreSimulator.SimRuntime.iOS-26-1", "\(line) help \(line.help)")
        // A Mac with no runtime lists none, and says so in its count.
        let bare = try #require(ReadinessFixture.contact("missing-runtime").report?.capabilities)
        let found = said(MacFactsView(capabilities: bare).padding(20).frame(width: 440, alignment: .leading))
        #expect(found.map(\.text) == ["arm64 · macOS 26.1", "Xcode 26.1 (17B55)", "Simulator runtimes: 0", "Available storage: 50 GB"], "\(found)")
    }

    @Test func aMacWithNoStudioShowsPairingWithoutUnpair() async throws {
        let connection = try await ServiceMenuFixture.connection("connected-unpaired")
        let fingerprint = try #require(connection.pairing.identityFingerprint)
        let shown = said(connection)
        let pairing = Array(shown.prefix { $0.text != "Work" })
        #expect(pairing.map(\.text) == ["Pairing", "This Mac's name: " + PairingFixture.worker.name, "Unpaired"], "\(shown)")
        // Its key is still under Details, to compare and copy, and only stopping is offered at the end.
        #expect(shown.contains { $0.text == "This Mac's key fingerprint: " + fingerprint }, "\(shown)")
        #expect(shown.filter { $0.role == "AXButton" }.map(\.label) == ["Copy This Mac's key fingerprint", "Copy Service session", "Copy Cache folder",
                                                                       "Copy Working folder", "Copy Evidence folder", "Stop idle service"]
                && !shown.contains { $0.text.hasPrefix("Controller") }, "\(shown)")
        // A Mac before its identity is made has no key to show and still nothing to unpair.
        let before = said(try await ServiceMenuFixture.connection("connected-no-identity"))
        #expect(Array(before.prefix { $0.text != "Work" }).map(\.text) == ["Pairing", "This Mac's name: " + PairingFixture.worker.name, "Worker identity required"], "\(before)")
        #expect(!before.contains { $0.text.contains("key fingerprint") }, "\(before)")
    }

    @Test func aDisconnectedServiceShowsItsRegistrationWordsAndNoSession() async throws {
        for (name, words) in [("not-installed", "Service not installed"), ("approval-required", "Service approval required"), ("unavailable", "Service configuration unavailable")] {
            let shown = said(try await ServiceMenuFixture.connection(name))
            #expect(shown.map(\.text) == ["Pairing", "Unpaired", "Work", "Observation unknown", "Service", words, "Details", "Observation unknown", "Folder locations unavailable"], "\(name): \(shown)")
            #expect(shown.allSatisfy { !["AXButton", "AXCheckBox"].contains($0.role) }, "\(name): \(shown)")
        }
    }

    @Test func itsControlsAskTheServiceWhatTheMenuUsedToAskAndNothingElse() async throws {
        Assistive.switchOn()
        let transport = RecordingTransport(pairing: try PairingFixture.record(mode: "approved").snapshot)
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: transport)
        await connection.refresh()
        transport.forget()
        final class Copied { var values: [String] = [] }
        let copied = Copied()
        let hosting = NSHostingView(rootView: WorkerSettingsView(connection: connection, language: "en", copy: { copied.values.append($0) }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.frame = NSRect(x: 0, y: 0, width: 440, height: 900); hosting.layoutSubtreeIfNeeded()
        func settle(until done: () -> Bool) async throws {
            for _ in 0..<40 where !done() { try await Task.sleep(for: .milliseconds(25)); hosting.layoutSubtreeIfNeeded() }
        }
        // Open, it asks for nothing: no connection or poll of its own.
        try await Task.sleep(for: .milliseconds(300))
        #expect(transport.asked.isEmpty, "\(transport.asked)")
        // Each Copy hands over exactly the value it sits beside and asks the service nothing.
        let fingerprint = try #require(connection.pairing.identityFingerprint), storage = try #require(connection.storage)
        let values = [("This Mac's key fingerprint", fingerprint), ("Controller", try #require(connection.pairing.controller).machine.installationID.uuidString),
                      ("Service session", PreviewServiceTransport.session.sessionID.uuidString), ("Cache folder", try #require(storage.cache)),
                      ("Working folder", try #require(storage.arena)), ("Evidence folder", try #require(storage.evidence))]
        for (label, _) in values { #expect(Assistive.press(hosting, "Copy " + label), "\(label)") }
        #expect(copied.values == values.map(\.1) && transport.asked.isEmpty, "\(copied.values) \(transport.asked)")
        // The battery switch sets the same preference the menu's switch set, and nothing else: it neither unpairs nor stops.
        #expect(Assistive.press(hosting, "Allow work on battery"))
        try await settle { transport.asked.contains("readiness battery true") }
        try await Task.sleep(for: .milliseconds(100))
        #expect(transport.asked == ["readiness battery true"], "\(transport.asked)")
        #expect(connection.pairing.controller != nil && connection.session != nil && connection.label == "Service connected", "\(connection.label)")
        // Stop idle service asks the service to stop if idle; the stand-in has work, so it says so.
        transport.forget()
        #expect(Assistive.press(hosting, "Stop idle service"))
        try await settle { connection.label == "Active work prevents stopping" }
        #expect(transport.asked == ["stopIfIdle"] && connection.label == "Active work prevents stopping", "\(transport.asked) \(connection.label)")
        // Unpair controller asks the service to revoke the pairing, and the window follows its answer.
        transport.forget()
        #expect(Assistive.press(hosting, "Unpair controller"))
        try await settle { connection.pairing.controller == nil }
        #expect(transport.asked == ["pairing revoke"] && connection.pairing.status == "Unpaired", "\(transport.asked) \(connection.pairing.status)")
        try await settle { !Assistive.read(hosting).contains { $0.text == "Unpair controller" } }
        #expect(!Assistive.read(hosting).contains { $0.text == "Unpair controller" || $0.text.hasPrefix("Controller") }, "\(Assistive.read(hosting))")
    }
    @Test func longNamesWrapAndLeaveBatteryAndServiceInReach() async throws {
        var pairing = try PairingFixture.record(mode: "approved").snapshot
        pairing.workerName = String(repeating: "Greg's very long MacBook name ", count: 6)
        pairing.address = "studio-" + String(repeating: "verylonghostnamesegment-", count: 8) + "lan.example"
        let connection = await connected(pairing)
        let shown = said(connection)
        let name = try #require(shown.first { $0.text.hasPrefix("This Mac's name: ") }, "\(shown)")
        let studio = try #require(shown.first { $0.text == "Controller: " + (pairing.address ?? "") }, "\(shown)")
        let battery = try #require(shown.first { $0.role == "AXCheckBox" }, "\(shown)")
        let service = try #require(shown.first { $0.text == "Service connected" }, "\(shown)")
        // Both names wrap onto more lines inside the window rather than widening it or pushing the next section away.
        #expect(name.frame.height > 2 * service.frame.height && studio.frame.height > 2 * service.frame.height, "\(name.frame) \(studio.frame)")
        #expect(shown.allSatisfy { $0.frame.maxX <= 440.5 && $0.frame.width > 0 }, "\(shown.map(\.frame))")
        // In reading order the switch and the service's state still come straight after the names.
        #expect(Array(shown.map(\.text).prefix(8)) == ["Pairing", name.text, "Paired controller", studio.text, "Work", "Allow work on battery", "Service", "Service connected"],
                "\(shown)")
        #expect(battery.frame.width > 0 && battery.frame.maxX <= 440.5)
    }
    @Test func aMissingNameNeverImpliesAPairedStudio() async throws {
        var approved = try PairingFixture.record(mode: "approved").snapshot
        let identifier = try #require(approved.controller).machine.installationID.uuidString
        // A Studio is named only while there is a controller: its address, else a short fallback, never blank.
        #expect(WorkerSettingsView.studioName(approved) == String(identifier.prefix(8)))
        approved.address = ""
        #expect(WorkerSettingsView.studioName(approved) == String(identifier.prefix(8)))
        approved.address = "studio.example"
        #expect(WorkerSettingsView.studioName(approved) == "studio.example")
        // The full identifier is still under Details to inspect and copy.
        let paired = said(await connected(approved))
        #expect(paired.contains { $0.text == "Controller: studio.example" } && paired.contains { $0.text == "Controller: " + identifier }, "\(paired)")
        // No controller: an address left over and a missing name of this Mac say nothing of a Studio.
        var unpaired = try PairingFixture.record(mode: "unpaired").snapshot
        unpaired.address = "studio.example"; unpaired.workerName = nil
        #expect(unpaired.controller == nil && WorkerSettingsView.studioName(unpaired) == nil)
        let shown = said(await connected(unpaired))
        #expect(Array(shown.prefix { $0.text != "Work" }).map(\.text) == ["Pairing", "Unpaired"], "\(shown)")
        #expect(!shown.contains { $0.text.contains("studio.example") || $0.text.hasPrefix("Controller") || $0.text.contains("Paired") || $0.text == "Unpair controller" },
                "\(shown)")
    }
    @Test func aPairingRequestsCodeAndTokenNeverReachSettings() async throws {
        let connection = try await ServiceMenuFixture.connection("connected-pending")
        let candidate = try #require(connection.pairing.candidate)
        final class Copied { var values: [String] = [] }
        let copied = Copied()
        let view = WorkerSettingsView(connection: connection, language: "en", copy: { copied.values.append($0) })
        let shown = said(view)
        let secrets = [candidate.code, candidate.token.uuidString]
        #expect(!shown.flatMap { [$0.label, $0.value, $0.help] }.contains { words in secrets.contains { words.contains($0) } }, "\(shown)")
        // Every Copy offered hands over a public value; none of them is the code or the token.
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.frame = NSRect(x: 0, y: 0, width: 440, height: 1000); hosting.layoutSubtreeIfNeeded()
        let copies = shown.filter { $0.role == "AXButton" && $0.label.hasPrefix("Copy ") }.map(\.label)
        #expect(!copies.isEmpty)
        for label in copies { #expect(Assistive.press(hosting, label), "\(label)") }
        #expect(copied.values.count == copies.count && !copied.values.contains { value in secrets.contains { value.contains($0) } }, "\(copied.values)")
    }
    @Test func theFooterKeepsItsControlsInReachAndSaysTheServiceKeepsRunning() async throws {
        Assistive.switchOn()
        var pairing = try PairingFixture.record(mode: "approved").snapshot
        pairing.address = "studio-" + String(repeating: "longhostname-", count: 6) + "lan.example"
        let connection = await connected(pairing)
        for language in WorkerStrings.languages {
            let shown = said(WorkerServiceMenu(connection: connection, language: language), width: MenuFooter.width)
            let footer = Array(shown.filter { $0.role != "AXImage" }.suffix(3))
            let quitWords = WorkerStrings.text(MenuFooter.quitKey, language)
            #expect(footer.map(\.text) == [pairing.address ?? "", WorkerStrings.text("Settings…", language), quitWords], "\(language): \(shown)")
            let studio = footer[0], settings = footer[1], quit = footer[2]
            // The address is on its own line above both controls (accessibility frames rise upward), never between them.
            #expect(studio.frame.minY >= max(settings.frame.maxY, quit.frame.maxY) - 0.5, "\(language): \(footer.map(\.frame))")
            #expect(footer.allSatisfy { $0.frame.maxX <= MenuFooter.width + 0.5 && $0.frame.width > 0 }, "\(language): \(footer.map(\.frame))")
            #expect(quit.role == "AXButton" && settings.role == "AXButton" && quit.help == WorkerStrings.text("Closes only this menu. The service keeps running.", language),
                    "\(language): \(quit.help)")
            if language != "en" { #expect(quitWords != MenuFooter.quitKey, "\(language)") }
        }
        // Quit ends only the menu app: pressed, it asks the service nothing and leaves the registration alone.
        let transport = RecordingTransport(pairing: pairing), registrar = RecordingRegistrar()
        let live = ServiceConnection(registrar: registrar, transport: transport)
        await live.refresh()
        transport.forget()
        final class Quits { var count = 0 }
        let quits = Quits()
        let hosting = NSHostingView(rootView: MenuFooter(studio: MenuFooter.studio(live.pairing, language: "en"), quit: { quits.count += 1 })
            .frame(width: MenuFooter.width - 40))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: MenuFooter.width, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.frame = NSRect(x: 0, y: 0, width: MenuFooter.width, height: 200); hosting.layoutSubtreeIfNeeded()
        #expect(Assistive.press(hosting, MenuFooter.quitKey))
        try await Task.sleep(for: .milliseconds(100))
        #expect(quits.count == 1 && transport.asked.isEmpty && registrar.asked.isEmpty && live.session != nil, "\(transport.asked) \(registrar.asked)")
        // And the app has no hook of its own that stops or unregisters the service as it ends.
        let views = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Apps/Worker")
        for file in try FileManager.default.contentsOfDirectory(atPath: views.path) where file.hasSuffix(".swift") {
            let source = try String(contentsOf: views.appendingPathComponent(file), encoding: .utf8)
            #expect(source.range(of: #"willTerminate|applicationShouldTerminate"#, options: .regularExpression) == nil, "\(file)")
        }
    }
    @Test func settingsIsSpokenInEachLanguageWithItsOwnWords() async throws {
        let connection = try await ServiceMenuFixture.connection("connected")
        for language in WorkerStrings.languages {
            let shown = said(WorkerSettingsView(connection: connection, language: language))
            #expect(shown.filter { $0.role == "AXHeading" }.map(\.text) == WorkerSettingsView.sections.map { WorkerStrings.text($0, language) }, "\(language): \(shown)")
            // Each Copy names what it copies in that language; the battery switch and the two endings are its words.
            for key in ["This Mac's key fingerprint", "Controller", "Service session", "Cache folder", "Working folder", "Evidence folder"] {
                let words = String(format: WorkerStrings.text("Copy %@", language), WorkerStrings.text(key, language))
                #expect(shown.contains { $0.role == "AXButton" && $0.label == words }, "\(language): \(words) in \(shown)")
            }
            for key in ["Allow work on battery", "Unpair controller", "Stop idle service"] {
                #expect(shown.contains { $0.label == WorkerStrings.text(key, language) }, "\(language): \(key)")
            }
            for key in ["Details", "Copy %@", MenuFooter.quitKey] {
                let words = WorkerStrings.text(key, language)
                // German Details is the English word; every other translation differs from its key.
                #expect(!words.isEmpty && (language == "en" || (language == "de" && key == "Details") || words != key), "\(key) \(language): \(words)")
            }
            // The one count in the window is a label and its number, so no language needs a plural form for it and
            // the Japanese words stay the same for any number.
            let count = WorkerStrings.labelled(WorkerStrings.text("Simulator runtimes", language), "1", language)
            #expect(shown.contains { $0.text == count }, "\(language): \(count)")
            #expect(WorkerStrings.labelled(WorkerStrings.text("Simulator runtimes", language), "2", language) == count.replacingOccurrences(of: "1", with: "2"))
        }
    }
}
