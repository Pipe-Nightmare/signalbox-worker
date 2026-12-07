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
                    Text(text("Signalbox Worker")).font(.headline)
                    Text(text("Fixture preview")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label(text("Unpaired"), systemImage: "link.badge.plus").font(.callout)
            }
            Divider()
            Text(text(state.statusKey)).font(.title3.weight(.semibold))
            if state.jobs.isEmpty {
                Text(text(state.statusKey == "Idle" ? "No fixture jobs" : "Observation unknown"))
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(state.jobs.enumerated()), id: \.offset) { _, job in
                VStack(alignment: .leading, spacing: 7) {
                    if let repo = job.repository { Text(repo).font(.caption.monospaced()).foregroundStyle(.secondary) }
                    let title = job.title ?? job.knownLabel ?? text("Unknown")
                    Text(title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(title).textSelection(.enabled)
                    Label(text(WorkerStrings.stage(job.stageKey)), systemImage: "testtube.2").font(.callout)
                }
            }
            Divider()
            Label(text("Contact unknown"), systemImage: "clock").font(.callout)
            Label(text("Occupancy unknown"), systemImage: "questionmark.circle").font(.callout)
            Label(text("Execution disabled"), systemImage: "hand.raised").font(.callout)
            Text(text("No service installed by this preview")).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20).frame(width: 440, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
@MainActor enum NativeWorkerCapture {
    enum CaptureError: Error { case renderFailed }
    static func png(state: WorkerState, language: String, dark: Bool) throws -> Data {
        let renderer = ImageRenderer(content: WorkerMenu(state: state, language: language)
            .environment(\.locale, Locale(identifier: language)).environment(\.colorScheme, dark ? .dark : .light))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CaptureError.renderFailed }
        return data
    }
}
