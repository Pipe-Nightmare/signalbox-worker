import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxWorker

// The one simulator place a paired Mac's menu leads with (S-20): what it says, derived from plain values. The
// pictures are read in `InterfaceStateTests`.

private let source = ReadinessFixture.source
private let job = "Supplied job — retain verbatim, never translate"
/// The simulator holding `title`, as a service reports its last-known work.
private func simulator(_ title: String?, pool: String = "simulator") -> SnapshotValues {
    .init(resources: ["simulator": .init(identity: .init(machine: source.machine, poolKind: pool, localResourceID: "slot"), jobKey: title)])
}
/// A readiness contact as the menu's receiver holds it: a report received at ten seconds and read `age` later.
private func contact(lease: LeasePresentation, values: SnapshotValues = simulator(job), age: UInt64 = 2_000_000_000) -> NativeReadinessContact {
    let report = ReadinessReport(lease: lease, advice: .ready, blockers: [])
    let publication = ReadinessPublication(report: report, event: .init(source: source, generation: UUID(), sequence: 1,
        receivedAtNanoseconds: 10_000_000_000, kind: .full, values: values), controllerContactAgeNanoseconds: 0)
    var receiver = NativeReadinessReceiver(source: source)
    receiver.receive(publication, at: 10_000_000_000)
    return receiver.contact(clock: FixedMonotonicClock(nanoseconds: 10_000_000_000 + age))
}

@MainActor struct SimulatorPlaceTests {
    @Test func acquisitionSamplesRepeatTheNormalNativeDrawings() async throws {
        for (fraction, name, symbol) in [("0", "connected", "lock.open"), ("1", "connected-busy", "lock.fill")] {
            let options = try WorkerOptions.parse(["--place-fixture", fraction, "--capture", "/dev/null"])
            let sampled = try #require(options.serviceFixture)
            let ordinary = try await ServiceMenuFixture.connection(name)
            #expect(SimulatorPlace.of(ordinary.readiness).symbol == symbol)
            for dark in [false, true] {
                let expected = try NativeServiceMenuCapture.png(connection: ordinary, language: "en", dark: dark)
                for _ in 0..<2 {
                    let connection = try await ServiceMenuFixture.connection(sampled)
                    let frame = try NativeServiceMenuCapture.png(connection: connection, language: "en", dark: dark, sample: options.placeSample)
                    #expect(frame == expected, "Fraction \(fraction), dark \(dark)")
                }
            }
        }
    }

