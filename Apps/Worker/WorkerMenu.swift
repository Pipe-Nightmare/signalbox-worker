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
        // Held to a short display like the real menu (S-53).
        ShortDisplayColumn {
            content.padding([.horizontal, .top], 20).padding(.bottom, 16)
        } footer: {
            MenuFooter(studio: MenuFooter.studio(nil, language: language), language: language).padding([.horizontal, .bottom], 20)
        }.frame(width: MenuFooter.width, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
    }
    private var content: some View {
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
        }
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
/// How tall a menu or the Settings window may be drawn before what it holds scrolls (S-53). On a short display the
/// open menu used to run past the screen's edge and take its last actions with it; now its body scrolls and the
/// footer, with Settings… and Quit menu, stays in view. A menu that fits keeps its natural height, with no dead space.
enum ShortDisplay: Equatable, Sendable {
    /// The real app: the room the screen leaves under the menu bar.
    case screen
    /// A picture of the whole view, however tall: the review captures, unless they name a budget.
    case unlimited
    /// A fixed budget in points, for a short-display capture or a test.
    case budget(CGFloat)
    /// The height a short-display capture and its tests are held to, with the menu's 290-point width.
    static let reviewBudget: CGFloat = 480
    /// Kept clear below the menu, and in Settings the window's title bar too.
    static let menuMargin: CGFloat = 12
    static let windowChrome: CGFloat = 40
    /// Never less than this, so a broken screen reading cannot squeeze the menu to nothing.
    static let minimum: CGFloat = 240
    /// The budget in points, or nil for none. `chrome` is what the window adds above the view.
    @MainActor func points(chrome: CGFloat = 0) -> CGFloat? {
        switch self {
        case .unlimited: nil
        case .budget(let points): points
        case .screen: NSScreen.main.map { Self.fit($0.visibleFrame.height, chrome: chrome) }
        }
    }
    /// What a screen's visible height leaves for the view.
    static func fit(_ visible: CGFloat, chrome: CGFloat = 0) -> CGFloat { max(minimum, visible - menuMargin - chrome) }
    /// Review fixtures named `short-<fixture>` draw `<fixture>` at the review budget; `-end` draws it scrolled to its end.
    static let prefix = "short-", endSuffix = "-end"
    static func fixture(_ name: String) -> (base: String, height: ShortDisplay, end: Bool) {
        guard name.hasPrefix(prefix) else { return (name, .unlimited, false) }
        var base = String(name.dropFirst(prefix.count))
        let end = base.hasSuffix(endSuffix)
        if end { base = String(base.dropLast(endSuffix.count)) }
        return (base, .budget(reviewBudget), end)
    }
}
private struct ShortDisplayKey: EnvironmentKey { static let defaultValue = ShortDisplay.screen }
private struct ScrolledToEndKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// How tall the menu and Settings may be drawn (S-53); the real app's screen unless a capture says otherwise.
    var shortDisplay: ShortDisplay {
        get { self[ShortDisplayKey.self] }
        set { self[ShortDisplayKey.self] = newValue }
    }
    /// A capture that shows a scrolled body at its end, where its last action is.
    var scrolledToEnd: Bool {
        get { self[ScrolledToEndKey.self] }
        set { self[ScrolledToEndKey.self] = newValue }
    }
}
/// Lays out a body and a footer at their natural height until that passes the budget; then the body is given what
/// the footer leaves and scrolls, and the footer stays whole at the bottom. The height asked of it is ignored, so a
/// menu that fits is never stretched.
private struct BudgetedColumn: Layout {
    let budget: CGFloat
    private func heights(_ width: CGFloat?, _ subviews: Subviews) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width, height: min(heights(width, subviews).reduce(0, +), budget))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let footer = subviews.dropFirst().reduce(CGFloat(0)) { $0 + $1.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height }
        var y = bounds.minY
        for (index, subview) in subviews.enumerated() {
            let height = index == 0 ? max(0, bounds.height - footer) : subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }
}
/// A menu's or the Settings window's body above its footer, held to the display's height (S-53). With no budget it is
/// the plain column it always was; with one, the body is always in a scroll view, so nothing in it is rebuilt, and
/// nothing typed or opened is lost, when it starts or stops needing to scroll. Keyboard order is unchanged: the body,
/// then the footer.
struct ShortDisplayColumn<Content: View, Footer: View>: View {
    var chrome: CGFloat = 0
    @ViewBuilder let content: Content
    @ViewBuilder let footer: Footer
    @Environment(\.shortDisplay) private var height
    @Environment(\.scrolledToEnd) private var end
    var body: some View {
        if let budget = height.points(chrome: chrome) {
            BudgetedColumn(budget: budget) {
                ScrollView(.vertical) { content.frame(maxWidth: .infinity, alignment: .leading) }
                    .scrollBounceBehavior(.basedOnSize).defaultScrollAnchor(end ? .bottom : .top)
                footer
            }
        } else {
            VStack(alignment: .leading, spacing: 0) { content; footer }
        }
    }
}
@MainActor enum NativeWorkerCapture {
    static func png(state: WorkerState, language: String, dark: Bool) throws -> Data {
        try NativePairingCapture.render(WorkerMenu(state: state, language: language)
            .environment(\.shortDisplay, .unlimited).environment(\.locale, Locale(identifier: language)).environment(\.colorScheme, dark ? .dark : .light), width: MenuFooter.width)
    }
}
