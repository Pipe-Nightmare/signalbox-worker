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
                Spacer()
                Label(text("Unpaired"), systemImage: "link.badge.plus").font(.callout)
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
        }
        .padding(20).frame(width: 440, alignment: .leading)
        .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
}
@MainActor enum NativeWorkerCapture {
    static func png(state: WorkerState, language: String, dark: Bool) throws -> Data {
        try NativePairingCapture.render(WorkerMenu(state: state, language: language)
            .environment(\.locale, Locale(identifier: language)).environment(\.colorScheme, dark ? .dark : .light))
    }
}
