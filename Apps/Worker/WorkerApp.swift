import AppKit
import SwiftUI

struct WorkerOptions: Equatable {
    enum Invalid: Error { case arguments }
    var fixture = "unknown"
    var language = "en"
    var dark = false
    var capture: String?
    var stateOutput: String?
    static func parse(_ arguments: [String]) throws -> Self {
        var result = Self(); var index = 0
        while index < arguments.count {
            guard index + 1 < arguments.count else { throw Invalid.arguments }
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--fixture": guard ["active", "idle", "unknown", "long-title"].contains(value) else { throw Invalid.arguments }; result.fixture = value
            case "--language": guard WorkerStrings.languages.contains(value) else { throw Invalid.arguments }; result.language = value
            case "--appearance": guard ["light", "dark"].contains(value) else { throw Invalid.arguments }; result.dark = value == "dark"
            case "--capture": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.capture = value
            case "--state": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.stateOutput = value
            default: throw Invalid.arguments
            }
            index += 2
        }
        guard result.capture != nil || result.stateOutput == nil else { throw Invalid.arguments }
        return result
    }
    func state() -> WorkerState {
        let url = Bundle.main.url(forResource: fixture, withExtension: "json") ?? URL(fileURLWithPath: "/fixture-not-found")
        return FixtureSession.preview().load(url)
    }
    @MainActor func export() throws {
        guard let capture else { return }
        try NativeWorkerCapture.png(state: state(), language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
        if let stateOutput {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state().record(language: language)).write(to: URL(fileURLWithPath: stateOutput))
        }
    }
}
@main struct SignalboxWorkerApp: App {
    private let options: WorkerOptions
    init() {
        let args = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? Array(CommandLine.arguments.dropFirst()) : []
        do { options = try WorkerOptions.parse(args) }
        catch { fputs("Invalid fixture arguments\n", stderr); exit(2) }
        if options.capture != nil {
            do { try options.export(); exit(0) }
            catch { fputs("Native export failed: \(error)\n", stderr); exit(1) }
        }
    }
    var body: some Scene {
        MenuBarExtra("Signalbox Worker", systemImage: "questionmark.circle") {
            WorkerMenu(state: options.state(), language: options.language)
            Divider()
            Button(WorkerStrings.text("Quit", options.language)) { NSApplication.shared.terminate(nil) }.keyboardShortcut("q")
        }.menuBarExtraStyle(.window)
    }
}
