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
struct LiveWorkerControls: View {
    @ObservedObject var connection: ServiceConnection
    let language: String
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }

    static func stage(_ work: ServiceWork, language: String) -> String {
        func text(_ key: String) -> String { WorkerStrings.text(key, language) }
        switch work.stage {
        case .transfer: return text("Receiving artifact")
        case .testing: return text("Testing")
        case .result: return text("Partition") + " · " + text((work.verdict ?? .unableToVerify).label)
        }
    }

    var body: some View {
        // The job in hand and the admission line lead the menu (S-47); only the actions are drawn here.
        if let shown = connection.session, !connection.controls.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(connection.controls, id: \.self) { action in
                    Button {
                        Task { await connection.request(action, shown: shown) }
                    } label: {
                        Label(text(action.label), systemImage: WorkerControlsView.symbol(action))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(LocalActionStyle())
                    .keyboardShortcut(shortcut(action))
                    .accessibilityLabel(text(action.label)).accessibilityHint(text(action.hint)).help(text(action.hint))
                    .disabled(connection.changingMode)
                }
            }
        }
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
        connection.session != nil && connection.readiness.map {
            !MenuStatus.outOfContact($0) && !$0.source.snapshotRequired && ($0.source.status == .current || $0.source.status == .empty)
        } == true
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
