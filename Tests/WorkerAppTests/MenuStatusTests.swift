import SwiftUI
import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxWorker

// The one status the real menu opens on (S-18): derived from plain values, the first match winning, each with its
// own word in every language and its own symbol, so the colour never carries it alone.

private let source = ReadinessFixture.source
/// A readiness contact as the menu's receiver holds it: a report received at ten seconds, read `age` later, with
/// the Studio last heard from `controller` before the report was sent.
private func contact(lease: LeasePresentation, blockers: [ReadinessBlocker] = [], age: UInt64 = 2_000_000_000,
                     controller: UInt64? = 0) -> NativeReadinessContact {
    let report = ReadinessReport(lease: lease, advice: blockers.isEmpty ? .ready : .blocked, blockers: blockers)
    let publication = ReadinessPublication(report: report, event: .init(source: source, generation: UUID(), sequence: 1,
        receivedAtNanoseconds: 10_000_000_000, kind: .full, values: ReadinessFixture.values()), controllerContactAgeNanoseconds: controller)
    var receiver = NativeReadinessReceiver(source: source)
    receiver.receive(publication, at: 10_000_000_000)
    return receiver.contact(clock: FixedMonotonicClock(nanoseconds: 10_000_000_000 + age))
}

@MainActor struct MenuStatusTests {
    private let session = PreviewServiceTransport.session
    private let paired: PairingSnapshot, noIdentity: PairingSnapshot, noController: PairingSnapshot
    init() throws {
        paired = try PairingFixture.record(mode: "approved").snapshot
        noIdentity = try PairingFixture.record(mode: "error").snapshot
        noController = try PairingFixture.record(mode: "unpaired").snapshot
    }
    /// The status of a connected, paired Mac unless told otherwise.
    private func status(registration: ServiceRegistration = .enabled, issue: String? = nil, session: ServiceSessionSnapshot?? = .none,
                        pairing: PairingSnapshot? = nil, readiness: NativeReadinessContact?) -> MenuStatus {
        MenuStatus.derive(registration: registration, issue: issue, session: session ?? self.session, pairing: pairing ?? paired, readiness: readiness)
    }

