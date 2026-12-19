import SwiftUI
import AppKit
import SignalboxCore

/// The Settings window (S-22): this Mac's details, moved out of the menu so the menu can lead with what the Mac is
/// doing. Since S-51 the everyday choices come first: Pairing (this Mac's name, the pairing and the Studio's short
/// name), Work (Allow work on battery) and Service (what the service is doing). Details follows with what a person
/// may be asked to read out or paste: both keys' identities, the service session, this Mac's facts and its folders,
/// each identifier and path with its own Copy. Unpair controller and Stop idle service end the window, apart from the
/// battery switch. Every value is the menu's own connection's, read from the same object the menu reads, so the
/// window opens no connection and asks the service nothing on a timer; its buttons make the requests the menu used to
/// make. Only the local service can supply the folder paths.
struct WorkerSettingsView: View {
    @ObservedObject var connection: ServiceConnection
    var language = "en"
    /// Where Copy puts an identifier or a path: the general pasteboard, or a test's own record.
    var copy: (String) -> Void = WorkerSettingsView.pasteboard
    /// The section headings, in the order the window draws them.
    static let sections = ["Pairing", "Work", "Service", "Details"]
    static func pasteboard(_ value: String) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
    }
    /// The paired Studio as a person reads it: the address the service reports, or else the first eight characters of
    /// its installation identifier, as the Studio shows this Mac. Nothing at all without a controller, so a stale
    /// address can never read as a paired Studio. The whole identifier stays under Details.
    static func studioName(_ snapshot: PairingSnapshot) -> String? {
        guard let controller = snapshot.controller else { return nil }
        if let address = snapshot.address, !address.isEmpty { return address }
        return String(controller.machine.installationID.uuidString.prefix(8))
    }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    private func heading(_ key: String) -> some View {
        Text(text(key)).font(.headline).accessibilityAddTraits(.isHeader)
    }
    var body: some View {
        // On a short display the window's content scrolls to its last action instead of running off the screen (S-53).
        ShortDisplayColumn(chrome: ShortDisplay.windowChrome) {
            content.padding(20)
        } footer: {
            EmptyView()
        }.frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            pairing
            Hairline()
            work
            Hairline()
            service
            Hairline()
            details
            if connection.pairing.controller != nil || connection.session != nil {
                Hairline()
                ending
            }
        }
    }
    /// A caption over a value a person can select and copy whole. VoiceOver hears the label with the value, then Copy
    /// with the label, so each Copy in the window is told apart. `drawn` is what is shown when it differs from the
    /// value; Copy and VoiceOver always have the value itself.
    private func copyable(_ key: String, _ value: String, drawn: String? = nil, monospaced: Bool = true) -> some View {
        let label = text(key)
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: drawn ?? value).font(monospaced ? .caption.monospaced() : .caption).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .spoken(WorkerStrings.labelled(label, value, language))
                Spacer(minLength: 0)
                Button(text("Copy")) { copy(value) }.buttonStyle(.borderless).font(.caption)
                    .accessibilityLabel(String(format: text("Copy %@"), label))
            }
        }
    }
    private func folder(_ key: String, _ path: String?) -> some View {
        Group {
            if let path { copyable(key, path) } else {
                let label = text(key), value = text("Unavailable")
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.caption).foregroundStyle(Palette.secondaryText.color).accessibilityHidden(true)
                    Text(verbatim: value).font(.caption).spoken(WorkerStrings.labelled(label, value, language))
                }
            }
        }
    }
    /// This Mac's name, the pairing, and the Studio by a short name. Long names wrap; they never push Work aside.
    private var pairing: some View {
        let snapshot = connection.pairing
        return VStack(alignment: .leading, spacing: 8) {
            heading("Pairing")
            if let name = PairingView.nameLine(snapshot, language: language) {
                Text(name).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).spoken(name)
            }
            Label(text(snapshot.status), systemImage: snapshot.controller == nil ? "link.badge.plus" : "link")
            if let studio = Self.studioName(snapshot) {
                let line = WorkerStrings.labelled(text("Controller"), studio, language)
                Text(line).fixedSize(horizontal: false, vertical: true).textSelection(.enabled).spoken(line)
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
    /// What the service is doing, in the menu's own words.
    private var service: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading("Service")
            Text(text(connection.label)).fixedSize(horizontal: false, vertical: true)
        }
    }
    /// What a person may be asked to compare, quote or paste: this Mac's key, the Studio's identity, the service
    /// session, this Mac's facts and its folders. Public identifiers and paths only: a pairing code or request token
    /// is never here.
    private var details: some View {
        let snapshot = connection.pairing
        return VStack(alignment: .leading, spacing: 8) {
            heading("Details")
            if let print = PairingView.fingerprintLines(snapshot, language: language) {
                // Beside its Copy a whole key cannot fit one line, and wrapped as one word it is broken with an inserted
                // hyphen that is not part of it, so it is drawn in groups of eight, as the pairing menu draws it.
                copyable("This Mac's key fingerprint", print.value, drawn: PairingView.grouped(print.value))
            }
            if let controller = snapshot.controller {
                copyable("Controller", controller.machine.installationID.uuidString)
            }
            if let session = connection.session {
                copyable("Service session", session.sessionID.uuidString)
            }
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
    }
    /// Ending the pairing and stopping the service, kept apart from the battery switch and from each other's effects.
    private var ending: some View {
        HStack(spacing: 12) {
            if connection.pairing.controller != nil {
                Button(text("Unpair controller")) { Task { await connection.pair("revoke") } }
            }
            if connection.session != nil {
                Button(text("Stop idle service")) { Task { await connection.stop() } }
            }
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
    static func png(connection: ServiceConnection, language: String, dark: Bool, height: ShortDisplay = .unlimited, end: Bool = false) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 0) {
            Text(WorkerStrings.text("Fixture preview", language)).font(.headline).accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 20).padding(.top, 20)
            WorkerSettingsView(connection: connection, language: language)
                .environment(\.shortDisplay, height).environment(\.scrolledToEnd, end)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
                .padding(.horizontal, 20).padding(.bottom, 20)
        }.frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
