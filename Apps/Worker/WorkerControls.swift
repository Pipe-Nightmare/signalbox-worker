import SwiftUI
import AppKit
import SignalboxCore

/// What someone at this Mac may ask of the Worker's own work, and how the Worker stands: taking work, paused,
/// stopping after its current work, or told to stop. Each control is a separate, named action and is offered
/// only where it can do something. Stopping current work is never implied by the others. A state is text and
/// a symbol, never colour alone. Nothing here closes the service: closing the menu does not stop it either.
struct WorkerControlsView: View {
    let status: DrainStatus
    var language = "en"
    /// The standalone replay panel acts on nothing. The live menu below uses the signed service.
    var perform: (WorkerControl) -> Void = { _ in }

    static func symbol(_ phase: DrainPhase) -> String {
        switch phase {
        case .accepting: "tray.and.arrow.down"
        case .paused: "pause.circle"
        case .draining: "hourglass"
        case .stopped: "stop.circle"
        }
    }
    static func symbol(_ control: WorkerControl) -> String {
        switch control {
        case .pause: "pause"
        case .resume: "play"
        case .stopAfterCurrentWork: "power"
        case .stopCurrentWork: "xmark.octagon"
        }
    }
    static func symbol(_ kind: DrainEvent.Kind) -> String {
        switch kind {
        case .paused: "pause"
        case .resumed: "play"
        case .drainRequested: "power"
        case .currentWorkStopped: "xmark.octagon"
        case .requestWithdrawn: "arrow.uturn.backward"
        case .reservationReleased: "lock.open"
        case .serviceStopped: "stop.circle"
        case .resumeRefused: "exclamationmark.triangle"
        }
    }
    /// The controls that can do something now, in the order they are shown.
    nonisolated static func offered(_ status: DrainStatus) -> [WorkerControl] { WorkerControl.allCases.filter(status.offers) }

