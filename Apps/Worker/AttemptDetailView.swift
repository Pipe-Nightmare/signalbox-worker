import SwiftUI
import AppKit
import SignalboxCore

/// One partition attempt as this Worker read it: what was ordered, what ran, what came back and where the
/// raw evidence lies. Identities, test names and codes stay verbatim; locations are relative to the evidence
/// root, so no absolute path on this Mac is shown. A verdict is text and a symbol, never colour alone.
struct AttemptDetailView: View {
    static let shownFailures = 8
    let report: ExecutionReport
    var language = "en"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    private var symbol: String {
        switch report.stage {
        case .idle: "tray"
        case .checking: "checklist"
        case .running: "play.circle"
        case .finished: "flag.checkered"
        case .refused: "xmark.octagon"
        }
    }
    static func symbol(_ verdict: ExecutionVerdict) -> String {
        switch verdict {
        case .testsPassed: "checkmark.circle"
        case .testsFailed: "xmark.circle"
        case .unableToVerify: "questionmark.diamond"
        }
    }
    private func row(_ key: String, _ value: String, monospaced: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text(key)).font(.caption).foregroundStyle(.secondary)
            Text(value).font(monospaced ? .caption.monospaced() : .callout).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.accessibilityElement(children: .combine)
    }
    private var failures: [String] {
        report.tests.filter { $0.outcome == .failed }.map { $0.identity.bundlePath + " · " + $0.identity.testIdentifier }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Unit partition attempt")).font(.headline)
            Label(text(report.stage.label), systemImage: symbol).font(.body.weight(.medium))
            if let verdict = report.verdict {
                Label(text(verdict.label), systemImage: Self.symbol(verdict)).font(.body.weight(.semibold))
            }
            if let label = report.refusalLabel {
                Label(text(label), systemImage: "exclamationmark.triangle").font(.callout)
                if let code = report.refusal { Text(code).font(.caption.monospaced()).foregroundStyle(.secondary) }
            }
            if report.stage == .finished {
                Label(text("Tests executed") + ": " + String(report.tests.count), systemImage: "list.number")
                Label(text("Passed") + ": " + String(report.count(.passed)), systemImage: "checkmark")
                Label(text("Failed") + ": " + String(report.count(.failed)), systemImage: "xmark")
                Label(text("Skipped") + ": " + String(report.count(.skipped)), systemImage: "forward.end")
                if !failures.isEmpty {
                    row("Failed tests", (failures.prefix(Self.shownFailures) + (failures.count > Self.shownFailures ? ["+" + String(failures.count - Self.shownFailures)] : []))
                        .joined(separator: "\n"), monospaced: true)
                }
                if let code = report.exitCode { row("Exit code", String(code), monospaced: true) }
                if !report.doubts.isEmpty { row("Checks not met", report.doubts.map(\.rawValue).joined(separator: ", "), monospaced: true) }
                if let raw = report.rawResult { row("Raw result", raw, monospaced: true) }
                if let log = report.log { row("Test log", log, monospaced: true) }
            }
            if let cleanup = report.cleanupConfirmed {
                Label(text(cleanup ? "Cleanup confirmed" : "Cleanup not confirmed"), systemImage: cleanup ? "checkmark.shield" : "exclamationmark.shield")
            }
            if let attempt = report.attempt {
                Divider()
                row("Partition", attempt.partitionID)
                row("Attempt generation", String(attempt.generation), monospaced: true)
            }
            if let candidate = report.candidateTree { row("Candidate", candidate, monospaced: true) }
            if let plan = report.plan, let configuration = report.configuration { row("Plan", plan + " · " + configuration) }
            if let digest = report.manifestDigest { row("Manifest hash", digest, monospaced: true) }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeExecutionCapture {
    static func png(replay: UnitExecutionFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded invocation, no Xcode run", language)).font(.headline)
            AttemptDetailView(report: replay.report, language: language)
            if let state = replay.reservation { Label(WorkerStrings.text(state.label, language), systemImage: "lock") }
            Label(WorkerStrings.text("Pinned artifacts", language) + ": " + String(replay.cachePinned), systemImage: "pin")
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
