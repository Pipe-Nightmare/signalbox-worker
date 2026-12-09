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
        let own = role.isEmpty || role == "AXGroup" || role == "AXImage" ? [] : [Said(role: role, label: string(object, "accessibilityLabel"),
                                                                                      value: string(object, "accessibilityValue"), help: string(object, "accessibilityHelp"))]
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
@MainActor private func said(_ view: some View) -> [Said] {
    Assistive.switchOn()
    let hosting = NSHostingView(rootView: view)
    let frame = NSRect(x: 0, y: 0, width: 440, height: ceil(hosting.fittingSize.height))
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
    func snapshot() async throws -> ServiceSessionSnapshot { asked.append("snapshot"); return PreviewServiceTransport.session }
    func stopIfIdle() async throws -> Bool { asked.append("stopIfIdle"); return false }
    func close() {}
}

@Suite(.serialized) @MainActor struct SettingsTests {
    @Test func aPairedMacShowsTheFourSectionsInOrderWithTheirValues() async throws {
        let connection = try await ServiceMenuFixture.connection("connected")
        let fingerprint = try #require(connection.pairing.identityFingerprint)
        let report = try #require(connection.readiness?.report)
        let shown = said(connection)
        #expect(shown.map(\.text) == [
            "Pairing", "This Mac's name: " + PairingFixture.worker.name, "Paired controller", "This Mac's key fingerprint: " + fingerprint,
            "Controller: " + PairingFixture.peer.identity.machine.installationID.uuidString, "Unpair controller",
            "Service", "Service connected", "Service session: " + PreviewServiceTransport.session.sessionID.uuidString, "Copy", "Stop idle service",
            "Work", "Allow work on battery",
            "This Mac", "arm64 · macOS 26.1", "Xcode 26.1 (17B55)", "Simulator runtimes: 1", "iOS 26.1 (23B74)", "Available storage: 50 GB"], "\(shown)")
        #expect(shown.filter { $0.role == "AXHeading" }.map(\.text) == WorkerSettingsView.sections, "\(shown)")
        #expect(shown.filter { $0.role == "AXButton" }.map(\.label) == ["Unpair controller", "Copy", "Stop idle service"], "\(shown)")
        let battery = try #require(shown.first { $0.role == "AXCheckBox" }, "\(shown)")
        #expect(battery.label == "Allow work on battery" && battery.value == (report.batteryAllowed ? "1" : "0"), "\(battery) \(battery.value)")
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
        let pairing = Array(shown.prefix { $0.text != "Service" })
        #expect(pairing.map(\.text) == ["Pairing", "This Mac's name: " + PairingFixture.worker.name, "Unpaired", "This Mac's key fingerprint: " + fingerprint], "\(shown)")
        #expect(shown.filter { $0.role == "AXButton" }.map(\.label) == ["Copy", "Stop idle service"] && !shown.contains { $0.text.hasPrefix("Controller") }, "\(shown)")
        // A Mac before its identity is made has no key to show and still nothing to unpair.
        let before = said(try await ServiceMenuFixture.connection("connected-no-identity"))
        #expect(Array(before.prefix { $0.text != "Service" }).map(\.text) == ["Pairing", "This Mac's name: " + PairingFixture.worker.name, "Worker identity required"], "\(before)")
    }

    @Test func aDisconnectedServiceShowsItsRegistrationWordsAndNoSession() async throws {
        for (name, words) in [("not-installed", "Service not installed"), ("approval-required", "Service approval required"), ("unavailable", "Service configuration unavailable")] {
            let shown = said(try await ServiceMenuFixture.connection(name))
            #expect(shown.map(\.text) == ["Pairing", "Unpaired", "Service", words, "Work", "Observation unknown", "This Mac", "Observation unknown"], "\(name): \(shown)")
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
        // Copy hands over the session identifier and asks the service nothing.
        #expect(Assistive.press(hosting, "Copy"))
        #expect(copied.values == [PreviewServiceTransport.session.sessionID.uuidString] && transport.asked.isEmpty, "\(copied.values) \(transport.asked)")
        // The battery switch sets the same preference the menu's switch set.
        #expect(Assistive.press(hosting, "Allow work on battery"))
        try await settle { transport.asked.contains("readiness battery true") }
        #expect(transport.asked == ["readiness battery true"], "\(transport.asked)")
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
}
