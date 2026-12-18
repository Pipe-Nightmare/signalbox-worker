import SwiftUI

// Setup as three numbered steps (S-19, F-09). Greg's review of the real menu on 2026-12-09 found the setup problem
// said three times at one weight. A Mac that is not yet paired now shows the three things it takes, in order: the
// finished ones ticked with their words kept, the current one as the only step with a button, the later ones dimmed.
// The steps follow states that already exist; nothing here asks the service for anything new.

/// One of the three things a Mac needs before the Studio can send it work, in the order they are done.
enum SetupStep: Int, CaseIterable, Comparable, Sendable {
    case install = 1, identity, pair

    static func < (one: SetupStep, other: SetupStep) -> Bool { one.rawValue < other.rawValue }
    /// The catalogue key of the step's title.
    var key: String {
        switch self {
        case .install: "Install the service"
        case .identity: "Create this Mac's identity"
        case .pair: "Pair with the Studio"
        }
    }
    /// The number drawn beside a step still to do, and the tick beside one that is done.
    var symbol: String { "\(rawValue).circle" }
    static let doneSymbol = "checkmark.circle.fill"
}

/// Where a Mac stands in its setup, or nothing when it has none to do or none that can be known.
struct SetupSteps: Equatable, Sendable {
    /// How a step stands against the current one.
    enum Standing: String, CaseIterable, Sendable {
        case done, current, later
        /// The catalogue key VoiceOver is given with the step's title, so the tick is never the only sign.
        var key: String {
            switch self {
            case .done: "Done"
            case .current: "Current step"
            case .later: "Later step"
            }
        }
    }
    /// What the current step's one button does. Each is an action the menu already had, except opening Login
    /// Items, which is the system's own and asks the service for nothing.
    enum Action: String, Sendable {
        case install, openLoginItems, createIdentity, pair, approve
        /// The button's catalogue key. Where it is the step's own title, the title is drawn as the button.
        var key: String {
            switch self {
            case .install: SetupStep.install.key
            case .openLoginItems: "Open Login Items"
            case .createIdentity: SetupStep.identity.key
            case .pair: "Request pairing"
            case .approve: "Codes match — approve controller"
            }
        }
    }

    let current: SetupStep
    let action: Action

    func standing(_ step: SetupStep) -> Standing { step < current ? .done : step == current ? .current : .later }
    /// Whether the current step's title is its button, so the menu never says the same words twice.
    var titleIsTheButton: Bool { action.key == current.key }

    /// The steps for the menu's own state, the first unfinished one current. Registration `unavailable` is a
    /// service problem, not a step. A service that has not answered says nothing about pairing, because the menu's
    /// pairing is then the placeholder it keeps while disconnected, so no step is claimed from it. A paired Mac has
    /// no steps. The identity step is current exactly when the pairing view would offer to create the identity. In
    /// the pairing step the one next action is approving a code still to compare, and otherwise requesting pairing,
    /// which is also how a refused request is tried again (S-50).
    static func derive(registration: ServiceRegistration, session: ServiceSessionSnapshot?, pairing: PairingSnapshot) -> SetupSteps? {
        switch registration {
        case .missing: return .init(current: .install, action: .install)
        case .approvalRequired: return .init(current: .install, action: .openLoginItems)
        case .unavailable: return nil
        case .enabled: break
        }
        guard session != nil, pairing.controller == nil else { return nil }
        if PairingView.offersIdentityAction(pairing) { return .init(current: .identity, action: .createIdentity) }
        return .init(current: .pair, action: PairingView.comparable(pairing) != nil ? .approve : .pair)
    }
    /// The steps of the menu's own connection, as it stands.
    @MainActor static func of(_ connection: ServiceConnection) -> SetupSteps? {
        derive(registration: connection.registration, session: connection.session, pairing: connection.pairing)
    }
    /// A pairing status the step's title already says, which the menu does not repeat under it. Any other status,
    /// a failure or a code to compare, is still shown.
    static func titleSays(_ status: String) -> Bool { status == "Worker identity required" || status == "Unpaired" }
}

/// The three steps as the menu draws them. The current step's button is the one prominent control; what else the
/// current step needs (a button whose words are not its title, the address form, the code comparison) is drawn
/// under its title by the menu that owns those actions.
struct SetupStepsView<Detail: View>: View {
    let steps: SetupSteps
    var language = "en"
    /// The current step's button, when its title is the button.
    var perform: () -> Void = {}
    @ViewBuilder var detail: () -> Detail
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(SetupStep.allCases, id: \.self) { step in
                row(step, steps.standing(step))
                if steps.standing(step) == .current {
                    detail().padding(.leading, 30)
                }
            }
        }
    }
    @ViewBuilder private func row(_ step: SetupStep, _ standing: SetupSteps.Standing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: standing == .done ? SetupStep.doneSymbol : step.symbol)
                .font(.body.weight(standing == .current ? .semibold : .regular))
                .foregroundStyle((standing == .later ? Palette.secondaryText : Palette.text).color)
                .frame(width: 22).accessibilityHidden(true)
            if standing == .current && steps.titleIsTheButton {
                Button(action: perform) { Text(text(step.key)).multilineTextAlignment(.leading) }
                    .buttonStyle(SetupActionStyle())
                    .accessibilityLabel(text(step.key)).accessibilityValue(text(standing.key))
            } else {
                Text(text(step.key))
                    .font(standing == .current ? .body.weight(.semibold) : .body)
                    .foregroundStyle((standing == .later ? Palette.secondaryText : Palette.text).color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(text(step.key)).accessibilityValue(text(standing.key))
            }
        }
    }
}

/// The one prominent control in a setup step: hazard yellow with its words in `heldText`, which is what can be read
/// on the yellow in both appearances (S-17); the text colour on it cannot.
struct SetupActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Prominent(configuration: configuration) }
    private struct Prominent: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.body.weight(.semibold))
                .foregroundStyle(Palette.heldText.color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Palette.held.color))
                .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(Rectangle())
        }
    }
}

extension View {
    /// Draws a button as the setup step's prominent control when `prominent`, and as it was otherwise.
    @ViewBuilder func setupAction(_ prominent: Bool) -> some View {
        if prominent { buttonStyle(SetupActionStyle()) } else { self }
    }
}
