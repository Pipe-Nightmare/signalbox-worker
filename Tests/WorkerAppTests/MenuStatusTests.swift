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
        #expect(status(readiness: NativeReadinessContact(report: contact(lease: .available).report, source: source, controllerAgeNanoseconds: 0)) == .eligible)
        // Since S-48 an unknown Studio age is never taken for a fresh one.
        #expect(status(readiness: NativeReadinessContact(report: contact(lease: .available).report, source: source)) == .unconfirmed)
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
        #expect(status(readiness: NativeReadinessContact(report: eligible.report, source: owed, controllerAgeNanoseconds: 0)) == .unconfirmed)
        object["snapshotRequired"] = false; object["status"] = "partial"
        let partial = try JSONDecoder().decode(SourceSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(status(readiness: NativeReadinessContact(report: eligible.report, source: partial, controllerAgeNanoseconds: 0)) == .unconfirmed)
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
            // Since S-48 paused testing stays Busy; the pause is said beside it.
            ("paused", "Testing", .busy), ("resumed", "Testing", .busy),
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

/// What the drawn real menu says to VoiceOver, in order: each heading, line and button by its label or value.
@MainActor private func spoken(_ connection: ServiceConnection, language: String = "en") throws -> [String] {
    func string(_ object: NSObject, _ key: String) -> String {
        guard object.responds(to: NSSelectorFromString(key)), let value = object.value(forKey: key) else { return "" }
        return (value as? String) ?? "\(value)"
    }
    func walk(_ root: Any) -> [String] {
        guard let object = root as? NSObject else { return [] }
        var found: [String] = []
        let role = string(object, "accessibilityRole")
        if !role.isEmpty, role != "AXGroup", role != "AXImage" {
            let label = string(object, "accessibilityLabel")
            found.append(label.isEmpty ? string(object, "accessibilityValue") : label)
        }
        let children = object.responds(to: NSSelectorFromString("accessibilityChildren")) ? (object.value(forKey: "accessibilityChildren") as? [Any]) ?? [] : []
        for child in children { found += walk(child) }
        return found
    }
    _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true, with: "AXEnhancedUserInterface")
    var said: [String] = []
    NativePairingCapture.inspector = { view in said = walk(view) }
    defer { NativePairingCapture.inspector = nil }
    _ = try NativeServiceMenuCapture.png(connection: connection, language: language, dark: false)
    // The capture's own fixture heading, bar icon and fixture caption are not the menu's.
    return Array(said.drop { $0 != WorkerStrings.text("Execution disabled", language) }.dropFirst())
}