    @Test func onlyFixtureCapturesCanSampleTheRecordedChanges() {
        let sample = ["--place-fixture", "0"]
        let capture = ["--capture", "/dev/null"]
        for value in ["-1", "2", "0.5", "nan", "inf", "unknown"] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(["--place-fixture", value] + capture) }
        }
        #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(sample) }
        for other in [["--service-fixture", "connected"], ["--readiness-observation", "local"], sample] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(other + sample + capture) }
        }
        #expect(throws: WorkerOptions.Invalid.self) { try ServiceCommandOptions.parse(["--service", "capture", "en", "light"] + sample) }
    }

    @Test func onlyCurrentChangesMoveAndReversalStartsWhereTheFillReached() {
        func target(_ lease: LeasePresentation, stale: Bool = false, reduced: Bool = false) -> PlaceTarget {
            PlaceTarget(.of(contact(lease: lease, age: stale ? 35_000_000_000 : 0)), reduced: reduced)
        }
        let free = target(.available), held = target(.occupied)
        for end in [free, held] {
            #expect(end.fill(from: nil, painted: 0.4, progress: 0) == end.endpoint)
            #expect(end.fill(from: end, painted: 0.4, progress: 0) == end.endpoint)
            for gap in [target(.unknown), target(.conflicting), target(.occupied, stale: true), target(.available, stale: true)] {
                #expect(end.fill(from: gap, painted: 0.4, progress: 0) == end.endpoint)
                #expect(gap.fill(from: end, painted: 0.4, progress: 0) == gap.endpoint)
            }
        }
        #expect(target(.available, reduced: true).fill(from: held, painted: 1, progress: 0) == 0)
        #expect(target(.occupied, reduced: true).fill(from: free, painted: 0, progress: 0) == 1)
        let midway = held.fill(from: free, painted: 0, progress: 0.5)
        #expect(midway == 0.5)
        #expect([0, 0.5, 1, 2].map { free.fill(from: held, painted: midway, progress: $0) } == [0.5, 0.25, 0, 0])
    }

    @Test func staleStudioContactAlsoPreventsMotion() async throws {
        let stale = try await ServiceMenuFixture.connection("connected-stale")
        let place = SimulatorPlace.of(stale.readiness)
        // Since S-48 stale Studio contact also makes the place's values old, so it is not current either.
        #expect(!place.current && place.studioStale && !PlaceTarget(place, reduced: false).confirmed)
    }

    @Test func eachLeaseHasItsRoleWordAndSymbol() {
        let leases: [LeasePresentation] = [.occupied, .available, .unknown, .conflicting]
        let places = leases.map { SimulatorPlace.of(contact(lease: $0)) }
        #expect(places.map(\.lease) == leases)
        #expect(places.map(\.key) == ["Held", "Free", "Unknown", "Unknown"])
        #expect(leases.map { Palette.place($0) } == [.held, .freeOutline, .unconfirmed, .unconfirmed])
        // Unknown is hatched and never drawn hollow as a free place is; a conflict is unknown, never free or held.
        #expect(places.map(\.hatched) == [false, false, true, true])
        #expect(places.map(\.symbol) == ["lock.fill", "lock.open", AdmissionView.symbol(.unknown), AdmissionView.symbol(.unknown)])
        #expect(Set(places.prefix(3).map(\.symbol)).count == 3)
        for place in places { #expect(NSImage(systemSymbolName: place.symbol, accessibilityDescription: nil) != nil, "\(place.symbol)") }
        // Inside the held fill everything is in heldText; elsewhere the word is written as the place is and the
        // caption and the work are the menu's own caption and text.
        #expect(leases.map { Palette.placeSymbol($0) } == [.heldText, .text, .unconfirmed, .unconfirmed])
        #expect(leases.map { Palette.placeCaption($0) } == [.heldText, .secondaryText, .secondaryText, .secondaryText])
        #expect(leases.map { Palette.placeWork($0) } == [.heldText, .text, .text, .text])
        #expect(SimulatorPlaceView.minimumHeight >= 56)
    }

    @Test func theWorkIsTheLastKnownJobAndOnlyACurrentOneReadsAsLive() {
        // Held, from a current observation: the job, verbatim, and nothing else.
        let live = SimulatorPlace.of(contact(lease: .occupied))
        #expect(live.current && live.title == job && live.workLine("en") == job && live.workLine("ja") == job)
        // Held, from an observation 35 seconds old: the same job, marked as the last known, in the reader's language.
        let late = SimulatorPlace.of(contact(lease: .occupied, age: 35_000_000_000))
        #expect(!late.current && late.key == "Held" && late.workLine("en") == "Last known: " + job)
        #expect(late.workLine("de") == WorkerStrings.text("Last known", "de") + ": " + job && late.workLine("de") != late.workLine("en"))
        // Held with no job named still reads Held, never Free, and names no work.
        let nameless = SimulatorPlace.of(contact(lease: .occupied, values: simulator(nil)))
        #expect(nameless.key == "Held" && nameless.title == nil && nameless.workLine("en") == nil)
        let nothing = SimulatorPlace.of(contact(lease: .occupied, values: SnapshotValues()))
        #expect(nothing.key == "Held" && nothing.workLine("en") == nil)
        // A place a current observation finds free names no work, even where a job was last seen there; through a
        // contact gap the last-known work stays, as the last known.
        let free = SimulatorPlace.of(contact(lease: .available))
        #expect(free.key == "Free" && free.title == job && free.workLine("en") == nil)
        let gap = SimulatorPlace.of(contact(lease: .available, age: 75_000_000_000))
        #expect(!gap.current && gap.key == "Free" && gap.workLine("en") == "Last known: " + job)
        // A place nothing confirms gives what was last known, never as live, current or not.
        for lease in [LeasePresentation.unknown, .conflicting] {
            #expect(SimulatorPlace.of(contact(lease: lease)).workLine("en") == "Last known: " + job, "\(lease)")
        }
        // Only the simulator's own record is read; another pool's work is not the simulator's.
        #expect(SimulatorPlace.of(contact(lease: .occupied, values: simulator(job, pool: "build"))).title == nil)
        // No contact at all: unknown, with nothing to name.
        let none = SimulatorPlace.of(nil)
        #expect(none.lease == .unknown && none.key == "Unknown" && none.hatched && none.title == nil && none.workLine("en") == nil)
    }

    @Test func thePlacesWordsAreInAllFiveLanguages() {
        let keys = ["Simulator", "Held", "Free", "Unknown", "Last known"]
        for key in keys {
            #expect(WorkerStrings.text(key, "en") == key, "\(key)")
            for language in WorkerStrings.languages.dropFirst() {
                // Read with a stand-in default, so a word that is the same as English (German "Simulator") still counts.
                let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
                let word = bundle?.localizedString(forKey: key, value: "\u{0}missing", table: nil)
                #expect(word != nil && word != "\u{0}missing" && word?.isEmpty == false, "\(key) has no \(language) words")
            }
        }
        // The three states never share a word in any language.
        for language in WorkerStrings.languages {
            #expect(Set(["Held", "Free", "Unknown"].map { WorkerStrings.text($0, language) }).count == 3, "\(language)")
        }
    }
}