    /// What is said about the Worker's state, in order. Kept apart from the layout so it can be read without
    /// drawing it.
    static func lines(_ status: DrainStatus, language: String) -> [AttemptDetailView.Line] {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        var lines = [AttemptDetailView.Line(symbol: symbol(status.phase), text: text(status.phase.label))]
        if status.phase != .accepting {
            lines.append(.init(symbol: status.recorded ? "book.closed" : "exclamationmark.triangle",
                               text: text(status.recorded ? "Recorded — a restart keeps it" : "Not recorded — a restart forgets it")))
        }
        if let attempt = status.activeAttempt {
            lines.append(.init(symbol: "play.circle", text: text("Current work") + ": " + attempt.partitionID + " · " + text("Attempt generation") + " "
                               + String(attempt.generation), monospaced: true))
        } else {
            lines.append(.init(symbol: "tray", text: text("No current work")))
        }
        if !status.holds.isEmpty {
            lines.append(.init(symbol: "hourglass", text: text("Not stopped yet")))
            for hold in status.holds { lines.append(.init(symbol: "circle.dotted", text: text(hold.label))) }
        }
        return lines
    }
    /// The latest requests and what was done for them, oldest first.
    static func history(_ status: DrainStatus, language: String) -> [AttemptDetailView.Line] {
        status.events.map { .init(symbol: symbol($0.kind), text: WorkerStrings.text($0.kind.label, language)) }
    }

    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text("Worker controls")).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(Array(Self.lines(status, language: language).enumerated()), id: \.offset) { _, line in
                Label(line.text, systemImage: line.symbol).font(line.monospaced ? .caption.monospaced() : .callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Self.offered(status), id: \.self) { control in
                VStack(alignment: .leading, spacing: 2) {
                    Button { perform(control) } label: { Label(text(control.label), systemImage: Self.symbol(control)) }
                        .accessibilityLabel(text(control.label)).accessibilityHint(text(control.hint)).help(text(control.hint))
                    Text(text(control.hint)).font(.caption).foregroundStyle(Palette.secondaryText.color).fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
            if !status.events.isEmpty {
                Text(text("Requests from this Mac")).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                ForEach(Array(Self.history(status, language: language).enumerated()), id: \.offset) { _, line in
                    Label(line.text, systemImage: line.symbol).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }.accessibilityElement(children: .contain)
    }
}

@MainActor enum NativeDrainCapture {
    static func png(replay: DrainFixture.Replay, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded pause and drain, no service or process stopped", language)).font(.headline).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            WorkerControlsView(status: replay.status, language: language)
            Hairline()
            AttemptDetailView(report: replay.report, language: language, receipt: replay.receipt, upload: replay.uploads.last)
            ForEach(Array(replay.reservations.enumerated()), id: \.offset) { _, state in
                Label(WorkerStrings.text(state.label, language), systemImage: AdmissionView.symbol(state)).font(.callout)
            }
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}

/// Only a local service snapshot can offer a stop. Keep its identity through the click.
///
/// Pause new work or Resume stays in view as the one admission button (S-49). The two stops share one Stop menu,
/// each named by its effect. Stopping the current job now asks first, naming the job and what happens to it, and
/// only a confirmation of the attempt still in hand sends it; Cancel sends nothing and gives focus back to Stop.
struct LiveWorkerControls: View {
    @ObservedObject var connection: ServiceConnection
    let language: String
    enum Focus: Hashable { case stop, cancel }
    @FocusState private var focus: Focus?
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    static func stage(_ work: ServiceWork, language: String) -> String {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        switch work.stage {
        case .transfer: return text("Receiving artifact")
        case .testing: return text("Testing")
        case .result: return text("Partition") + " · " + text((work.verdict ?? .unableToVerify).label)
        }
    }
    /// The stops, in menu order: the service after its current work, then the current job now.
    nonisolated static func stops(_ controls: [WorkerControl]) -> [WorkerControl] {
        controls.filter { $0 == .stopAfterCurrentWork || $0 == .stopCurrentWork }
    }
    /// The admission button's words. While a stop after current work is pending, Resume is its undo (S-49).
    static func title(_ action: WorkerControl, phase: DrainPhase?) -> String {
        switch action {
        case .resume where phase == .draining: "Undo stop and resume"
        case .stopCurrentWork: "Stop current work now…"
        default: action.label
        }
    }
    static func hint(_ action: WorkerControl, phase: DrainPhase?) -> String {
        action == .resume && phase == .draining ? "Keeps the service running and takes new work again when this Mac is ready." : action.hint
    }
    static let consequence = "Its tests stop now and the attempt is inconclusive. Its evidence is kept, and new work is not paused."
    static let changed = "Nothing was stopped: the job shown has changed."
    var body: some View {
        // The job in hand and the admission line lead the menu (S-47); only the actions are drawn here.
        if let shown = connection.session, !connection.controls.isEmpty {
            let phase = shown.mode
            VStack(alignment: .leading, spacing: 6) {
                if let admission = connection.admissionAction {
                    Button {
                        Task { await connection.request(admission, shown: shown) }
                    } label: {
                        Label(text(Self.title(admission, phase: phase)), systemImage: WorkerControlsView.symbol(admission))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(LocalActionStyle())
                    .keyboardShortcut(shortcut(admission))
                    .accessibilityLabel(text(Self.title(admission, phase: phase)))
                    .accessibilityHint(text(Self.hint(admission, phase: phase))).help(text(Self.hint(admission, phase: phase)))
                    .disabled(connection.changingMode)
                }
                if let pending = connection.stopConfirmation {
                    confirmation(pending)
                } else if !Self.stops(connection.controls).isEmpty {
                    stopMenu(shown, phase: phase)
                }
                if connection.stopRefused {
                    Label(text(Self.changed), systemImage: "exclamationmark.triangle").font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
    private func stopMenu(_ shown: ServiceSessionSnapshot, phase: DrainPhase?) -> some View {
        let stops = Self.stops(connection.controls)
        let hint = stops.map { text(Self.hint($0, phase: phase)) }.joined(separator: " ")
        // A menu button drawn from a label is spoken by its icon, so the icon is drawn beside it, unspoken.
        return HStack(spacing: 6) {
            Image(systemName: "stop.circle").accessibilityHidden(true)
            // A title string, not a drawn label, so the menu button is spoken by it.
            Menu(text("Stop…")) {
                ForEach(stops, id: \.self) { action in
                    Button {
                        choose(action, shown: shown)
                    } label: {
                        Label(text(Self.title(action, phase: phase)), systemImage: WorkerControlsView.symbol(action))
                    }
                    .help(text(Self.hint(action, phase: phase)))
                }
            }
            .accessibilityLabel(text("Stop…")).accessibilityHint(hint).help(hint)
            .menuStyle(.borderlessButton).menuIndicator(.visible).frame(maxWidth: .infinity, alignment: .leading)
            .focused($focus, equals: .stop)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Palette.text.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        // A closed menu answers no key equivalent, so each stop's shortcut is its own unseen button, which does
        // exactly what the menu's item does: the immediate stop asks first.
        .background {
            ForEach(stops, id: \.self) { action in
                Button { choose(action, shown: shown) } label: { EmptyView() }
                    .keyboardShortcut(shortcut(action)).buttonStyle(.plain)
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
        }
        .disabled(connection.changingMode)
    }
    private func choose(_ action: WorkerControl, shown: ServiceSessionSnapshot) {
        if action == .stopCurrentWork {
            if connection.askToStopNow(shown: shown) { Task { @MainActor in focus = .cancel } }
        } else {
            Task { await connection.request(action, shown: shown) }
        }
    }
    private func confirmation(_ pending: ServiceConnection.StopConfirmation) -> some View {
        let job = ActiveJobView.title(pending.work, language: language)
        return VStack(alignment: .leading, spacing: 6) {
            Label(text("Stop this job now?"), systemImage: "xmark.octagon").font(.headline)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(verbatim: job).font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            Text(text(Self.consequence)).font(.callout).foregroundStyle(Palette.secondaryText.color)
                .fixedSize(horizontal: false, vertical: true)
            // Side by side while each fits on one line; otherwise one above the other, so neither wraps or breaks a word.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { cancelButton(oneLine: true); stopNowButton(job, oneLine: true) }
                VStack(alignment: .leading, spacing: 6) { cancelButton(oneLine: false); stopNowButton(job, oneLine: false) }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.hairline.color, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
    private func cancelButton(oneLine: Bool) -> some View {
        Button {
            connection.cancelStopNow()
            // The Stop menu is drawn again first, then takes focus back.
            Task { @MainActor in focus = .stop }
        } label: { Text(text("Cancel")).lineLimit(oneLine ? 1 : nil).fixedSize(horizontal: oneLine, vertical: false) }
        .buttonStyle(LocalActionStyle()).keyboardShortcut(.cancelAction)
        .focused($focus, equals: .cancel)
        .accessibilityLabel(text("Cancel"))
    }
    private func stopNowButton(_ job: String, oneLine: Bool) -> some View {
        Button {
            Task { await connection.confirmStopNow() }
        } label: {
            Label(text("Stop now"), systemImage: WorkerControlsView.symbol(.stopCurrentWork))
                .lineLimit(oneLine ? 1 : nil).fixedSize(horizontal: oneLine, vertical: false)
        }
        .buttonStyle(LocalActionStyle())
        .accessibilityLabel(text("Stop now") + ": " + job).accessibilityHint(text(Self.consequence))
        .disabled(connection.changingMode)
    }
    private func shortcut(_ action: WorkerControl) -> KeyboardShortcut {
        switch action {
        case .pause, .resume: .init("p", modifiers: [.command, .shift])
        case .stopAfterCurrentWork: .init("d", modifiers: [.command, .shift])
        case .stopCurrentWork: .init(".", modifiers: [.command, .shift])
        }
    }
}
/// The job in hand, first under the status (S-47): one project, its supplied title or else its partition, and under
/// it the stage. Work read from an observation that is not current says Last known. Nothing is invented for a place
/// held by no reported job.
struct ActiveJobView: View {
    let work: ServiceWork
    let current: Bool
    var language = "en"
    static func title(_ work: ServiceWork, language: String) -> String {
        work.title ?? (WorkerStrings.text("Partition", language) + " · " + work.partition)
    }
    static func stageLine(_ work: ServiceWork, current: Bool, language: String) -> String {
        (current ? "" : WorkerStrings.text("Last known", language) + ": ") + LiveWorkerControls.stage(work, language: language)
    }
    /// Whether the menu's work is current: a connected service whose observation is current and in contact.
    @MainActor static func current(_ connection: ServiceConnection) -> Bool {
        connection.session != nil && connection.readiness.map(MenuStatus.current) == true
    }
    var body: some View {
        let title = Self.title(work, language: language)
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: title).font(.headline).textSelection(.enabled).spoken(title)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: Self.stageLine(work, current: current, language: language))
                .font(.callout.weight(.medium)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The macOS push button truncates longer translations before the verb.
private struct LocalActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .lineLimit(nil).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Palette.text.color.opacity(configuration.isPressed ? 0.16 : 0.08),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}
