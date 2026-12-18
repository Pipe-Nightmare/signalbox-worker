import AppKit
import SwiftUI

/// Translation selection is explicit; supplied work titles are never translated.
enum WorkerStrings {
    static let languages = ["en", "es", "de", "fr", "ja"]
    static func text(_ key: String, _ language: String) -> String {
        let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        return bundle.localizedString(forKey: key, value: key, table: nil)
    }
    static func stage(_ key: String) -> String {
        switch key { case "stage.testing": "Testing"; case "stage.building": "Building"; case "stage.waiting": "Waiting"; default: "Unknown" }
    }
}
extension View {
    /// Says a piece of the interface to VoiceOver once, in these words. Text a person can select is drawn by
    /// AppKit, which otherwise reports it twice, drops any label given to it and, inside a row that combines a
    /// caption with its value, leaves the value out.
    func spoken(_ words: String) -> some View {
        accessibilityElement(children: .ignore).accessibilityLabel(words).accessibilityAddTraits(.isStaticText)
    }
}
struct WorkerMenu: View {
    let state: WorkerState
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Image("SignalboxLogo").resizable().scaledToFit()
                    .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(text("Signalbox Worker")).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(text("Fixture preview")).font(.caption).foregroundStyle(Palette.secondaryText.color)
                }
                // Not paired is the footer's to say since S-24, as in the real menu.
            }
            Hairline()
            Text(text(state.statusKey)).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if state.jobs.isEmpty {
                Text(text(state.statusKey == "Idle" ? "No fixture jobs" : "Observation unknown"))
                    .foregroundStyle(Palette.secondaryText.color)
            }
            ForEach(Array(state.jobs.enumerated()), id: \.offset) { _, job in
                VStack(alignment: .leading, spacing: 7) {
                    if let repo = job.repository { Text(repo).font(.caption.monospaced()).foregroundStyle(Palette.secondaryText.color) }
                    let title = job.title ?? job.knownLabel ?? text("Unknown")
                    Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled).spoken(title)
                    Label(text(WorkerStrings.stage(job.stageKey)), systemImage: "testtube.2").font(.callout)
                }
            }
            Hairline()
            Label(text("Contact unknown"), systemImage: "clock").font(.callout)
            PlaceLabel(unknown: text("Occupancy unknown"), symbol: "questionmark.circle").font(.callout)
            Label(text("Execution disabled"), systemImage: "hand.raised").font(.callout)
            Text(text("No service installed by this preview")).font(.caption).foregroundStyle(Palette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            MenuFooter(studio: MenuFooter.studio(nil, language: language), language: language)
        }
        .padding(20).frame(width: MenuFooter.width, alignment: .leading)
        .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
}
/// What both menus end in (S-24): the paired Studio, or Not paired, on its own line, then Settings… and Quit menu.
/// Quitting closes only the menu; the per-user service keeps running, and since S-51 the button says so in its own
/// words. The Studio never shares the controls' row, so a long address wraps instead of squeezing them (S-51).
struct MenuFooter: View {
    /// Both menus are this many points wide (S-24); every other panel stays 440.
    static let width: CGFloat = 290
    /// What the footer says of the Studio and, when it names an address, the pairing status as help.
    struct Studio: Equatable {
        let words: String
        var help: String? = nil
    }
    /// The paired controller's address when the service reports one; a paired Mac whose service reports none is
    /// named by its pairing status (Paired controller, Controller connected, Paired controller unavailable), never by
    /// the controller's installation identifier, which belongs in Settings; anything else is Not paired.
    static func studio(_ pairing: PairingSnapshot?, language: String) -> Studio {
        guard let pairing, pairing.controller != nil else { return Studio(words: WorkerStrings.text("Not paired", language)) }
        let status = WorkerStrings.text(pairing.status, language)
        guard let address = pairing.address, !address.isEmpty else { return Studio(words: status) }
        return Studio(words: address, help: status)
    }
    let studio: Studio
    var language = "en"
    /// What Quit menu does: end this app and nothing else. Nothing here asks the service to stop or unregisters it, so
    /// the per-user service keeps running; a test passes its own record instead of ending its host.
    var quit: () -> Void = { NSApplication.shared.terminate(nil) }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The Quit control's words: what it closes and that the service carries on.
    static let quitKey = "Quit menu (service keeps running)"
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline()
            Text(studio.words).font(.caption).foregroundStyle(Palette.secondaryText.color).help(studio.help ?? "")
                .fixedSize(horizontal: false, vertical: true)
            // The footer is the quiet end of the menu: two plain controls in the text colour, at the caption's size.
            // Side by side when both fit whole, as in English; otherwise Quit goes under Settings… rather than
            // either being cut short.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) { settings; Spacer(minLength: 8); quitButton }
                VStack(alignment: .leading, spacing: 6) { settings; quitButton }
            }.buttonStyle(.borderless).font(.caption)
        }
    }
    private var settings: some View { OpenSettingsButton(language: language).fixedSize() }
    private var quitButton: some View {
        Button(text(Self.quitKey)) { quit() }
            .keyboardShortcut("q").help(text("Closes only this menu. The service keeps running.")).fixedSize()
    }
}
@MainActor enum NativeWorkerCapture {
    static func png(state: WorkerState, language: String, dark: Bool) throws -> Data {
        try NativePairingCapture.render(WorkerMenu(state: state, language: language)
            .environment(\.locale, Locale(identifier: language)).environment(\.colorScheme, dark ? .dark : .light), width: MenuFooter.width)
    }
}
