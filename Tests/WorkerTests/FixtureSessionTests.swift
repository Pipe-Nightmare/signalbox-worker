import Foundation
import AppKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

struct MemoryReader: FixtureReader {
    let data: Data
    func read(_ url: URL) throws -> Data { data }
}
struct RefusingReader: FixtureReader {
    func read(_ url: URL) throws -> Data { throw FixtureOnlyEffects.Disabled.fixtureOnly }
}
struct FixtureSessionTests {
    func fixture(_ name: String) -> WorkerState {
        var options = WorkerOptions(); options.fixture = name; return options.state()
    }
    @Test func suppliedTitleAndIndependentUnpairedState() throws {
        let state = fixture("active")
        #expect(state.statusKey == "Fixture work")
        #expect(state.jobs.count == 1)
        #expect(state.jobs.first?.title == "A fixture job reaches the native menu")
        #expect(state.jobs.first?.repository == "signalbox-worker")
        #expect(state.jobs.first?.stageKey == "stage.testing")
        let record = state.record(language: "en")
        #expect(record.mode == "fixture" && record.pairing == "unpaired" && !record.executionEnabled)
        #expect(state.transcript.projection.logicalGateCount == 1)
        #expect(state.transcript.receivedAtNanoseconds == 125)
        #expect(state.transcript.provenance.kind == "fixture")
    }
    @Test func emptyAndUnknownNeverConflate() {
        #expect(fixture("idle").statusKey == "Idle")
        #expect(fixture("idle").jobs.isEmpty)
        #expect(fixture("unknown").statusKey == "Unknown")
        #expect(fixture("unknown").jobs.isEmpty)
    }
    @Test func effectSeamsRefuseAndReadersRemainInjected() async throws {
        let url = URL(fileURLWithPath: "/not-a-real-lease-root")
        let session = FixtureSession.preview(reader: RefusingReader())
        #expect(session.load(url).statusKey == "Unknown")
        #expect(session.load(url).transcript.issue == .unreadable)
        #expect(throws: FixtureOnlyEffects.Disabled.self) { try session.process.inspect() }
        await #expect(throws: FixtureOnlyEffects.Disabled.self) { try await session.environment.transport.send(Data()) }
        await #expect(throws: FixtureOnlyEffects.Disabled.self) { try await session.environment.executor.execute(ArtifactExecutionRequest(artifactID: "fixture", partitionID: "fixture")) }
        #expect(session.environment.roots.artifacts.path == "/fixture-only-no-live-roots")
        #expect(session.environment.processIdentity.processID == 0)
    }
    @Test func malformedUnsupportedAndClockRegressionStayUnknown() throws {
        let url = URL(fileURLWithPath: "/fixture-only")
        for (input, issue) in [("garbage", FixtureIssue.malformed), ("{\"version\":2,\"sources\":[]}", .unsupportedVersion)] {
            let state = FixtureSession.preview(reader: MemoryReader(data: Data(input.utf8))).load(url)
            #expect(state.statusKey == "Unknown")
            #expect(state.transcript.issue == issue)
            #expect(state.jobs.isEmpty)
        }
        let activeURL = try #require(Bundle.main.url(forResource: "active", withExtension: "json"))
        let state = FixtureSession.preview(clock: FixedMonotonicClock(nanoseconds: 0)).load(activeURL)
        #expect(state.transcript.issue == .clockBeforeObservation)
        #expect(state.statusKey == "Unknown")
    }
    @Test(.mainThreadTurn) @MainActor func nativeLongTitleAndAllLocalesRender() throws {
        let state = fixture("long-title")
        #expect(try #require(state.jobs.first?.title).count > 170)
        #expect(state.record(language: "en").accessibleTitles == state.jobs.map { $0.title! })
        for language in WorkerStrings.languages {
            #expect(!WorkerStrings.text("Unpaired", language).isEmpty)
            if language != "en" { #expect(WorkerStrings.text("Unpaired", language) != "Unpaired") }
            for dark in [false, true] {
                let data = try NativeWorkerCapture.png(state: state, language: language, dark: dark)
                let image = try #require(NSBitmapImageRep(data: data))
                // The fixture menu is drawn at the menu's 290 points since S-24.
                #expect(image.pixelsWide == Int(MenuFooter.width * 2))
                #expect(image.pixelsHigh > 600)
            }
        }
        #expect(WorkerStrings.stage("future") == "Unknown")
        #expect(WorkerStrings.stage("stage.building") == "Building")
        #expect(WorkerStrings.stage("stage.waiting") == "Waiting")
    }
    @Test func optionsRefuseUnsafeOrUnknownValues() throws {
        let options = try WorkerOptions.parse(["--fixture", "active", "--language", "ja", "--appearance", "dark", "--capture", "/dev/null", "--state", "/dev/null"])
        #expect(options.fixture == "active" && options.language == "ja" && options.dark)
        for args in [["--bogus", "x"], ["--fixture"], ["--fixture", "live"], ["--language", "xx"], ["--appearance", "sepia"], ["--capture", "relative"], ["--state", "relative"], ["--state", "/dev/null"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(args) }
        }
        #expect(try WorkerOptions.parse([]).fixture == "unknown")
    }
    @Test(.mainThreadTurn) @MainActor func exportWritesRealPNGAndRecordToDiscardSink() throws {
        let options = try WorkerOptions.parse(["--fixture", "active", "--capture", "/dev/null", "--state", "/dev/null"])
        try options.export()
        try WorkerOptions().export()
        let bad = try WorkerOptions.parse(["--capture", "/missing-parent/fixture.png"])
        #expect(throws: (any Error).self) { try bad.export() }
    }
}