    @Test func theFixturesAreTheMacsTheyClaimToBe() throws {
        #expect(paired.identityFingerprint != nil && paired.controller != nil)
        #expect(noIdentity.identityFingerprint == nil && noIdentity.controller == nil && noIdentity.workerName?.count == 8)
        #expect(noController.identityFingerprint != nil && noController.controller == nil)
        // The baseline every other test changes one thing in.
        #expect(contact(lease: .available).source.status == .current && contact(lease: .available, age: 35_000_000_000).source.status == .stale)
        #expect(contact(lease: .available, age: 65_000_000_000).source.status == .unavailable)
        #expect(status(readiness: contact(lease: .available)) == .eligible)
        // An observation with nothing in it is current too, for the place.
        let empty = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(contact(lease: .available).source)) as? [String: Any])
        var nothing = empty; nothing["status"] = "empty"
        let source = try JSONDecoder().decode(SourceSnapshot.self, from: JSONSerialization.data(withJSONObject: nothing))
        #expect(status(readiness: NativeReadinessContact(report: contact(lease: .available).report, source: source)) == .eligible)
    }

    @Test func eachStatusFromItsSmallestInput() {
        let eligible = contact(lease: .available)
        // Service problem: the app cannot find its service's configuration, or the connection reports an issue.
        #expect(status(registration: .unavailable, readiness: eligible) == .serviceProblem)
        #expect(status(issue: "Service connection unavailable", readiness: eligible) == .serviceProblem)
        // Setup: a service still to install or allow (step 1 since S-19), no identity, or an identity and no controller.
        for registration in [ServiceRegistration.missing, .approvalRequired] {
            #expect(status(registration: registration, session: .some(nil), readiness: nil) == .setup, "\(registration)")
            #expect(status(registration: registration, readiness: eligible) == .setup, "\(registration)")
        }
        #expect(status(pairing: noIdentity, readiness: eligible) == .setup)
        #expect(status(pairing: noController, readiness: eligible) == .setup)
        // Out of contact: this Mac's observation is stale or lost, or the Studio's last word is 30 seconds old.
        #expect(status(readiness: contact(lease: .available, age: 35_000_000_000)) == .outOfContact)
        #expect(status(readiness: contact(lease: .available, age: 65_000_000_000)) == .outOfContact)
        #expect(status(readiness: contact(lease: .available, controller: 28_000_000_000)) == .outOfContact)
        #expect(status(readiness: contact(lease: .available, controller: 27_000_000_000)) == .eligible)
        // Working, Can't take work, Eligible.
        #expect(status(readiness: contact(lease: .occupied, blockers: [.capacityOccupied])) == .working)
        #expect(status(readiness: contact(lease: .available, blockers: [.externalPowerRequired])) == .cannotTakeWork)
        #expect(status(readiness: eligible) == .eligible)
        // Unconfirmed: nothing observed, a report with no lease known, or contact nobody has heard of.
        #expect(status(readiness: nil) == .unconfirmed)
        #expect(status(readiness: NativeReadinessContact(report: nil, source: eligible.source)) == .unconfirmed)
        #expect(status(readiness: contact(lease: .unknown)) == .unconfirmed)
    }

    @Test func theFirstMatchWins() {
        let staleAndBlocked = contact(lease: .available, blockers: [.storageLow], age: 35_000_000_000)
        // An unpaired Mac with stale contact and a blocker is in Setup; a paired one is out of contact.
        #expect(status(pairing: noIdentity, readiness: staleAndBlocked) == .setup)
        #expect(status(pairing: noController, readiness: staleAndBlocked) == .setup)
        #expect(status(readiness: staleAndBlocked) == .outOfContact)
        // A service problem comes before everything, even with the issue set on an otherwise paired, eligible Mac.
        #expect(status(registration: .unavailable, pairing: noIdentity, readiness: staleAndBlocked) == .serviceProblem)
        // An install that failed is a problem although step 1 is still to do.
        #expect(status(registration: .missing, issue: "Service registration failed", session: .some(nil), readiness: nil) == .serviceProblem)
        #expect(status(registration: .missing, session: .some(nil), readiness: nil) == .setup)
        #expect(status(issue: "Service stop failed", readiness: contact(lease: .occupied, blockers: [.capacityOccupied])) == .serviceProblem)
        // A held place that has gone stale is out of contact, not Working.
        #expect(status(readiness: contact(lease: .occupied, blockers: [.capacityOccupied], age: 35_000_000_000)) == .outOfContact)
    }

    @Test func thePlaceDecidesBetweenWorkingEligibleAndUnconfirmed() {
        // Unknown and conflicting occupancy is never Eligible, with or without a blocker beside it.
        for lease in [LeasePresentation.unknown, .conflicting] {
            #expect(status(readiness: contact(lease: lease)) == .unconfirmed, "\(lease)")
            #expect(status(readiness: contact(lease: lease, blockers: [.leaseUnavailable])) == .cannotTakeWork, "\(lease)")
        }
        // An occupied place is Working with its own blocker, with another beside it, and with none.
        #expect(status(readiness: contact(lease: .occupied, blockers: [.capacityOccupied, .externalPowerRequired])) == .working)
        #expect(status(readiness: contact(lease: .occupied, blockers: [.paused])) == .working)
        #expect(status(readiness: contact(lease: .occupied)) == .working)
        // Any blocker but the occupied place's own stops a free one.
        for blocker in ReadinessBlocker.allCases where blocker != .capacityOccupied {
            #expect(status(readiness: contact(lease: .available, blockers: [blocker])) == .cannotTakeWork, "\(blocker)")
        }
        #expect(status(readiness: contact(lease: .available, blockers: [.capacityOccupied])) == .eligible)
    }

    @Test func aServiceThatHasNotAnsweredIsNeverTakenForSetup() {
        // Registered, no issue, no session yet: the pairing is the disconnected placeholder, so nothing about setup
        // is known.
        let placeholder = PairingSnapshot(status: "Unpaired")
        #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: nil, pairing: placeholder, readiness: nil) == .unconfirmed)
        #expect(MenuStatus.derive(registration: .enabled, issue: "Service connection unavailable", session: nil, pairing: placeholder, readiness: nil) == .serviceProblem)
    }

    @Test func everyStatusHasItsOwnWordSymbolAndColour() {
        let statuses = MenuStatus.allCases
        #expect(statuses == [.serviceProblem, .setup, .outOfContact, .working, .cannotTakeWork, .eligible, .unconfirmed])
        #expect(Set(statuses.map(\.symbol)).count == statuses.count && Set(statuses.map(\.key)).count == statuses.count)
        #expect(!statuses.map(\.key).contains("Ready"))
        for status in statuses {
            #expect(NSImage(systemSymbolName: status.symbol, accessibilityDescription: nil) != nil, "\(status.symbol)")
            #expect(WorkerStrings.text(status.key, "en") == status.key, "\(status)")
            var words: Set<String> = []
            for language in WorkerStrings.languages.dropFirst() {
                let word = WorkerStrings.text(status.key, language)
                #expect(word != status.key, "\(status.key) has no \(language) word")
                words.insert(word)
            }
            #expect(words.count >= 3, "\(status.key): \(words)")
        }
        // The colours follow S-17's roles; the three about the place are drawn as the place.
        #expect(statuses.map { Palette.status($0) } == [.attention, .attention, .stale, .held, .attention, .freeOutline, .unconfirmed])
        #expect(statuses.map(\.place) == [nil, nil, nil, .occupied, nil, .available, .unknown])
        #expect(MenuStatus.working.symbol == AdmissionView.symbol(.admitted) && MenuStatus.eligible.symbol == AdmissionView.symbol(.released))
        // The words a status is written in can be read on the surface; the held one is written in text beside its fill.
        for status in statuses {
            let role = status.place.map { Palette.placeWords($0) } ?? Palette.status(status)
            for dark in [false, true] {
                guard let ink = role.value(dark: dark), let ground = Palette.surface.value(dark: dark) else { Issue.record("\(role)"); continue }
                #expect(ink.contrast(with: ground) >= Palette.minimumContrast, "\(status) \(dark ? "dark" : "light")")
            }
        }
    }

    @Test func anEligiblePlaceNeedsACurrentObservation() throws {
        // Contact a full reconciliation is owed for is not current, so a free place is not claimed from it.
        let eligible = contact(lease: .available)
        let data = try JSONEncoder().encode(eligible.source)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["snapshotRequired"] = true
        let owed = try JSONDecoder().decode(SourceSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(status(readiness: NativeReadinessContact(report: eligible.report, source: owed)) == .unconfirmed)
        object["snapshotRequired"] = false; object["status"] = "partial"
        let partial = try JSONDecoder().decode(SourceSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(status(readiness: NativeReadinessContact(report: eligible.report, source: partial)) == .unconfirmed)
    }
}

extension MenuStatusTests {
    @Test func staticBarIconsAreDistinctAndSpokenInEachLanguage() async throws {
        let samples: [(String, MenuStatus, MenuBarStatus)] = [
            ("connected-ready", .eligible, .ready), ("connected-busy", .working, .busy),
            ("connected-paused", .cannotTakeWork, .paused), ("connected", .eligible, .unavailable)
        ]
        var pictures: Set<Data> = []
        for (name, menu, bar) in samples {
            let connection = try await ServiceMenuFixture.connection(name)
            let record = ServiceMenuFixture.record(name, connection)
            #expect(record.menuStatus == menu && record.menuBarStatus == bar)
            #expect(connection.readiness?.executionEnabled == false)
            for language in WorkerStrings.languages {
                let word = WorkerStrings.text(bar.rawValue, language)
                #expect(language == "en" || word != bar.rawValue)
                #expect(bar.spoken(language) == "Signalbox Worker — " + word)
            }
            func draw() throws -> Data {
                let status = try #require(ServiceMenuFixture.record(name, connection).menuBarStatus)
                return try NativePairingCapture.render(status.icon("en").frame(width: 24, height: 24), width: 24)
            }
            let picture = try draw()
            await connection.refresh()
            #expect(try draw() == picture)
            pictures.insert(picture)
        }
        #expect(pictures.count == 4)
    }

    @Test func onlyConfirmedEnabledWorkCanShowReady() async throws {
        for name in ["not-installed", "connected-unpaired", "connected-stale", "connected-lease-unknown", "connected-blocked"] {
            let connection = try await ServiceMenuFixture.connection(name)
            #expect(MenuBarStatus.of(connection, simulateEnabled: true) == .unavailable)
        }
        let occupied = contact(lease: .occupied, blockers: [.paused])
        #expect(MenuBarStatus.derive(status(readiness: occupied), contact: occupied) == .busy)
        for var uncertain in [contact(lease: .available, controller: nil), contact(lease: .unknown),
                              contact(lease: .available, blockers: [.capacityOccupied])] {
            uncertain.executionEnabled = true
            #expect(MenuBarStatus.derive(status(readiness: uncertain), contact: uncertain) == .unavailable)
        }
    }
}

extension MenuStatusTests {
    @Test func oneTitleAndOnlyAPartitionVerdict() async throws {
        for (name, stage, icon) in [
            ("transfer", "Receiving artifact", MenuBarStatus.busy), ("testing", "Testing", .busy),
            ("paused", "Testing", .paused), ("resumed", "Testing", .busy),
            ("result", "Partition · Tests passed", .unavailable)
        ] {
            let menu = try await ServiceMenuFixture.connection("work-" + name)
            let record = ServiceMenuFixture.record(name, menu)
            let work = try #require(menu.lastWork)
            #expect(work.title == ServiceMenuFixture.busyWork)
            #expect(LiveWorkerControls.stage(work, language: "en") == stage)
            #expect(MenuBarStatus.of(menu) == icon)
            #expect(menu.admissionAction == (name == "paused" ? .resume : .pause))
            let count = name == "resumed" ? 2 : name == "paused" ? 1 : 0
            #expect(record.replies.map(\.action) == Array(["pause", "resume"].prefix(count)))
            #expect(record.replies.map(\.phase) == Array([DrainPhase.paused, .accepting].prefix(count)))
            #expect(record.replies.allSatisfy { $0.recorded })
            menu.disconnect()
            #expect(menu.lastWork == work && menu.admissionAction == nil && MenuBarStatus.of(menu) == .unavailable)
            await menu.request(.pause)
            #expect(ServiceMenuFixture.record(name, menu).replies == record.replies)
        }
    }

    @Test func changesWaitForTheReplyAndIgnoreDuplicatesAndLateReplies() async throws {
        let transport = WaitingControl()
        let menu = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: transport)
        await menu.refresh()
        await menu.request(.resume)
        await menu.request(.stopCurrentWork)
        let first = Task { await menu.request(.pause) }
        try await transport.waitForRequest()
        await menu.request(.pause)
        #expect(menu.admissionAction == .pause && MenuBarStatus.of(menu) == .unavailable)
        transport.answer(.success(.init(admission: .paused, phase: .paused, recorded: false)))
        await first.value
        #expect(menu.admissionAction == .resume && MenuBarStatus.of(menu) == .paused && menu.session?.recorded == false)
        let next = Task { await menu.request(.resume) }
        try await transport.waitForRequest()
        #expect(menu.admissionAction == .resume && MenuBarStatus.of(menu) == .paused)
        menu.disconnect()
        transport.answer(.success(.init(recorded: true)))
        await next.value
        #expect(menu.session == nil && menu.admissionAction == nil && transport.actions == ["pause", "resume"])
        await menu.refresh()
        let failed = Task { await menu.request(.pause) }
        try await transport.waitForRequest()
        transport.answer(.failure(XPCServiceTransport.Failure.unavailable))
        await failed.value
        #expect(menu.session == nil && menu.issue != nil && menu.admissionAction == nil)
    }
}

private final class WaitingControl: ServiceTransport {
    @MainActor var actions: [String] = []
    @MainActor private var pending: CheckedContinuation<DrainStatus, Error>?
    func snapshot() async throws -> ServiceSessionSnapshot {
        var value = PreviewServiceTransport.session
        value.mode = .accepting
        return value
    }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot {
        try PairingFixture.record(mode: "approved").snapshot
    }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication {
        ServiceMenuFixture.readiness("connected")
    }
    func localControl(_ action: String, expected: UUID?) async throws -> DrainStatus {
        actions.append(action)
        return try await withCheckedThrowingContinuation { pending = $0 }
    }
    @MainActor func waitForRequest() async throws {
        for _ in 0..<100 where pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        try #require(pending != nil)
    }
    @MainActor func answer(_ result: Result<DrainStatus, Error>) { pending?.resume(with: result); pending = nil }
    func stopIfIdle() async throws -> Bool { false }
    func close() {}
}
