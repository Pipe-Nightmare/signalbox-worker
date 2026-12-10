import SwiftUI
import AppKit
import SignalboxCore

/// The latest artifact transfer and what the cache holds. Declared names, hashes and refused paths
/// stay verbatim; no absolute path on this Mac is shown. A stage is text and a symbol, never colour alone.
struct ArtifactView: View {
    let status: ArtifactTransferStatus
    let cache: ArtifactCacheSnapshot
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    private var symbol: String {
        switch status.stage {
        case .idle: "tray"
        case .receiving: "arrow.down.circle"
        case .validating: "checklist"
        case .admitted, .cached: "checkmark.seal"
        case .refused: "xmark.octagon"
        }
    }
    private func row(_ key: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text(key)).font(.caption).foregroundStyle(Palette.secondaryText.color)
            Text(value).font(monospaced ? .caption.monospaced() : .callout).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.spoken(WorkerStrings.labelled(text(key), value, language))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Artifact transfer")).font(.headline).accessibilityAddTraits(.isHeader)
            Label(text(status.stage.label), systemImage: symbol).font(.body.weight(.medium))
            if status.stage != .idle {
                Label(WorkerStrings.labelled(text("Files received"), String(status.receivedMembers) + " / " + String(status.members), language), systemImage: "doc.on.doc")
                Label(WorkerStrings.labelled(text("Bytes received"), String(status.receivedBytes) + " / " + String(status.totalBytes), language), systemImage: "arrow.down.to.line")
            }
            if let label = status.refusalLabel {
                Label(text(label), systemImage: "exclamationmark.triangle").font(.callout)
                if let code = status.refusal { Text(code).font(.caption.monospaced()).foregroundStyle(Palette.secondaryText.color) }
                if let path = status.refusalPath { row("Refused path", path, monospaced: true) }
            }
            if let candidate = status.candidateTree { row("Candidate", candidate, monospaced: true) }
            if let plan = status.plan, let configuration = status.configuration { row("Plan", plan + " · " + configuration) }
            if let partition = status.partitionID { row("Partition", partition) }
            if let digest = status.manifestDigest { row("Manifest hash", digest, monospaced: true) }
            if let digest = status.provenanceDigest { row("Provenance hash", digest, monospaced: true) }
            Hairline()
            Label(WorkerStrings.labelled(text("Cached artifacts"), String(cache.objects.count), language), systemImage: "shippingbox")
            Label(WorkerStrings.labelled(text("Pinned artifacts"), String(cache.pinned.count), language), systemImage: "pin")
            Label(WorkerStrings.labelled(text("Cache bytes"), String(cache.bytes), language), systemImage: "internaldrive")
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeArtifactCapture {
    static func png(replay: ArtifactPackageFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — synthetic package", language)).font(.headline).accessibilityAddTraits(.isHeader)
            ArtifactView(status: replay.status, cache: replay.cache, language: language)
            Label(WorkerStrings.labelled(WorkerStrings.text("Symbolic links", language), String(replay.symbolicLinks), language), systemImage: "link")
            Label(WorkerStrings.labelled(WorkerStrings.text("Executable files", language), String(replay.executableFiles), language), systemImage: "terminal")
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
