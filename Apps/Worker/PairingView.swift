import SwiftUI
import AppKit

struct PairingView: View {
    let snapshot: PairingSnapshot
    let language: String
    var begin: (ControllerAddress) -> Void = { _ in }
    var approve: (UUID) -> Void = { _ in }
    var revoke: () -> Void = {}
    @State private var host = ""
    @State private var port = "4433"
    private func text(_ key: String) -> String { WorkerStrings.text(key, language) }
    /// The line a person reads against the Studio's screen, or nothing when the service sent no name.
    static func nameLine(_ snapshot: PairingSnapshot, language: String) -> String? {
        snapshot.workerName.map { WorkerStrings.text("This Mac's name", language) + ": " + $0 }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(text(snapshot.status), systemImage: snapshot.controller == nil ? "link.badge.plus" : "link")
            if let line = Self.nameLine(snapshot, language: language) {
                Text(line).font(.callout.monospaced()).textSelection(.enabled).accessibilityLabel(line)
            }
            if let candidate = snapshot.candidate {
                Text(text("Compare this code on both Macs before approving")).font(.callout)
                Text(candidate.code).font(.title2.monospaced()).textSelection(.enabled)
                    .accessibilityLabel(text("Verification code") + ": " + candidate.code)
                Text(candidate.peer.fingerprint.sha256).font(.caption.monospaced()).textSelection(.enabled)
                Text(text("Approval expires after two minutes")).font(.caption)
                Button(text("Codes match — approve controller")) { approve(candidate.token) }
                Button(text("Cancel pairing")) { revoke() }
            } else if let controller = snapshot.controller {
                Text(snapshot.address ?? controller.machine.installationID.uuidString).font(.caption).textSelection(.enabled)
                Button(text("Unpair controller")) { revoke() }
            } else {
                Text(text("Enter the Studio address to request pairing")).font(.callout)
                TextField(text("Studio address"), text: $host).accessibilityLabel(text("Studio address"))
                TextField(text("Port"), text: $port).accessibilityLabel(text("Port"))
                Button(text("Request pairing")) {
                    if let number = UInt16(port) { begin(.init(host: host, port: number)) }
                }.disabled(host.isEmpty || UInt16(port) == nil || UInt16(port) == 0)
                Text(text("A local TLS identity is required before pairing")).font(.caption)
            }
        }
    }
}

@MainActor enum NativePairingCapture {
    static func png(snapshot: PairingSnapshot, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — no real peer approval", language)).font(.headline)
            PairingView(snapshot: snapshot, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try render(view)
    }
    static func render<V: View>(_ view: V) throws -> Data {
        // TextField is backed by AppKit and cannot be flattened by ImageRenderer.
        // Host offscreen without ordering a window or driving the user's pointer.
        let hosting = NSHostingView(rootView: view)
        let height = ceil(hosting.fittingSize.height)
        let frame = NSRect(x: 0, y: 0, width: 440, height: height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = hosting
        defer { window.contentView = nil; window.close() }
        hosting.frame = frame; hosting.layoutSubtreeIfNeeded()
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 880, pixelsHigh: Int(height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { throw PairingFailure.unavailable }
        bitmap.size = frame.size
        hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw PairingFailure.unavailable }
        return data
    }
}