// S-47: the menu leads with the job in hand, then the one simulator place, then one admission line.
extension MenuStatusTests {
    @Test func aTransferOrTestOutranksASampledEligibleReport() async throws {
        let eligible = contact(lease: .available)
        for stage in [ServiceWork.Stage.transfer, .testing] {
            let work = ServiceWork(partition: "unit-a", title: nil, stage: stage)
            #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: paired, readiness: eligible, work: work) == .working, "\(stage)")
            // Work in hand does not hide lost contact, a problem or setup.
            #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: paired,
                                      readiness: contact(lease: .available, age: 35_000_000_000), work: work) == .outOfContact)
            #expect(MenuStatus.derive(registration: .enabled, issue: "Service stop failed", session: session, pairing: paired, readiness: eligible, work: work) == .serviceProblem)
            #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: noController, readiness: eligible, work: work) == .setup)
            // The service's word is enough before any readiness has been observed.
            #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: paired, readiness: nil, work: work) == .working)
        }
        // A finished result is not work in hand.
        let result = ServiceWork(partition: "unit-a", title: nil, stage: .result, verdict: .testsPassed)
        #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: paired, readiness: eligible, work: result) == .eligible)
        // The real menu's transfer fixture is sampled eligible and free, and opens on Working.
        let transfer = try await ServiceMenuFixture.connection("work-transfer")
        #expect(transfer.readiness?.report?.lease == .available && MenuStatus.of(transfer) == .working)
        #expect(try await MenuStatus.of(ServiceMenuFixture.connection("work-result")) == .eligible)
    }

    @Test func theJobLeadsAndTheProjectStageAdmissionAndPlaceAreEachSaidOnce() async throws {
        let title = ServiceMenuFixture.busyWork
        for (name, stage, admission) in [("work-transfer", "Receiving artifact", "Taking new work · Permission unknown"),
                                         ("work-testing", "Testing", "Taking new work · Permission unknown"),
                                         ("work-paused", "Testing", "New work paused")] {
            let menu = try await ServiceMenuFixture.connection(name)
            let said = try spoken(menu)
            let status = WorkerStrings.text(MenuStatus.working.key, "en")
            // The name and status, then the project and its stage, then the place, then the admission line.
            let order = [status, title, stage, "Simulator", admission]
            let found = order.map { said.firstIndex(of: $0) }
            #expect(found.allSatisfy { $0 != nil } && found.compactMap { $0 } == found.compactMap { $0 }.sorted(), "\(name): \(said)")
            for line in order { #expect(said.filter { $0 == line }.count == 1, "\(name) says \(line) \(said.filter { $0 == line }.count) times: \(said)") }
            // Pausing is said by the admission line alone; the place's own blocker is not a reason work cannot be taken.
            #expect(!said.contains { $0.hasPrefix("Can't take work") }, "\(name): \(said)")
        }
    }

    @Test func anAbsentTitleFallsBackToItsPartitionAndAnonymousOccupancyInventsNothing() async throws {
        let untitled = ServiceWork(partition: "unit-b", title: nil, stage: .testing)
        for language in WorkerStrings.languages {
            #expect(ActiveJobView.title(untitled, language: language) == WorkerStrings.text("Partition", language) + " · unit-b")
        }
        #expect(ActiveJobView.title(ServiceWork(partition: "unit-b", title: "Supplied", stage: .testing), language: "en") == "Supplied")
        #expect(ActiveJobView.stageLine(untitled, current: false, language: "en") == "Last known: Testing")
        // A place held by no reported job: Working, held, with no job named, no failure and no reason it cannot work.
        let menu = try await ServiceMenuFixture.connection("connected-busy")
        let held = contact(lease: .occupied, blockers: [.capacityOccupied])
        var session = self.session; session.mode = .accepting
        #expect(MenuStatus.derive(registration: .enabled, issue: nil, session: session, pairing: paired, readiness: held) == .working)
        #expect(AdmissionReading.of(session: session, contact: held) == .taking(.unknown))
        let place = SimulatorPlace(lease: .occupied, title: nil, current: true)
        #expect(place.workLine("en") == nil && place.key == "Held")
        let said = try spoken(menu)
        #expect(menu.lastWork == nil && !said.contains { $0.hasPrefix("Can't take work") || $0.contains("Partition") || $0.contains("failed") }, "\(said)")
        // Where the menu leads with the job, the place does not name it again.
        let named = SimulatorPlace(lease: .occupied, title: "Supplied", current: true)
        #expect(named.workLine("en") == "Supplied" && named.withoutWork().workLine("en") == nil && named.withoutWork().key == named.key)
    }

    @Test func aFreePlaceGrantsNoPermission() throws {
        var accepting = session; accepting.mode = .accepting
        let free = contact(lease: .available)
        #expect(AdmissionReading.of(session: accepting, contact: free) == .taking(.unknown))
        #expect(AdmissionReading.of(session: session, contact: free) == .permission(.unknown))
        // Only a ready grant the service reports is one job; anything spent, expired or absent is none.
        #expect(AdmissionReading.of(session: accepting, contact: free, permission: .init(state: .ready, grant: UUID())) == .taking(.oneJob))
        #expect(AdmissionReading.permission(.init(state: .ready)) == .unknown)
        for state in [PermissionReport.State.none, .consumed, .expired] { #expect(AdmissionReading.permission(.init(state: state)) == .none, "\(state)") }
        #expect(AdmissionReading.of(session: nil, contact: free) == nil && AdmissionReading.of(session: accepting, contact: nil) == nil)
        // A held place and a ready grant still say only what the grant says.
        #expect(AdmissionReading.of(session: accepting, contact: contact(lease: .occupied, blockers: [.capacityOccupied]), permission: .init(state: .ready, grant: UUID())) == .taking(.oneJob))
        #expect(Set([AdmissionReading.taking(.unknown), .taking(.oneJob), .taking(.none)].map(\.symbol)).count == 3)
    }

    @Test func noUnconditionalDisabledClaimAndAnActualBlockerKeepsItsNextStep() async throws {
        for name in ["connected", "work-testing", "connected-busy"] {
            let said = try spoken(try await ServiceMenuFixture.connection(name))
            #expect(!said.contains("Execution disabled") && !said.contains("Environment eligible — execution disabled"), "\(name): \(said)")
        }
        // The blocked Mac keeps its reasons, each with what would clear it, as the admission line.
        let blocked = try await ServiceMenuFixture.connection("connected-blocked")
        let reading = try #require(AdmissionReading.of(session: blocked.session, contact: blocked.readiness))
        guard case .blocked(let blockers) = reading else { Issue.record("\(reading)"); return }
        #expect(blockers == blocked.readiness?.report?.blockers.filter { $0 != .capacityOccupied } && !blockers.isEmpty)
        let said = try spoken(blocked)
        #expect(said.contains(BlockerAdvice.summary(blockers, "en")), "\(said)")
        // A pause or drain is said with whether a restart keeps it; a stopping service's holds stay listed.
        var draining = session; draining.mode = .draining
        #expect(AdmissionReading.of(session: draining, contact: contact(lease: .available, blockers: [.draining])) == .mode(.draining))
        // Late contact stops new work without inventing a reason.
        var accepting = session; accepting.mode = .accepting
        #expect(AdmissionReading.of(session: accepting, contact: contact(lease: .available, controller: 31_000_000_000)) == .blocked([]))
    }

    @Test func theAdmissionWordingIsTranslatedWithPluralCounts() throws {
        for reading in [AdmissionReading.taking(.unknown), .taking(.oneJob), .taking(.none), .permission(.unknown), .mode(.paused)] {
            let english = try #require(reading.words("en"))
            var words: Set<String> = [english]
            for language in WorkerStrings.languages.dropFirst() {
                let word = try #require(reading.words(language))
                #expect(word != english, "\(reading) has no \(language) words")
                words.insert(word)
            }
            #expect(words.count == WorkerStrings.languages.count, "\(reading): \(words)")
        }
        // A count of blockers takes each language's plural; Japanese has one form.
        for language in WorkerStrings.languages {
            let one = BlockerAdvice.summary([.storageLow], language), two = BlockerAdvice.summary([.storageLow, .externalPowerRequired], language)
            #expect(one.contains("1") && two.contains("2") && one != two, "\(language): \(one) / \(two)")
            let shape = { (text: String) in text.replacingOccurrences(of: "1", with: "#").replacingOccurrences(of: "2", with: "#") }
            #expect((shape(one) == shape(two)) == (language == "ja"), "\(language): \(one) / \(two)")
        }
        #expect(AdmissionReading.taking(.unknown).words("ja") == "新しい作業を受け付け中 · 許可は不明")
    }
}

/// A contact received at ten seconds and read `age` later, the Studio last heard `controller` before it was sent.
private func aged(_ age: UInt64, controller: UInt64? = 0, lease: LeasePresentation = .available) -> NativeReadinessContact {
    contact(lease: lease, blockers: lease == .occupied ? [.capacityOccupied] : [], age: age, controller: controller)
}

// S-48: the menu bar's symbol and spoken label are one reading of the same local evidence as the open menu.
extension MenuStatusTests {
    private func preview(mode: DrainPhase?, work: ServiceWork? = nil, holds: [DrainHold]? = nil,
                         readiness: String = "connected") throws -> PreviewServiceTransport {
        let preview = PreviewServiceTransport(pairing: try PairingFixture.record(mode: "approved").snapshot, readiness: ServiceMenuFixture.readiness(readiness))
        preview.value.mode = mode; preview.value.work = work; preview.value.holds = holds; preview.value.recorded = true
        return preview
    }
    private func connect(_ preview: PreviewServiceTransport) async -> ServiceConnection {
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: .enabled), transport: preview)
        await connection.refresh()
        return connection
    }

    @Test func activeWorkIsBusyAndAPauseOrDrainIsSaidBesideIt() async throws {
        for (name, details) in [("work-transfer", [String]()), ("work-testing", []), ("work-resumed", []),
                                ("work-paused", ["New work paused"]),
                                ("work-draining", ["Stopping after current work", "Tests still running", "Simulator place not yet released"])] {
            let menu = try await ServiceMenuFixture.connection(name)
            let bar = MenuBarReading.of(menu)
            #expect(bar.status == .busy && bar.details == details, "\(name): \(bar)")
            #expect(bar.spoken("en") == (["Signalbox Worker — Busy"] + details).joined(separator: " · "))
            // Whatever the bar adds, the open menu says too.
            let said = try spoken(menu)
            for detail in details { #expect(said.contains(detail), "\(name) menu lacks \(detail): \(said)") }
            #expect(ServiceMenuFixture.record(name, menu).menuBarSpoken == bar.spoken("en"))
        }
        // An idle pause is Paused; a finished result alone is not Busy; a stopped service is unavailable.
        let idle = await connect(try preview(mode: .paused))
        #expect(MenuBarReading.of(idle) == .init(status: .paused, details: []) && MenuStatus.of(idle) == .cannotTakeWork)
        let result = try await ServiceMenuFixture.connection("work-result")
        #expect(MenuBarReading.of(result) == .init(status: .unavailable, details: ["Permission unknown"]), "\(MenuBarReading.of(result))")
        let stopped = await connect(try preview(mode: .stopped))
        #expect(MenuBarReading.of(stopped) == .init(status: .unavailable, details: ["Service stopped from this Mac"]))
        // Ready needs positive evidence: enabled execution, both ages, a current eligible observation.
        var enabled = aged(2_000_000_000); enabled.executionEnabled = true
        #expect(MenuBarReading.of(state: .eligible, session: session, contact: enabled).status == .ready)
        for var doubtful in [aged(2_000_000_000, controller: nil), aged(29_000_000_000, controller: 1_000_000_000)] {
            doubtful.executionEnabled = true
            let state = status(readiness: doubtful)
            #expect(state != .eligible && MenuBarReading.of(state: state, session: session, contact: doubtful).status == .unavailable, "\(state)")
        }
    }

    @Test func freshnessIsJudgedAgainstBothAgesAtTheCutoff() {
        let cutoff = MenuStatus.staleAfterNanoseconds
        // The observation's own age: just short of the cutoff is current, at and beyond it is not.
        #expect(MenuStatus.current(aged(cutoff - 1)) && status(readiness: aged(cutoff - 1)) == .eligible)
        for age in [cutoff, cutoff + 1] {
            #expect(!MenuStatus.current(aged(age)) && status(readiness: aged(age)) == .outOfContact, "\(age)")
        }
        // The Studio's age is the older one: a second before the report, the same instant makes it late.
        let studio: UInt64 = 1_000_000_000
        #expect(MenuStatus.current(aged(cutoff - studio - 1, controller: studio)))
        for age in [cutoff - studio, cutoff - studio + 1] {
            let late = aged(age, controller: studio)
            #expect(late.source.status == .current && !MenuStatus.current(late) && status(readiness: late) == .outOfContact, "\(age)")
            // The muted place says Last known with the older age, the Studio's.
            let place = SimulatorPlace.of(late)
            #expect(!place.current && place.age == age + studio && place.ageLine("en") == "Last known \((age + studio) / 1_000_000_000) s ago", "\(String(describing: place.ageLine("en")))")
        }
        #expect(SimulatorPlace.of(aged(cutoff - 1)).ageLine("en") == nil)
    }

    @Test func aMissingAgeOrLostContactIsNeverCurrentFreeOrReady() async throws {
        for (contact, state) in [(aged(2_000_000_000, controller: nil), MenuStatus.unconfirmed), (aged(65_000_000_000), .outOfContact),
                                 (aged(65_000_000_000, lease: .occupied), .outOfContact)] {
            var contact = contact; contact.executionEnabled = true
            #expect(status(readiness: contact) == state, "\(state)")
            let place = SimulatorPlace.of(contact)
            #expect(!place.current && place.ageLine("en")?.hasPrefix("Last known") == true && !PlaceTarget(place, reduced: false).confirmed)
            var accepting = session; accepting.mode = .accepting
            #expect(AdmissionReading.of(session: accepting, contact: contact) != .taking(.unknown))
            #expect(MenuBarReading.of(state: state, session: accepting, contact: contact).status == .unavailable)
        }
        #expect(MenuBarReading.of(state: .outOfContact, session: session, contact: aged(65_000_000_000)).details == ["Out of contact"])
        // The stale menu: the muted place, its age, and the bar saying the same status.
        let stale = try await ServiceMenuFixture.connection("connected-stale")
        let said = try spoken(stale)
        #expect(said.contains("Last known 35 s ago") && said.contains("Out of contact"), "\(said)")
        #expect(MenuBarReading.of(stale).spoken("en") == "Signalbox Worker — Unavailable · Out of contact")
        // Reconnection: a fresh report from the same source clears the stale wording.
        var receiver = NativeReadinessReceiver(source: source)
        let report = ReadinessReport(lease: .available, advice: .ready, blockers: [])
        func publication(_ sequence: UInt64, at time: UInt64) -> ReadinessPublication {
            .init(report: report, event: .init(source: source, generation: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, sequence: sequence,
                  receivedAtNanoseconds: time, kind: .full, values: ReadinessFixture.values()), controllerContactAgeNanoseconds: 0)
        }
        receiver.receive(publication(1, at: 10_000_000_000), at: 10_000_000_000)
        let old = receiver.contact(clock: FixedMonotonicClock(nanoseconds: 45_000_000_000))
        #expect(SimulatorPlace.of(old).ageLine("en") == "Last known 35 s ago")
        receiver.receive(publication(2, at: 45_000_000_000), at: 45_000_000_000)
        let again = receiver.contact(clock: FixedMonotonicClock(nanoseconds: 46_000_000_000))
        #expect(MenuStatus.current(again) && SimulatorPlace.of(again).ageLine("en") == nil && status(readiness: again) == .eligible)
    }

    @Test func aHoldExplainsAPendingStopAndNothingIsInvented() async throws {
        let evidence = try preview(mode: .draining, holds: [.evidencePending])
        let menu = await connect(evidence)
        var said = try spoken(menu)
        #expect(said.contains("Stopping after current work") && said.contains("Not stopped yet") && said.contains("Evidence not yet collected"), "\(said)")
        #expect(MenuBarReading.of(menu).details == ["Stopping after current work", "Evidence not yet collected"])
        // Clearing the hold removes it; a service that names no cause leaves it unspecified.
        for holds in [[DrainHold](), nil] {
            evidence.value.holds = holds
            await menu.refresh()
            said = try spoken(menu)
            #expect(!said.contains("Not stopped yet") && !said.contains("Evidence not yet collected") && said.contains("Stopping after current work"), "\(said)")
            #expect(MenuBarReading.of(menu).details == ["Stopping after current work"])
        }
        // No queue position, estimate or wait is ever said.
        for word in ["queue", "position", "estimate", "remaining", "minute"] {
            #expect(!said.contains { $0.lowercased().contains(word) }, "\(word): \(said)")
        }
    }

    @Test func theBarAndAgeWordingIsTranslatedWithPluralCounts() {
        let reading = MenuBarReading(status: .busy, details: ["New work paused"])
        var labels: Set<String> = []
        for language in WorkerStrings.languages {
            let label = reading.spoken(language)
            #expect(label.hasPrefix(WorkerStrings.text("Signalbox Worker", language)) && label.hasSuffix(WorkerStrings.text("New work paused", language)), "\(label)")
            labels.insert(label)
            let one = AttemptDetailView.count("Last known %lld s ago", 1, language), many = AttemptDetailView.count("Last known %lld s ago", 35, language)
            #expect(one.contains("1") && many.contains("35") && one != WorkerStrings.text("Last known %lld s ago", language), "\(language)")
            let shape = { (text: String) in text.replacingOccurrences(of: "35", with: "#").replacingOccurrences(of: "1", with: "#") }
            #expect((shape(one) == shape(many)) == (language == "ja"), "\(language): \(one) / \(many)")
        }
        #expect(labels.count == WorkerStrings.languages.count)
        #expect(AttemptDetailView.count("Last known %lld s ago", 35, "ja") == "最終確認は35秒前")
    }
}
