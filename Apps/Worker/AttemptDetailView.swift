import SwiftUI
import AppKit
import SignalboxCore

/// One partition attempt as this Worker read it (S-52). A fenced attempt first says why its result cannot count.
/// Then one outcome, one count summary and each failed test once, and the cleanup; then the receipt's evidence and
/// its way to the Studio, whose word alone says gate, landing or acceptance. The recorded files, identifiers,
/// checksums and transfer facts wait under Details and are not said above it. Identities, test names and codes
/// stay verbatim; locations are relative to the evidence root, so no absolute path on this Mac is shown. A verdict
/// is text and a symbol, never colour alone.
struct AttemptDetailView: View {
    static let shownFailures = 8
    let report: ExecutionReport
    let language: String
    /// The receipt collected for this attempt and its way to the Studio, when there is one.
    let receipt: EvidenceReceipt?
    let upload: UploadReport?
    @State private var open: Bool
    init(report: ExecutionReport, language: String = "en", receipt: EvidenceReceipt? = nil, upload: UploadReport? = nil, expanded: Bool = false) {
        self.report = report; self.language = language; self.receipt = receipt; self.upload = upload
        _open = State(initialValue: expanded)
    }
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    static func symbol(_ stage: ExecutionStage) -> String {
        switch stage {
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
        /// What VoiceOver says and a copy takes: the value whole.
        let text: String
        var monospaced = false
        /// The same words as drawn, when a long identifier is broken into groups so it never wraps mid-value.
        var drawn: String? = nil
        var shown: String { drawn ?? text }
    }
    /// A long hexadecimal value in groups of eight, as the pairing menu and Settings draw a key (S-50, S-51).
    private static func identifier(_ symbol: String, _ label: String, _ value: String, _ language: String) -> Line {
        let grouped = value.count > 24 ? PairingView.grouped(value) : value
        return Line(symbol: symbol, text: WorkerStrings.labelled(label, value, language), monospaced: true,
                    drawn: grouped == value ? nil : WorkerStrings.labelled(label, grouped, language))
    }
    /// Why the result cannot count toward a gate, when the attempt lost its authority. It leads the attempt.
    static func eligibility(_ report: ExecutionReport, language: String) -> [Line] {
        guard let fence = report.fence else { return [] }
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        return [Line(symbol: "lock.slash", text: WorkerStrings.labelled(text("Attempt fenced"), text(fence.label), language)),
                Line(symbol: "nosign", text: text("Its result cannot count toward a gate"))]
    }
    /// The tests in one line: how many ran, how many passed, and only the failed or skipped there were. Nothing
    /// before an attempt has finished or when it ended before any test started, so a refusal counts nothing.
    static func summary(_ report: ExecutionReport, language: String) -> String? {
        guard report.stage == .finished, report.beforeAnyTest != true else { return nil }
        var parts = [count("%lld tests run", report.tests.count, language)]
        if !report.tests.isEmpty { parts.append(count("%lld passed", report.count(.passed), language)) }
        for (outcome, key) in [(ResultTestOutcome.failed, "%lld failed"), (.skipped, "%lld skipped")] where report.count(outcome) > 0 {
            parts.append(count(key, report.count(outcome), language))
        }
        return parts.joined(separator: " · ")
    }
    /// Every failed test once, as the attempt and its receipt name it together, in the order first named.
    static func failures(_ report: ExecutionReport, _ receipt: EvidenceReceipt?) -> [String] {
        let named = report.tests.filter { $0.outcome == .failed }.map(\.identity) + (receipt?.failed ?? [])
        var seen = Set<String>()
        return named.map { $0.bundlePath + " · " + $0.testIdentifier }.filter { seen.insert($0).inserted }
    }
    /// What became of the attempt, in order: its one outcome, the checks it did not meet, one count summary, each
    /// failed test, and its cleanup, which a local pass never hides.
    static func outcome(_ report: ExecutionReport, _ receipt: EvidenceReceipt?, language: String) -> [Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines = [report.verdict.map { Line(symbol: symbol($0), text: text($0.label)) } ?? Line(symbol: symbol(report.stage), text: text(report.stage.label))]
        if let label = report.refusalLabel { lines.append(.init(symbol: "exclamationmark.triangle", text: text(label))) }
        if !report.doubts.isEmpty {
            lines.append(.init(symbol: "checklist", text: WorkerStrings.labelled(text("Checks not met"), report.doubts.map(\.rawValue).joined(separator: ", "), language), monospaced: true))
        }
        if let summary = summary(report, language: language) { lines.append(.init(symbol: "list.number", text: summary)) }
        let failed = failures(report, receipt)
        for name in failed.prefix(shownFailures) { lines.append(.init(symbol: "xmark", text: name, monospaced: true)) }
        if failed.count > shownFailures { lines.append(.init(symbol: "ellipsis", text: "+" + String(failed.count - shownFailures), monospaced: true)) }
        if let cleanup = report.cleanupConfirmed ?? receipt?.cleanupConfirmed {
            lines.append(.init(symbol: cleanup ? "checkmark.shield" : "exclamationmark.shield", text: text(cleanup ? "Cleanup confirmed" : "Cleanup not confirmed")))
        }
        return lines
    }
    /// What is said about a receipt and its way to the Studio, in order. Kept apart from the layout so it can
    /// be read without drawing it. The gate, the landing and the acceptance are each the Studio's own word, or
    /// unknown; nothing here works one out from the tests, and the tests are counted once, above.
    static func evidence(_ receipt: EvidenceReceipt, _ upload: UploadReport?, language: String) -> [Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines = [Line(symbol: receipt.complete ? "checkmark.rectangle.stack" : "exclamationmark.triangle",
                          text: text(receipt.complete ? "Evidence complete" : "Evidence inconclusive"))]
        if !receipt.gaps.isEmpty {
            lines.append(.init(symbol: "list.bullet", text: WorkerStrings.labelled(text("Evidence gaps"), receipt.gaps.map(\.rawValue).joined(separator: ", "), language), monospaced: true))
        }
        let stage = upload?.stage ?? .notSent, standing = upload?.standing ?? AggregateStanding()
        lines.append(.init(symbol: Self.symbol(stage), text: text(stage.label)))
        if let refusal = upload?.refusal { lines.append(.init(symbol: "number", text: refusal, monospaced: true)) }
        lines.append(.init(symbol: Self.symbol(standing.gate), text: text(standing.gateLabel)))
        lines.append(.init(symbol: Self.symbol(standing.landing), text: text(standing.landingLabel)))
        lines.append(.init(symbol: Self.symbol(standing.acceptance), text: text(standing.acceptanceLabel)))
        return lines
    }
    /// What Details opens on: the recorded files with their sizes and checksums, the identifiers and the transfer
    /// facts, each only when it was recorded, and none of it said above.
    static func details(_ report: ExecutionReport, _ receipt: EvidenceReceipt?, _ upload: UploadReport?, language: String) -> [Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines: [Line] = []
        if let code = report.exitCode ?? receipt?.exitCode { lines.append(.init(symbol: "number", text: WorkerStrings.labelled(text("Exit code"), String(code), language), monospaced: true)) }
        if let code = report.refusal { lines.append(.init(symbol: "number", text: code, monospaced: true)) }
        if let receipt {
            for item in receipt.items {
                let symbol = item.kind == .rawResult ? "shippingbox" : item.kind == .log ? "doc.plaintext" : "doc.text"
                lines.append(.init(symbol: symbol, text: item.path + " · " + count("%lld bytes", item.bytes, language) + (item.cut ? " · " + text("Cut to its bound") : ""),
                                   monospaced: true))
                lines.append(identifier("number.square", "SHA-256", item.sha256, language))
            }
        } else {
            if let raw = report.rawResult { lines.append(.init(symbol: "shippingbox", text: WorkerStrings.labelled(text("Raw result"), raw, language), monospaced: true)) }
            if let log = report.log { lines.append(.init(symbol: "doc.plaintext", text: WorkerStrings.labelled(text("Test log"), log, language), monospaced: true)) }
        }
        if let attempt = report.attempt ?? receipt?.attempt {
            lines.append(.init(symbol: "square.grid.2x2", text: WorkerStrings.labelled(text("Partition"), attempt.partitionID, language)))
            lines.append(.init(symbol: "number", text: WorkerStrings.labelled(text("Attempt generation"), String(attempt.generation), language), monospaced: true))
        }
        if let candidate = report.candidateTree ?? receipt?.candidateTree { lines.append(identifier("arrow.triangle.branch", text("Candidate"), candidate, language)) }
        if let plan = report.plan ?? receipt?.plan, let configuration = report.configuration ?? receipt?.configuration {
            lines.append(.init(symbol: "list.bullet.rectangle", text: WorkerStrings.labelled(text("Plan"), plan + " · " + configuration, language)))
        }
        if let digest = report.manifestDigest { lines.append(identifier("number.square", text("Manifest hash"), digest, language)) }
        if let upload, upload.stage != .notSent, upload.stage != .withheld {
            lines.append(.init(symbol: "arrow.up.doc", text: count("%lld items sent", upload.itemsSent, language) + " · " + count("%lld bytes", upload.bytesSent, language)))
        }
        if let reference = upload?.reference { lines.append(identifier("signature", text("Receipt reference"), reference, language)) }
        return lines
    }
    @ViewBuilder private func draw(_ line: Line, weight: Font.Weight = .regular) -> some View {
        Label(line.shown, systemImage: line.symbol).font(line.monospaced ? .caption.monospaced() : .callout.weight(weight))
            .fixedSize(horizontal: false, vertical: true).accessibilityLabel(line.text)
    }
    var body: some View {
        let details = Self.details(report, receipt, upload, language: language)
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Unit partition attempt")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(Array(Self.eligibility(report, language: language).enumerated()), id: \.offset) { index, line in
                draw(line, weight: index == 0 ? .semibold : .regular)
            }
            ForEach(Array(Self.outcome(report, receipt, language: language).enumerated()), id: \.offset) { index, line in
                draw(line, weight: index == 0 ? .semibold : .regular)
            }
            if let receipt {
                Hairline()
                Text(text("Evidence receipt")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(Self.evidence(receipt, upload, language: language).enumerated()), id: \.offset) { _, line in draw(line) }
            }
            if !details.isEmpty {
                Hairline()
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(text("Details")).font(.subheadline.weight(.semibold))
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption.weight(.semibold))
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Palette.text.color)
                    .accessibilityLabel(text("Details")).accessibilityValue(text(open ? "Expanded" : "Collapsed"))
                if open {
                    ForEach(Array(details.enumerated()), id: \.offset) { _, line in
                        draw(line).foregroundStyle(Palette.secondaryText.color)
                    }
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
            // Why the attempt's evidence cannot count comes before which attempt it was (S-52).
            if let fence = attempt.fence { lines.append(.init(symbol: "lock.slash", text: WorkerStrings.labelled(text("Attempt fenced"), text(fence.label), language))) }
            lines.append(.init(symbol: "number", text: attempt.identity.partitionID + " · " + text("Attempt generation") + " " + String(attempt.identity.generation), monospaced: true))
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
