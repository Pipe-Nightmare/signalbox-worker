import SwiftUI
import AppKit

struct PairingView: View {
    let snapshot: PairingSnapshot
    let language: String
    var begin: (ControllerAddress) -> Void = { _ in }
    var approve: (UUID) -> Void = { _ in }
    var revoke: () -> Void = {}
    var createIdentity: () -> Void = {}
    /// Inside the real menu's third setup step (S-19) the step's title already says a Mac is unpaired, so the status
    /// line is drawn only when it says something else, and the step's button is its one prominent control.
    var inSetupStep = false
    /// Whether the panel draws this Mac's key fingerprint and, once paired, the controller and Unpair controller. The
    /// real menu leaves them to the Settings window (S-22); the pairing pictures keep them.
    var showsDetails = true
    @State private var host = ""
    @State private var port = "4433"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The line a person reads against the Studio's screen, or nothing when the service sent no name.
    static func nameLine(_ snapshot: PairingSnapshot, language: String) -> String? {
        snapshot.workerName.map { WorkerStrings.text("This Mac's name", language) + ": " + $0 }
    }
    /// The label and the full fingerprint of this Mac's own key, or nothing while it has no identity.
    static func fingerprintLines(_ snapshot: PairingSnapshot, language: String) -> (label: String, value: String)? {
        snapshot.identityFingerprint.map { (WorkerStrings.text("This Mac's key fingerprint", language), $0) }
    }
    /// The code to compare, only while the service says it is to be compared. A request the service has since refused
    /// keeps no code, controller key or approve button on screen: approving it again could only fail (S-50).
    static func comparable(_ snapshot: PairingSnapshot) -> PairingCandidate? {
        snapshot.status == "Compare both Macs" ? snapshot.candidate : nil
    }
    /// The create action is offered only when there is no identity and nothing else is under way.
    static func offersIdentityAction(_ snapshot: PairingSnapshot) -> Bool {
        snapshot.identityFingerprint == nil && snapshot.candidate == nil && snapshot.controller == nil
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // This Mac's name is not repeated here: since S-18 it heads the real menu, beside the status.
            if !inSetupStep || !SetupSteps.titleSays(snapshot.status) {
                Label(text(snapshot.status), systemImage: snapshot.controller == nil ? "link.badge.plus" : "link")
            }
            let comparing = Self.comparable(snapshot)
            if showsDetails, comparing == nil, let print = Self.fingerprintLines(snapshot, language: language) { fingerprint(print) }
            if let candidate = comparing {
                Text(text("Compare this code on both Macs before approving")).font(.callout)
                Text(candidate.code).font(.title2.monospaced()).textSelection(.enabled)
                    .spoken(text("Verification code") + ": " + candidate.code)
                // The code and both keys it covers are read together: the Studio's, then this Mac's, which is shown
                // here even where the menu leaves this Mac's details to Settings (S-50).
                Text(text("Controller")).font(.caption).accessibilityHidden(true)
                Text(keyText(candidate.peer.fingerprint.sha256)).font(.caption.monospaced()).textSelection(.enabled)
                    .spoken(text("Controller") + ": " + candidate.peer.fingerprint.sha256)
                if let print = Self.fingerprintLines(snapshot, language: language) { fingerprint(print) }
                Text(text("Approval expires after two minutes")).font(.caption)
                Button(text("Codes match — approve controller")) { approve(candidate.token) }.setupAction(inSetupStep)
                Button(text("Cancel pairing")) { revoke() }
            } else if let controller = snapshot.controller {
                // In the real menu the status line above is all a paired Mac shows here; the rest is in Settings.
                if showsDetails {
                    Text(text("Controller")).font(.caption).accessibilityHidden(true)
                    Text(snapshot.address ?? controller.machine.installationID.uuidString).font(.caption).textSelection(.enabled)
                        .spoken(text("Controller") + ": " + (snapshot.address ?? controller.machine.installationID.uuidString))
                    Button(text("Unpair controller")) { revoke() }
                }
            } else if Self.offersIdentityAction(snapshot) {
                // The status above already says the identity is required; the button is what to do about it.
                Button(text("Create this Mac's identity")) { createIdentity() }
            } else {
                // At the menu's 290 points this wraps rather than being cut short (S-24).
                Text(text("Enter the Studio address to request pairing")).font(.callout).fixedSize(horizontal: false, vertical: true)
                TextField(text("Studio address"), text: $host).accessibilityLabel(text("Studio address"))
                TextField(text("Port"), text: $port).accessibilityLabel(text("Port"))
                Button(text("Request pairing")) {
                    if let number = UInt16(port) { begin(.init(host: host, port: number)) }
                }.setupAction(inSetupStep).disabled(host.isEmpty || UInt16(port) == nil || UInt16(port) == 0)
            }
        }
    }
    /// A key as drawn. In the 290-point menu a whole key cannot fit one line, and wrapped as one word it is broken
    /// with an inserted hyphen that is not part of it, so it is drawn in groups of eight that wrap between groups
    /// (S-50). VoiceOver is given the key whole.
    static func grouped(_ key: String) -> String {
        stride(from: 0, to: key.count, by: 8).map { start in
            String(key.dropFirst(start).prefix(8))
        }.joined(separator: " ")
    }
    private func keyText(_ key: String) -> String { inSetupStep ? Self.grouped(key) : key }
    @ViewBuilder private func fingerprint(_ print: (label: String, value: String)) -> some View {
        Text(print.label).font(.caption).accessibilityHidden(true)
        Text(keyText(print.value)).font(.caption.monospaced()).textSelection(.enabled)
            .spoken(print.label + ": " + print.value)
    }
}

@MainActor enum NativePairingCapture {
    static func png(snapshot: PairingSnapshot, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — no real peer approval", language)).font(.headline).accessibilityAddTraits(.isHeader)
            // The real menu is headed with this Mac's name (S-18), so the pairing panel is drawn under it here too.
            if let name = MacName(pairing: snapshot, language: language) { name }
            PairingView(snapshot: snapshot, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try render(view)
    }
    /// A review seam. When set, it is handed the very view about to be drawn, laid out, so a check can read
    /// what a person and VoiceOver are given instead of a model of it. Nothing in the app sets it.
    static var inspector: ((NSView) -> Void)?
    /// Draws a panel `width` points wide at two pixels to the point. The menus are `MenuFooter.width` (S-24); every
    /// other panel keeps 440.
    static func render<V: View>(_ view: V, width: CGFloat = 440) throws -> Data {
        // TextField is backed by AppKit and cannot be flattened by ImageRenderer.
        // Host offscreen without ordering a window or driving the user's pointer.
        let hosting = NSHostingView(rootView: view)
        let height = ceil(hosting.fittingSize.height)
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.frame = frame; hosting.layoutSubtreeIfNeeded()
        inspector?(hosting)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(width * 2), pixelsHigh: Int(height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw PairingFailure.unavailable }
        bitmap.size = frame.size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw PairingFailure.unavailable }
        return data
    }
}
