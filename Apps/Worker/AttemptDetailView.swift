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
    /// The receipt collected for this attempt and its way to the Studio, when there is one.
    var receipt: EvidenceReceipt?
    var upload: UploadReport?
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
            Text(text(key)).font(.caption).foregroundStyle(Palette.secondaryText.color)
            Text(value).font(monospaced ? .caption.monospaced() : .callout).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }.spoken(WorkerStrings.labelled(text(key), value, language))
    }
    /// A count in the words of one language, with that language's own plural forms.
    static func count(_ key: String, _ value: Int, _ language: String) -> String {
        String(format: WorkerStrings.text(key, language), locale: Locale(identifier: language), value)
    }
    static func symbol(_ stage: UploadStage) -> String {
        switch stage {
        case .notSent: "tray.and.arrow.up"
        case .sending: "arrow.up.circle"
        case .held: "checkmark.icloud"
        case .interrupted: "wifi.exclamationmark"
        case .refused: "xmark.icloud"
        case .withheld: "hand.raised.slash"
        }
    }
    static func symbol(_ state: AggregateStanding.State) -> String {
        switch state {
        case .unknown: "questionmark.circle"
        case .pending: "hourglass"
        case .reached: "checkmark.seal"
        case .notReached: "xmark.seal"
        }
    }
    struct Line: Equatable {
        let symbol: String
        let text: String
        var monospaced = false
    }
    /// What is said about a receipt and its way to the Studio, in order. Kept apart from the layout so it can
    /// be read without drawing it. The gate, the landing and the acceptance are each the Studio's own word, or
    /// unknown; nothing here works one out from the tests.
    static func evidence(_ receipt: EvidenceReceipt, _ upload: UploadReport?, language: String) -> [Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines = [Line(symbol: receipt.complete ? "checkmark.rectangle.stack" : "exclamationmark.triangle",
                          text: text(receipt.complete ? "Evidence complete" : "Evidence inconclusive"))]
        if !receipt.gaps.isEmpty {
            lines.append(.init(symbol: "list.bullet", text: WorkerStrings.labelled(text("Evidence gaps"), receipt.gaps.map(\.rawValue).joined(separator: ", "), language), monospaced: true))
        }
        lines.append(.init(symbol: "shippingbox", text: count("%lld raw result files", receipt.items.filter { $0.kind == .rawResult }.count, language)
                           + " · " + count("%lld bytes", receipt.bytes(.rawResult), language)))
        for log in receipt.items where log.kind == .log {
            lines.append(.init(symbol: "doc.plaintext", text: log.path + " · " + count("%lld bytes", log.bytes, language)
                               + (log.cut ? " · " + text("Cut to its bound") : "")))
        }
        if !receipt.failed.isEmpty {
            lines.append(.init(symbol: "xmark", text: count("%lld failed tests", receipt.failed.count, language)))
            for identity in receipt.failed.prefix(shownFailures) {
                lines.append(.init(symbol: "xmark.circle", text: identity.bundlePath + " · " + identity.testIdentifier, monospaced: true))
            }
            if receipt.failed.count > shownFailures { lines.append(.init(symbol: "ellipsis", text: "+" + String(receipt.failed.count - shownFailures), monospaced: true)) }
        }
        if !receipt.skipped.isEmpty { lines.append(.init(symbol: "forward.end", text: count("%lld skipped tests", receipt.skipped.count, language))) }
        let stage = upload?.stage ?? .notSent, standing = upload?.standing ?? AggregateStanding()
        lines.append(.init(symbol: Self.symbol(stage), text: text(stage.label)))
        if let refusal = upload?.refusal { lines.append(.init(symbol: "number", text: refusal, monospaced: true)) }
        if let reference = upload?.reference { lines.append(.init(symbol: "signature", text: WorkerStrings.labelled(text("Receipt reference"), reference, language), monospaced: true)) }
        lines.append(.init(symbol: Self.symbol(standing.gate), text: text(standing.gateLabel)))
        lines.append(.init(symbol: Self.symbol(standing.landing), text: text(standing.landingLabel)))
        lines.append(.init(symbol: Self.symbol(standing.acceptance), text: text(standing.acceptanceLabel)))
        return lines
    }
    private var failures: [String] {
        report.tests.filter { $0.outcome == .failed }.map { $0.identity.bundlePath + " · " + $0.identity.testIdentifier }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Unit partition attempt")).font(.headline).accessibilityAddTraits(.isHeader)
            Label(text(report.stage.label), systemImage: symbol).font(.body.weight(.medium))
            if let verdict = report.verdict {
                Label(text(verdict.label), systemImage: Self.symbol(verdict)).font(.body.weight(.semibold))
            }
            if let label = report.refusalLabel {
                Label(text(label), systemImage: "exclamationmark.triangle").font(.callout)
                if let code = report.refusal { Text(code).font(.caption.monospaced()).foregroundStyle(Palette.secondaryText.color) }
            }
            if report.stage == .finished {
                Label(WorkerStrings.labelled(text("Tests executed"), String(report.tests.count), language), systemImage: "list.number")
                Label(WorkerStrings.labelled(text("Passed"), String(report.count(.passed)), language), systemImage: "checkmark")
                Label(WorkerStrings.labelled(text("Failed"), String(report.count(.failed)), language), systemImage: "xmark")
                Label(WorkerStrings.labelled(text("Skipped"), String(report.count(.skipped)), language), systemImage: "forward.end")
                if !failures.isEmpty {
                    row("Failed tests", (failures.prefix(Self.shownFailures) + (failures.count > Self.shownFailures ? ["+" + String(failures.count - Self.shownFailures)] : []))
                        .joined(separator: "\n"), monospaced: true)
                }
                if let code = report.exitCode { row("Exit code", String(code), monospaced: true) }
                if !report.doubts.isEmpty { row("Checks not met", report.doubts.map(\.rawValue).joined(separator: ", "), monospaced: true) }
                if let raw = report.rawResult { row("Raw result", raw, monospaced: true) }
                if let log = report.log { row("Test log", log, monospaced: true) }
            }
            if let fence = report.fence {
                Label(WorkerStrings.labelled(text("Attempt fenced"), text(fence.label), language), systemImage: "lock.slash").font(.callout.weight(.semibold))
                Label(text("Its result cannot count toward a gate"), systemImage: "nosign").font(.callout)
            }
            if let cleanup = report.cleanupConfirmed {
                Label(text(cleanup ? "Cleanup confirmed" : "Cleanup not confirmed"), systemImage: cleanup ? "checkmark.shield" : "exclamationmark.shield")
            }
            if let attempt = report.attempt {
                Hairline()
                row("Partition", attempt.partitionID)
                row("Attempt generation", String(attempt.generation), monospaced: true)
            }
            Group {
                if let candidate = report.candidateTree { row("Candidate", candidate, monospaced: true) }
                if let plan = report.plan, let configuration = report.configuration { row("Plan", plan + " · " + configuration) }
                if let digest = report.manifestDigest { row("Manifest hash", digest, monospaced: true) }
            }
            if let receipt {
                Hairline()
                Text(text("Evidence receipt")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(Self.evidence(receipt, upload, language: language).enumerated()), id: \.offset) { _, line in
                    Label(line.text, systemImage: line.symbol).font(line.monospaced ? .caption.monospaced() : .callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeExecutionCapture {
    static func png(replay: UnitExecutionFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded invocation, no Xcode run", language)).font(.headline).accessibilityAddTraits(.isHeader)
            AttemptDetailView(report: replay.report, language: language)
            if let state = replay.reservation { Label(WorkerStrings.text(state.label, language), systemImage: AdmissionView.symbol(state)) }
            Label(WorkerStrings.labelled(WorkerStrings.text("Pinned artifacts", language), String(replay.cachePinned), language), systemImage: "pin")
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
@MainActor enum NativeReceiptCapture {
    static func png(replay: ReceiptFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded invocation and stand-in Studio, no Xcode run or upload", language)).font(.headline).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            AttemptDetailView(report: replay.report, language: language, receipt: replay.receipt, upload: replay.upload)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}

/// What recovery found and did: every attempt that lost its authority or whose cleanup is unconfirmed, what
/// became of its processes and its simulator place, and the receipts kept or withheld. Text and a symbol,
/// never colour alone. Nothing shown here is a gate, a landing or an acceptance.
struct RecoveryView: View {
    let report: RecoveryReport
    var language = "en"
    static func symbol(_ state: OwnedProcessState) -> String {
        switch state {
        case .gone: "stop.circle"
        case .running: "figure.run.circle"
        case .replaced: "arrow.triangle.2.circlepath.circle"
        case .unknown: "questionmark.circle"
        }
    }
    static func symbol(_ claim: ClaimStanding) -> String {
        switch claim {
        case .held: "lock"
        case .released: "lock.open"
        case .stranded: "lock.trianglebadge.exclamationmark"
        }
    }
    /// What is said, in order. Kept apart from the layout so it can be read without drawing it.
    static func lines(_ report: RecoveryReport, language: String) -> [AttemptDetailView.Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines = [AttemptDetailView.Line(symbol: report.quarantined ? "exclamationmark.shield" : "checkmark.shield",
                                            text: text(report.quarantined ? "Capacity quarantined — cleanup not confirmed" : "Capacity available"))]
        lines.append(.init(symbol: "book.closed", text: text(report.journal.label)))
        if report.attempts.isEmpty { lines.append(.init(symbol: "tray", text: text("No fenced attempts"))) }
        for attempt in report.attempts {
            lines.append(.init(symbol: "number", text: attempt.identity.partitionID + " · " + text("Attempt generation") + " " + String(attempt.identity.generation), monospaced: true))
            if let fence = attempt.fence { lines.append(.init(symbol: "lock.slash", text: WorkerStrings.labelled(text("Attempt fenced"), text(fence.label), language))) }
            if attempt.recordedProcesses == 0 { lines.append(.init(symbol: "questionmark.circle", text: text("No owned process recorded"))) }
            for state in attempt.processes { lines.append(.init(symbol: symbol(state), text: text(state.label))) }
            lines.append(.init(symbol: symbol(attempt.claim), text: text(attempt.claim.label)))
            lines.append(.init(symbol: attempt.cleanup == .confirmed ? "checkmark.shield" : "exclamationmark.shield",
                               text: text(attempt.cleanup == .confirmed ? "Cleanup confirmed" : "Cleanup not confirmed")))
        }
        lines.append(.init(symbol: "tray.full", text: AttemptDetailView.count("%lld receipts kept for the Studio", report.receiptsKept, language)))
        lines.append(.init(symbol: "hand.raised.slash", text: AttemptDetailView.count("%lld receipts withheld", report.receiptsWithheld, language)))
        return lines
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(WorkerStrings.text("Recovery", language)).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(Array(Self.lines(report, language: language).enumerated()), id: \.offset) { _, line in
                Label(line.text, systemImage: line.symbol).font(line.monospaced ? .caption.monospaced() : .callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.accessibilityElement(children: .contain)
    }
}
@MainActor enum NativeRecoveryCapture {
    static func png(replay: RecoveryFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded recovery, no process stopped and no Studio contacted", language)).font(.headline).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            AttemptDetailView(report: replay.report, language: language, receipt: replay.receipt, upload: replay.uploads.last)
            Hairline()
            RecoveryView(report: replay.recovery, language: language)
            if let refusal = replay.nextOrder { Label(WorkerStrings.labelled(WorkerStrings.text("Order refused", language), refusal, language), systemImage: "xmark.octagon").font(.callout) }
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
extension WorkerStrings {
    /// A translated label and its value as one line, punctuated as that language does it: "Failed: 1",
    /// "Échecs : 1", "失敗：1". One template for every such line (D-08), so a translator sets the colon,
    /// its spacing and where the value sits, and no view joins an English ": " (B-10).
    static func labelled(_ label: String, _ value: String, _ language: String) -> String {
        String(format: text(labelTemplate, language), label, value)
    }
    static let labelTemplate = "%1$@: %2$@"
}
