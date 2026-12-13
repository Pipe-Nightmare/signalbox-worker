import SwiftUI
import AppKit
import SignalboxCore

/// The Settings window (S-22): this Mac's details, moved out of the menu so the menu can lead with what the Mac is
/// doing. Four sections in order: Pairing, Service, Work and This Mac. Every value is the menu's own connection's,
/// read from the same object the menu reads, so the window opens no connection and asks the service nothing on a
/// timer; its buttons make the requests the menu used to make. Only the local service can supply the folder paths.
struct WorkerSettingsView: View {
    @ObservedObject var connection: ServiceConnection
    var language = "en"
    /// Where Copy puts the session identifier: the general pasteboard, or a test's own record.
    var copy: (String) -> Void = WorkerSettingsView.pasteboard
    /// The section headings, in the order the window draws them.
    static let sections = ["Pairing", "Service", "Work", "This Mac"]
    static func pasteboard(_ value: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
    }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    private func heading(_ key: String) -> some View {
        Text(text(key)).font(.headline).accessibilityAddTraits(.isHeader)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            pairing
            Hairline()
            service
            Hairline()
            work
            Hairline()
            VStack(alignment: .leading, spacing: 8) {
                heading("This Mac")
                if let capabilities = connection.readiness?.report?.capabilities {
                    MacFactsView(capabilities: capabilities, language: language)
                } else { Text(text("Observation unknown")) }
                if let storage = connection.storage {
                    folder("Cache folder", storage.cache)
                    folder("Working folder", storage.arena)
                    folder("Evidence folder", storage.evidence)
                } else {
                    Text(text("Folder locations unavailable")).font(.caption)
                }
            }
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
    private func folder(_ key: String, _ path: String?) -> some View {
        let label = text(key)
        let value = path ?? text("Unavailable")
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
            Text(verbatim: value).font(.caption.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .spoken(WorkerStrings.labelled(label, value, language))
        }
    }

    /// This Mac's name and key, the Studio it is paired with, and the one way to end that pairing.
    private var pairing: some View {
        let snapshot = connection.pairing
        return VStack(alignment: .leading, spacing: 8) {
            heading("Pairing")
            if let name = PairingView.nameLine(snapshot, language: language) {
                Text(name).textSelection(.enabled).spoken(name)
            }
            Label(text(snapshot.status), systemImage: snapshot.controller == nil ? "link.badge.plus" : "link")
            if let print = PairingView.fingerprintLines(snapshot, language: language) {
                Text(print.label).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                Text(print.value).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .spoken(WorkerStrings.labelled(print.label, print.value, language))
            }
            if let controller = snapshot.controller {
                let address = snapshot.address ?? controller.machine.installationID.uuidString
                Text(text("Controller")).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                Text(address).font(.caption).textSelection(.enabled).spoken(WorkerStrings.labelled(text("Controller"), address, language))
                Button(text("Unpair controller")) { Task { await connection.pair("revoke") } }
            }
        }
    }
    /// What the service is doing, the session a person may be asked to quote, and stopping it while it is idle.
    private var service: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Service")
            Text(text(connection.label))
            if let session = connection.session {
                let identifier = session.sessionID.uuidString
                Text(text("Service session")).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                HStack(spacing: 10) {
                    Text(identifier).font(.caption.monospaced()).textSelection(.enabled).spoken(WorkerStrings.labelled(text("Service session"), identifier, language))
                    Button(text("Copy")) { copy(identifier) }
                }
                Button(text("Stop idle service")) { Task { await connection.stop() } }
            }
        }
    }
    /// The one preference about work this Mac keeps: whether it may take work on battery.
    private var work: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Work")
            if let report = connection.readiness?.report {
                Toggle(text("Allow work on battery"), isOn: Binding(get: { report.batteryAllowed }, set: { value in
                    Task { await connection.refreshReadiness(action: "battery", payload: (try? JSONEncoder().encode(value)) ?? Data()) }
                }))
            } else { Text(text("Observation unknown")) }
        }
    }
}

/// What this Mac reports about itself: architecture and macOS, Xcode with its build, each simulator runtime by the
/// name a person knows it by with its raw identifier as help, and the storage it has free. Drawn in Settings, and in
/// the readiness pictures, which show what one observation found; the menu no longer draws it (S-22).
struct MacFactsView: View {
    let capabilities: WorkerCapabilities
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The platforms a simulator runtime identifier names, as people name them.
    static let platforms = ["iOS": "iOS", "tvOS": "tvOS", "watchOS": "watchOS", "xrOS": "visionOS", "visionOS": "visionOS"]
    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-0` and build `24A434` as `iOS 27.0 (24A434)`. An identifier of any
    /// other shape is shown as it is, never guessed at.
    static func runtimeName(_ identifier: String, build: String) -> String {
        let prefix = "com.apple.CoreSimulator.SimRuntime."
        let parts = identifier.hasPrefix(prefix) ? identifier.dropFirst(prefix.count).split(separator: "-", omittingEmptySubsequences: false).map(String.init) : []
        guard parts.count >= 2, let platform = platforms[parts[0]],
              parts.dropFirst().allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return identifier + " (" + build + ")" }
        return platform + " " + parts.dropFirst().joined(separator: ".") + " (" + build + ")"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(capabilities.architecture + " · " + capabilities.operatingSystemVersion).font(.caption)
            Text("Xcode " + capabilities.xcodeVersion + " (" + capabilities.xcodeBuild + ")").font(.caption)
            Text(WorkerStrings.labelled(text("Simulator runtimes"), String(capabilities.simulators.count), language)).font(.caption)
            ForEach(capabilities.simulators, id: \.runtimeIdentifier) { runtime in
                Text(Self.runtimeName(runtime.runtimeIdentifier, build: runtime.runtimeBuild)).font(.caption)
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 12).help(runtime.runtimeIdentifier)
            }
            Text(WorkerStrings.labelled(text("Available storage"), String(capabilities.availableStorageBytes / 1_000_000_000) + " GB", language)).font(.caption)
        }
    }
}

/// The menu's Settings… control. A menu-bar app has no Dock icon, so its Settings window would open behind the
/// frontmost app; the app is brought forward first. A capture draws the control and never presses it.
struct OpenSettingsButton: View {
    var language = "en"
    @Environment(\.openSettings) private var openSettings
    var body: some View {
        Button(WorkerStrings.text("Settings…", language)) {
            NSApplication.shared.activate()
            openSettings()
        }.keyboardShortcut(",")
    }
}

/// The Settings window as a picture, from the same connection a menu capture asks: the window's own view, never a
/// window on screen, under the words that say it is a fixture.
@MainActor enum NativeSettingsCapture {
    static func png(connection: ServiceConnection, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 0) {
            Text(WorkerStrings.text("Fixture preview", language)).font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20).padding(.top, 20)
            WorkerSettingsView(connection: connection, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
                .padding(.horizontal, 20).padding(.bottom, 20)
        }.frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
