import SwiftUI
import AppKit
import SignalboxCore

// The first-look review set: every state the Worker's native views can show, each drawn from a labelled
// fixture or recorded replay. App-only: not in the helper. Nothing here is evidence of a real host, and
// nothing here records anyone's approval; that is a person's answer, kept in docs/REVIEW.md.

/// What a reviewer is looking for, in the order the set is read.
enum ReviewFamily: String, CaseIterable, Sendable {
    case idle, busy, paused, draining, stale, offline
    case setupFailure = "setup-failure"
    case failedAttempt = "failed-attempt"
    case longTitles = "long-titles"
    case storagePermission = "storage-permission"
    case pairing, finished
    var title: String {
        switch self {
        case .idle: "Idle"
        case .busy: "Busy"
        case .paused: "Paused"
        case .draining: "Draining and stopped"
        case .stale: "Stale"
        case .offline: "Offline or out of contact"
        case .setupFailure: "Setup failure"
        case .failedAttempt: "Failed or inconclusive attempt"
        case .longTitles: "Long titles"
        case .storagePermission: "Storage and permission"
        case .pairing: "Pairing"
        case .finished: "Finished work"
        }
    }
}

/// One registry of fixtures and the launcher argument that draws from it.
enum ReviewKind: String, CaseIterable, Sendable {
    case menu, service, place, settings, pairing, readiness, admission, artifact, execution, receipt, recovery, controls, drain
    var option: String { self == .menu ? "--fixture" : "--" + rawValue + "-fixture" }
    /// The argument naming an owned scratch directory, for the replays that write and remove files.
    var scratchOption: String? {
        switch self {
        case .artifact, .execution, .receipt, .recovery, .controls, .drain: "--" + rawValue + "-scratch"
        case .menu, .service, .place, .settings, .pairing, .readiness, .admission: nil
        }
    }
    var prefix: String { self == .menu ? "" : rawValue + "-" }
    /// Every fixture the registry holds. The review set has to show each of them once.
    var names: [String] {
        switch self {
        case .menu: ["active", "idle", "unknown", "long-title"]
        case .service: ServiceMenuFixture.names + ServiceMenuFixture.shortNames
        case .place: PlaceSample.allCases.map { String($0.rawValue) }
        case .settings: SettingsFixture.names + SettingsFixture.shortNames
        case .pairing: PairingFixture.modes
        case .readiness: ReadinessFixture.names
        case .admission: AdmissionFixture.names
        case .artifact: ArtifactPackageFixture.names
        case .execution: UnitExecutionFixture.names
        case .receipt: ReceiptFixture.names
        case .recovery: RecoveryFixture.names
        case .controls: ControlsFixture.names
        case .drain: DrainFixture.names
        }
    }
    /// The words drawn on the picture that say it is not a real Worker.
    var labelKey: String {
        switch self {
        case .menu, .service, .place, .settings, .readiness: "Fixture preview"
        case .pairing: "Fixture — no real peer approval"
        case .admission: "Fixture — recorded backend replay"
        case .artifact: "Fixture — synthetic package"
        case .execution: "Fixture — recorded invocation, no Xcode run"
        case .receipt: "Fixture — recorded invocation and stand-in Studio, no Xcode run or upload"
        case .recovery: "Fixture — recorded recovery, no process stopped and no Studio contacted"
        case .controls, .drain: "Fixture — recorded pause and drain, no service or process stopped"
        }
    }
}

/// One picture in the set: where it is drawn from and what a reviewer should find in it.
struct ReviewState: Equatable, Sendable {
    let family: ReviewFamily
    let kind: ReviewKind
    let fixture: String
    /// One plain sentence for the review index. It describes the picture; it does not judge it.
    let shows: String
    /// The file name the launcher's exports use, without appearance or extension.
    var stem: String { kind.prefix + fixture }
    func arguments(scratch: String) -> [String] {
        [kind.option, fixture] + (kind.scratchOption.map { [$0, scratch] } ?? [])
    }
}

enum InterfaceReview {
    /// Nobody has looked yet. Only a person's own answer, written into docs/REVIEW.md, changes that; no code does.
    static let acceptance = "pending"

    static let states: [ReviewState] = [
        .init(family: .idle, kind: .service, fixture: "connected", shows: "The real menu connected to a stand-in service, paired and eligible, with nothing running: the product's own idle, its one simulator place hollow and reading Free."),
        .init(family: .idle, kind: .service, fixture: "connected-ready", shows: "Ready icon with enabled execution simulated for the icon alone. The real menu remains eligible, its permission unknown."),
        .init(family: .idle, kind: .service, fixture: "connected-awaiting", shows: "A paired Mac taking new work before the Studio has sent job requirements: Connected — awaiting work in the text colour, the place hollow and reading Free, and one neutral line saying no new work starts until the requirements arrive. No warning, remedy or count."),
        .init(family: .idle, kind: .settings, fixture: "connected", shows: "The Settings window of a paired Mac, everyday choices first: its name, Paired controller and the Studio's short name; Allow work on battery; the service's state. Then Details: this Mac's key, the Studio's identifier and the service session, each with Copy, this Mac's architecture, macOS, Xcode, simulator runtime and free storage, and three folder paths with Copy, including a long evidence location. Unpair controller and Stop idle service end the window."),
        .init(family: .idle, kind: .service, fixture: "short-connected", shows: "The idle menu held to a 480-point display: it fits, so it keeps its own height with no gap and does not scroll."),
        .init(family: .idle, kind: .settings, fixture: "short-connected", shows: "The same Settings window on a display 480 points high: its top, Pairing, Work and Service, then Details running under the window's edge to scroll."),
        .init(family: .idle, kind: .settings, fixture: "short-connected-end", shows: "That short Settings window scrolled to its end: the folders, then Unpair controller and Stop idle service, the window's last actions, whole."),
        .init(family: .idle, kind: .menu, fixture: "idle", shows: "The fixture menu with no work: Idle and No fixture jobs, with contact and occupancy still unknown."),
        .init(family: .idle, kind: .readiness, fixture: "capabilities", shows: "Readiness with everything in order: a current observation, the Xcode and simulator runtime found, eligible, execution still disabled."),
        .init(family: .idle, kind: .admission, fixture: "unknown", shows: "Simulator admission with nothing reserved and nothing waiting."),
        .init(family: .busy, kind: .place, fixture: "0", shows: "Free to Held, fraction 0. The open lock and hollow place show Free before the job starts."),
        .init(family: .busy, kind: .place, fixture: "half", shows: "Acquiring halfway. Held with the job and a growing fill."),
        .init(family: .busy, kind: .place, fixture: "1", shows: "Free to Held, fraction 1. The closed lock and yellow place show Held with the job title."),
        .init(family: .busy, kind: .place, fixture: "release-0", shows: "Held to Free, fraction 0. The job still holds the place."),
        .init(family: .busy, kind: .place, fixture: "release-half", shows: "Releasing halfway. Free with a receding fill."),
        .init(family: .busy, kind: .place, fixture: "release-1", shows: "Held to Free, fraction 1. The place is hollow."),
        .init(family: .busy, kind: .place, fixture: "reduce-acquire", shows: "Reduce Motion halfway through acquisition. Already filled."),
        .init(family: .busy, kind: .place, fixture: "reduce-release", shows: "Reduce Motion halfway through release. Already hollow."),
        .init(family: .busy, kind: .service, fixture: "work-transfer", shows: "A labelled product arriving before tests begin."),
        .init(family: .busy, kind: .service, fixture: "work-testing", shows: "The same title during testing, with Pause new work and one Stop menu holding both stops."),
        .init(family: .busy, kind: .service, fixture: "short-work-testing", shows: "The testing menu held to a 480-point display: it fits, so it keeps its own height, with Pause new work, the Stop menu and the footer whole."),
        .init(family: .busy, kind: .service, fixture: "work-confirm-stop", shows: "Stop current work now asked from the Stop menu: the job, what happens to it, Cancel and Stop now. Pause new work stays. Nothing is sent yet."),
        .init(family: .busy, kind: .service, fixture: "short-work-confirm-stop", shows: "Stop current work now asked on a 480-point display: the job and the place at the top, the question running under the footer to scroll, and the footer with the Studio, Settings… and Quit menu still in view."),
        .init(family: .busy, kind: .service, fixture: "short-work-confirm-stop-end", shows: "The same short menu scrolled to its end: the job named, what happens to it, Cancel and Stop now whole above the footer."),
        .init(family: .busy, kind: .service, fixture: "work-stop-changed", shows: "The attempt was replaced while its stop waited for confirmation: the confirmation is withdrawn, nothing was stopped and the menu says so."),
        .init(family: .busy, kind: .service, fixture: "connected-busy", shows: "The real menu of a paired Mac whose one simulator is held: Working, and the place filled yellow with the job holding it, the largest thing in the menu."),
        .init(family: .busy, kind: .menu, fixture: "active", shows: "The fixture menu with one supplied job at the testing stage, its repository and title as supplied."),
        .init(family: .busy, kind: .controls, fixture: "working", shows: "Taking new work with a unit partition running: Pause new work, Stop service after current work and Stop current work are offered."),
        .init(family: .busy, kind: .admission, fixture: "competing", shows: "Two requests for the one simulator: the local job holds it and the controller's earlier reservation is released."),
        .init(family: .busy, kind: .admission, fixture: "cancelled", shows: "A local job holds the simulator and the controller's request was cancelled."),
        .init(family: .busy, kind: .artifact, fixture: "receiving", shows: "An artifact part-way through its transfer, with files and bytes received so far."),
        .init(family: .paused, kind: .service, fixture: "work-paused", shows: "The service acknowledged Pause. Testing continues and Resume is offered."),
        .init(family: .paused, kind: .service, fixture: "work-resumed", shows: "The service acknowledged Resume. Testing continues and Pause new work returns."),
        .init(family: .paused, kind: .service, fixture: "connected-paused", shows: "Paused icon with a simulated pause blocking new work on a free Mac."),
        .init(family: .paused, kind: .controls, fixture: "paused", shows: "New work paused while the running partition carries on: Resume, Stop service after current work and Stop current work are offered."),
        .init(family: .draining, kind: .service, fixture: "work-draining", shows: "The helper acknowledged a drain: what it still waits for, Undo stop and resume, and the Stop menu for the running test."),
        .init(family: .draining, kind: .service, fixture: "work-restarted", shows: "A new service lifetime refuses work until an explicit Resume."),
        .init(family: .draining, kind: .controls, fixture: "draining", shows: "Stopping after current work, with what it is still waiting for: Resume and Stop current work are offered."),
        .init(family: .draining, kind: .drain, fixture: "stop-held", shows: "A stop that cannot finish: the simulator place is not yet released, so the service stays up and says why."),
        .init(family: .draining, kind: .drain, fixture: "drain", shows: "The end of a drain: the failing attempt was collected and reported, then the service stopped."),
        .init(family: .draining, kind: .drain, fixture: "restart", shows: "A service started again after it was told to stop: it kept refusing work and stopped again."),
        .init(family: .stale, kind: .service, fixture: "connected-stale", shows: "The real menu of a paired Mac the Studio last heard from 35 seconds ago: Out of contact, and one line, Last heard 35 s ago, in the stale colour."),
        .init(family: .stale, kind: .readiness, fixture: "stale", shows: "No fresh observation for 35 seconds: one line, Last heard 35 s ago, in the stale colour, with the last-known work kept on screen."),
        .init(family: .offline, kind: .readiness, fixture: "unavailable", shows: "No observation for over a minute: one line, Last heard 65 s ago, in the stale colour, with the last-known work still kept."),
        .init(family: .offline, kind: .menu, fixture: "unknown", shows: "The fixture menu when its observation cannot be trusted: Unknown, never Idle."),
        .init(family: .offline, kind: .recovery, fixture: "disconnect", shows: "The Studio's authorisation ran out mid-run: the attempt is fenced, its receipt withheld and cleanup confirmed."),
        .init(family: .offline, kind: .receipt, fixture: "interrupted", shows: "The receipt could not be sent: the upload was interrupted and the evidence is kept on this Mac."),
        .init(family: .setupFailure, kind: .service, fixture: "not-installed", shows: "The real menu on a Mac with no service: Setup, then the three setup steps with the first current and its Install the service button, and no readiness, since nothing has been observed."),
        .init(family: .setupFailure, kind: .service, fixture: "unavailable", shows: "The real menu when the app cannot find its own service configuration."),
        .init(family: .setupFailure, kind: .service, fixture: "connected-no-identity", shows: "The real menu connected to a stand-in service on a Mac with no link identity yet: it opens on the name of this Mac and Setup, the first step ticked and the second current, its button making the identity."),
        .init(family: .setupFailure, kind: .service, fixture: "connected-unpaired", shows: "The real menu connected to a stand-in service on a Mac with its identity made and no Studio: the first two steps ticked and the third current, with the address fields and Request pairing."),
        .init(family: .setupFailure, kind: .service, fixture: "connected-lease-unknown", shows: "The real menu of a paired Mac whose simulator lease cannot be read: Can't take work, the place hatched and reading Unknown, never drawn as free, and the lease's remedy."),
        .init(family: .setupFailure, kind: .service, fixture: "connected-blocked", shows: "The real menu of a paired Mac with three blockers, drawn open: the power blocker leads with what would clear it and Allow work on battery, then 2 more issues opened on the other two, each with its sentence."),
        .init(family: .setupFailure, kind: .service, fixture: "connected-awaiting-blocked", shows: "The same Mac waiting for job requirements while on battery without permission to work on it: Can't take work, the power blocker leading with what would clear it and Allow work on battery, and 1 more issue for the missing requirements."),
        .init(family: .setupFailure, kind: .service, fixture: "short-connected-blocked-end", shows: "The tallest menu, three blockers drawn open, held to a 480-point display and scrolled to its end: the last blocker's sentence whole above the footer."),
        .init(family: .setupFailure, kind: .settings, fixture: "not-installed", shows: "The Settings window on a Mac with no service: Unpaired, the battery choice and this Mac's facts unknown, the service's own words, no session, no folder locations, and nothing to unpair or stop."),
        .init(family: .setupFailure, kind: .pairing, fixture: "error", shows: "This Mac has no link identity yet: Worker identity required, and the button that makes one."),
        .init(family: .setupFailure, kind: .readiness, fixture: "missing-runtime", shows: "The required simulator runtime is absent: Can't take work, Environment mismatch and what would clear it."),
        .init(family: .setupFailure, kind: .readiness, fixture: "power-loss", shows: "On battery without permission to work on it: Can't take work, then the reason leading with what would clear it."),
        .init(family: .setupFailure, kind: .readiness, fixture: "lease-unknown", shows: "The simulator lease cannot be read: Can't take work, with the reason and what would clear it, and occupancy unknown."),
        .init(family: .setupFailure, kind: .execution, fixture: "refused", shows: "An order for simulator UI tests is refused, because they are not enabled."),
        .init(family: .failedAttempt, kind: .service, fixture: "work-stopped", shows: "The interrupted attempt is inconclusive. The service still takes new work."),
        .init(family: .failedAttempt, kind: .execution, fixture: "failed", shows: "A unit partition finished with one failing test: Tests failed, one count line and the test named in full, with the exit code and files under Details."),
        .init(family: .failedAttempt, kind: .receipt, fixture: "failed", shows: "The same failure with its evidence receipt: the failed test named once, the evidence complete, the Studio holding the receipt and its word on the gate, and the files with their checksums under Details."),
        .init(family: .failedAttempt, kind: .execution, fixture: "inconclusive", shows: "A run that produced no tests: Unable to verify, with the checks not met."),
        .init(family: .failedAttempt, kind: .receipt, fixture: "zero-tests", shows: "A run with no tests and its receipt: Unable to verify."),
        .init(family: .failedAttempt, kind: .execution, fixture: "held", shows: "Tests ran but the simulator's shutdown was not confirmed: Unable to verify, the reservation still held."),
        .init(family: .failedAttempt, kind: .drain, fixture: "stop-current", shows: "Stop current work: the attempt is fenced as stopped on this Mac and inconclusive, its receipt withheld, and the Worker goes on taking work."),
        .init(family: .failedAttempt, kind: .recovery, fixture: "late-success", shows: "The Studio replaced the attempt before it finished: the late result leads with its fence and that it cannot count, and its passing tests are still counted once."),
        .init(family: .failedAttempt, kind: .recovery, fixture: "restart", shows: "The service restarted after a failing run: the kept receipt is sent again and a repeat order is refused."),
        .init(family: .failedAttempt, kind: .recovery, fixture: "restart-running", shows: "The service restarted while tests were running: capacity is quarantined and a new order refused."),
        .init(family: .failedAttempt, kind: .recovery, fixture: "quarantined", shows: "A test process would not stop: the fence and that the result cannot count come first, then one count line, the receipt withheld and cleanup not confirmed; capacity quarantined, the reservation held and a new order refused."),
        .init(family: .longTitles, kind: .menu, fixture: "long-title", shows: "A very long supplied title, shown in full on several lines."),
        .init(family: .storagePermission, kind: .service, fixture: "approval-required", shows: "The real menu while macOS still needs the person to allow the background service: Setup, the first step current and its Open Login Items button."),
        .init(family: .storagePermission, kind: .service, fixture: "connected-recovery-folder", shows: "A paired Mac whose service could not start recovery because the recovery record's folder is missing or not private: Service problem, Recovery could not start, the reason, and that no new work starts until the folder is this user's own and the service restarts. No button."),
        .init(family: .storagePermission, kind: .service, fixture: "connected-recovery-locked", shows: "The same when another copy of the service holds the recovery record: the reason, and to log out and back in or restart this Mac so one copy starts alone. No button."),
        .init(family: .storagePermission, kind: .service, fixture: "connected-recovery-unreadable", shows: "The same when the recovery record is there but cannot be read: the reason, and that it does not clear by itself, its owner can set it aside and start fresh at the cost of what it recorded, and the recovery guide says how. No button."),
        .init(family: .storagePermission, kind: .service, fixture: "connected-recovery-unknown", shows: "The same when the service gives a reason this menu does not know: Recovery could not start, that, and to restart the service. No button."),
        .init(family: .storagePermission, kind: .artifact, fixture: "corrupt", shows: "An artifact refused because its content does not match what was declared; nothing is cached."),
        .init(family: .storagePermission, kind: .artifact, fixture: "escape", shows: "An artifact refused because a link points outside the package; the refused path is named."),
        .init(family: .storagePermission, kind: .artifact, fixture: "toolchain", shows: "An artifact refused because it was built with a different Xcode."),
        .init(family: .pairing, kind: .service, fixture: "connected-pending", shows: "The real menu while a Studio asks to pair: the third step current, the code with the Studio's key and this Mac's key together, the two-minute line, Codes match — approve controller as the one prominent control, and Cancel pairing."),
        .init(family: .pairing, kind: .service, fixture: "connected-refused", shows: "The real menu after approving a request failed: Pairing failed under the third step, no code or keys from the refused request, and the address form with Request pairing to try again."),
        .init(family: .pairing, kind: .settings, fixture: "unpaired", shows: "The Settings window of a Mac with its identity made and no Studio: its name, Unpaired with no Studio named, the battery choice and the service, then its key fingerprint with Copy under Details, and Stop idle service with no Unpair controller."),
        .init(family: .pairing, kind: .pairing, fixture: "identity", shows: "This Mac's identity has just been made: its key fingerprint, and the Studio address fields."),
        .init(family: .pairing, kind: .pairing, fixture: "unpaired", shows: "Unpaired with an identity: Request pairing stays off until a Studio address is typed."),
        .init(family: .pairing, kind: .pairing, fixture: "pending", shows: "A controller has asked to pair: the code to compare on both Macs, the controller's key fingerprint, and approve or cancel."),
        .init(family: .pairing, kind: .pairing, fixture: "approved", shows: "Paired with a controller, with the Unpair button."),
        .init(family: .finished, kind: .artifact, fixture: "admitted", shows: "An artifact received, checked and admitted into the owned cache."),
        .init(family: .finished, kind: .execution, fixture: "passed", shows: "A unit partition finished and its tests passed; cleanup confirmed and the simulator released."),
        .init(family: .finished, kind: .receipt, fixture: "delivered", shows: "A passing attempt whose receipt the stand-in Studio holds; gate, landing and acceptance are still the Studio's to say."),
        .init(family: .finished, kind: .receipt, fixture: "repeated", shows: "The same receipt sent twice is held once."),
        .init(family: .finished, kind: .service, fixture: "work-result", shows: "A passing partition, with no gate verdict."),
        .init(family: .finished, kind: .drain, fixture: "pause", shows: "The end of a pause: paused, resumed, then stopped after current work, with the passing attempt and its receipt kept."),
    ]

    /// One line for each picture, tab-separated, for the shell exporter: file stem, family, family title, kind,
    /// launcher argument, fixture, scratch argument or "-", the label drawn on it, and what it shows.
    static func plan() -> String {
        states.map { state in
            [state.stem, state.family.rawValue, state.family.title, state.kind.rawValue, state.kind.option, state.fixture,
             state.kind.scratchOption ?? "-", state.kind.labelKey, state.shows].joined(separator: "\t") + "\n"
        }.joined()
    }
}

/// The system's answer about the background service, fixed for one preview. It registers and removes nothing.
@MainActor struct PreviewServiceRegistration: ServiceRegistering {
    let status: ServiceRegistration
    func register() throws { throw XPCServiceTransport.Failure.unavailable }
    func unregister() async throws { throw XPCServiceTransport.Failure.unavailable }
}
/// A stand-in for the service's answers over the local connection: one idle session, the fixture's pairing it is
/// given and the readiness it is given, the fixture's eligible one unless told otherwise. It never stops anything
/// and has no connection to close.
final class PreviewServiceTransport: ServiceTransport {
    static let folders = WorkerStorageLocations(
        cache: "/Volumes/Build/SignalboxWorker/cache",
        arena: "/Volumes/Build/SignalboxWorker/arena",
        evidence: "/Volumes/Verification/Shared engineering workspace/Local builds/Worker data/evidence/SignalboxWorker")
    static let session = ServiceSessionSnapshot(sessionID: UUID(uuidString: "00000000-0000-0000-0000-0000005E5510")!, processID: 0, activeWorkID: nil, stopping: false, storage: folders)
    let pairing: PairingSnapshot
    let publication: ReadinessPublication
    init(pairing: PairingSnapshot, readiness: ReadinessPublication = ReadinessFixture.publication("capabilities")) {
        self.pairing = pairing; self.publication = readiness
    }
    func readiness(action: String, payload: Data) async throws -> ReadinessPublication { publication }
    func pairing(action: String, payload: Data) async throws -> PairingSnapshot {
        guard action == "snapshot" else { throw XPCServiceTransport.Failure.unavailable }
        return pairing
    }
    var value = session
    private(set) var replies: [Reply] = []
    struct Reply: Codable, Equatable {
        let action: String
        let phase: DrainPhase
        let recorded: Bool
    }
    func snapshot() async throws -> ServiceSessionSnapshot { value }
    func localControl(_ action: String, expected: UUID?) async throws -> DrainStatus {
        guard expected == value.sessionID else { throw XPCServiceTransport.Failure.invalidReply }
        let phase: DrainPhase
        let target = WorkerControl.stopTarget(action)
        let name = target == nil ? action : WorkerControl.stopCurrentWork.rawValue
        switch (value.mode, name) {
        case (.accepting, "pause"): phase = .paused
        case (.paused, "resume"), (.draining, "resume"): phase = .accepting
        case (.accepting, "stopAfterCurrentWork"), (.paused, "stopAfterCurrentWork"):
            phase = value.activeAttempt == nil ? .stopped : .draining
        case (_, "stopCurrentWork"):
            guard let target, target == value.activeAttempt, let mode = value.mode else { throw XPCServiceTransport.Failure.invalidReply }
            phase = mode
            value.activeAttempt = nil
            value.work = ServiceWork(partition: target.partitionID, title: value.work?.title, stage: .result, verdict: .unableToVerify)
        default: throw XPCServiceTransport.Failure.unavailable
        }
        value.mode = phase
        value.holds = phase == .draining ? [.attemptRunning, .placeHeld] : []
        replies.append(.init(action: name, phase: phase, recorded: true))
        return DrainStatus(admission: phase == .paused ? .paused : phase == .accepting ? .accepting : .draining,
                           phase: phase, recorded: true, activeAttempt: value.activeAttempt, holds: value.holds ?? [])
    }
    func stopIfIdle() async throws -> Bool { false }
    func close() {}
}

/// Endpoints keep the S-26 contact. Mid-change the words already describe the new lease.
enum PlaceSample: String, CaseIterable, Sendable {
    case free = "0", acquiring = "half", held = "1"
    case releasingStart = "release-0", releasing = "release-half", released = "release-1"
    case reducedAcquire = "reduce-acquire", reducedRelease = "reduce-release"

    var acquiringLease: Bool {
        switch self {
        case .free, .acquiring, .held, .reducedAcquire: true
        default: false
        }
    }

    var progress: Double {
        switch self {
        case .free, .releasingStart: 0
        case .held, .released: 1
        default: 0.5
        }
    }

    var serviceFixture: String {
        (progress == 0 ? !acquiringLease : acquiringLease) ? "connected-busy" : "connected"
    }

    var fill: Double {
        func target(_ held: Bool) -> PlaceTarget {
            PlaceTarget(.init(lease: held ? .occupied : .available, title: nil, current: true),
                        reduced: self == .reducedAcquire || self == .reducedRelease)
        }
        let start = target(!acquiringLease)
        return target(acquiringLease).fill(from: start, painted: start.endpoint, progress: progress)
    }
}

/// The menu a person really opens, in the states its service can be in. The menu and its connection are the
/// product's own; only the system's registration and the service's answers are stand-ins.
enum ServiceMenuFixture {
    static let names = ["not-installed", "approval-required", "unavailable", "connected", "connected-no-identity", "connected-unpaired",
                        "connected-pending", "connected-refused", "connected-busy", "connected-lease-unknown", "connected-blocked", "connected-stale", "connected-ready", "connected-paused",
                        "connected-awaiting", "connected-awaiting-blocked",
                        "connected-recovery-folder", "connected-recovery-locked", "connected-recovery-unreadable", "connected-recovery-unknown",
                        "work-transfer", "work-testing", "work-paused", "work-resumed", "work-result", "work-draining", "work-restarted", "work-stopped",
                        "work-confirm-stop", "work-stop-changed"]
    struct Record: Codable {
        let fixture: String
        var label = "the real menu with stand-ins for the system's registration and the service's answers: nothing was registered, installed, connected or stopped"
        var executionEnabled = false
        var serviceRegistered = false
        let registration: ServiceRegistration
        let status: String
        /// The one status the menu opens on (S-18). `status` is the connection's own line, kept for the record.
        let menuStatus: MenuStatus
        var placeFraction: Double? = nil
        var placeSample: String? = nil
        var placeFill: Double? = nil
        var menuBarStatus: MenuBarStatus? = nil
        /// What VoiceOver says of the menu bar icon in English: the status and what the menu says beside it (S-48).
        var menuBarSpoken: String? = nil
        var replies: [PreviewServiceTransport.Reply] = []
        let session: ServiceSessionSnapshot?
        let pairing: PairingSnapshot
        let readiness: NativeReadinessContact?
    }
    static func registration(_ name: String) -> ServiceRegistration? {
        switch name {
        case "not-installed": .missing
        case "approval-required": .approvalRequired
        case "unavailable": .unavailable
        case "connected", "connected-no-identity", "connected-unpaired", "connected-pending", "connected-refused",
             "connected-busy", "connected-lease-unknown", "connected-blocked",
             "connected-stale", "connected-ready", "connected-paused", "connected-awaiting", "connected-awaiting-blocked",
             "connected-recovery-folder", "connected-recovery-locked", "connected-recovery-unreadable", "connected-recovery-unknown",
             "work-transfer", "work-testing", "work-paused", "work-resumed", "work-result", "work-draining", "work-restarted", "work-stopped",
             "work-confirm-stop", "work-stop-changed": .enabled
        default: nil
        }
    }
    /// The short-display review states (S-53): the idle and testing menus, which fit and keep their height, the stop
    /// confirmation at its top and at its end, and the tallest menu, three blockers drawn open, at its end. Each is its
    /// fixture at the review budget.
    static let shortNames = ["short-connected", "short-work-testing", "short-work-confirm-stop", "short-work-confirm-stop-end", "short-connected-blocked-end"]
    static func accepts(_ name: String) -> Bool { names.contains(name) || shortNames.contains(name) }
    /// The menu's own connection after it has asked once, exactly as the menu asks when it is opened.
    @MainActor static func connection(_ name: String) async throws -> ServiceConnection {
        let name = ShortDisplay.fixture(name).base
        guard let registration = registration(name) else { throw WorkerOptions.Invalid.arguments }
        var answer = try PairingFixture.record(mode: pairing(name)).snapshot
        // The service's answer when approving failed: its status says so, and the refused request is still in its store.
        if name == "connected-refused" { answer.status = "Pairing failed" }
        let preview = PreviewServiceTransport(pairing: answer, readiness: readiness(name))
        if name.hasPrefix("work-") {
            let stage: ServiceWork.Stage = name == "work-transfer" ? .transfer : name == "work-result" ? .result : .testing
            preview.value.work = ServiceWork(partition: "unit-a", title: busyWork, stage: stage,
                                             verdict: stage == .result ? .testsPassed : nil)
            if stage == .testing { preview.value.activeAttempt = UnitExecutionFixture.binding(partition: "unit-a").attempt }
            preview.value.mode = .accepting
            if name == "work-restarted" {
                preview.value.work = nil
                preview.value.activeAttempt = nil
                preview.value.mode = .draining
            }
            preview.value.recorded = true
        }
        // A linked service that says it takes new work, before the Studio has sent job requirements (S-54).
        if name.hasPrefix("connected-awaiting") { preview.value.mode = .accepting; preview.value.recorded = true }
        // A service whose recovery could not start (B-37): no authority, so it reports no mode, no attempt and no work,
        // only why. Its readiness is the eligible fixture's, as a service with no recovery still observes this Mac.
        if let problem = recoveryProblem(name) { preview.value.recoveryProblem = problem }
        let connection = ServiceConnection(registrar: PreviewServiceRegistration(status: registration), transport: preview)
        await connection.refresh()
        if name == "work-draining" { await connection.request(.stopAfterCurrentWork) }
        if name == "work-stopped" {
            await connection.request(.stopCurrentWork)
            await connection.refresh()
        }
        if name == "work-paused" || name == "work-resumed" { await connection.request(.pause) }
        if name == "work-resumed" { await connection.request(.resume) }
        // Asked from the Stop menu and not confirmed; for the changed state the service then reports a successor.
        if name == "work-confirm-stop" || name == "work-stop-changed" { connection.askToStopNow(shown: connection.session) }
        if name == "work-stop-changed" {
            preview.value.activeAttempt = UnitExecutionFixture.binding(generation: 2, partition: "unit-a").attempt
            await connection.refresh()
        }
        return connection
    }
    /// The pairing fixture the stand-in service answers with: paired; for the menu Greg reviewed on 2026-12-09, a Mac
    /// before its identity is made; a Mac with its identity and no Studio yet (S-19); or a Studio's request to pair,
    /// still to compare or since refused (S-50).
    static func pairing(_ name: String) -> String {
        switch name {
        case "connected-no-identity": "error"
        case "connected-unpaired": "unpaired"
        case "connected-pending", "connected-refused": "pending"
        default: "approved"
        }
    }
    /// The reason a recovery fixture's service gives, named by the fixture's last word.
    static func recoveryProblem(_ name: String) -> RecoveryProblem? {
        guard name.hasPrefix("connected-recovery-") else { return nil }
        return RecoveryProblem(rawValue: String(name.dropFirst("connected-recovery-".count)))
    }
    /// The job the busy menu's simulator is held by, as a service would report it (S-20). A supplied title, never translated.
    static let busyWork = "Supplied job — unit partition 1 of 2"
    /// The readiness the stand-in service answers with: eligible and free; for a paired Mac at work, the one simulator
    /// held by `busyWork`; or, as the lease-unknown readiness fixture, a lease that cannot be read (S-20).
    static func readiness(_ name: String) -> ReadinessPublication {
        switch name {
        case "connected-busy", "work-testing", "work-paused", "work-resumed", "work-draining", "work-confirm-stop", "work-stop-changed":
            let held = ReadinessCollector(host: FixtureHostReadinessObserver(value: ReadinessFixture.host()),
                leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 1, source: "authoritative-fixture")))
                .collect(policy: ReadinessFixture.policy, batteryAllowed: false)
            let base = ReadinessFixture.publication("capabilities")
            let values = SnapshotValues(resources: ["simulator": .init(identity: .init(machine: ReadinessFixture.source.machine, poolKind: "simulator",
                localResourceID: "fixture-held-slot"), jobKey: name == "connected-busy" ? busyWork : nil)])
            return .init(report: held, event: .init(source: base.event.source, generation: base.event.generation, sequence: base.event.sequence,
                observedAtNanoseconds: base.event.observedAtNanoseconds, receivedAtNanoseconds: base.event.receivedAtNanoseconds, kind: .full, values: values),
                controllerContactAgeNanoseconds: 0)
        case "connected-lease-unknown": return ReadinessFixture.publication("lease-unknown")
        case "connected-blocked":
            // The two blockers of the menu Greg reviewed on 2026-12-09, no environment from a Studio and no lease
            // observation, and this Mac on battery with battery work not allowed (S-21).
            let blocked = ReadinessCollector(host: FixtureHostReadinessObserver(value: ReadinessFixture.host(power: false)),
                leases: FixtureLeaseReadinessObserver(value: nil)).collect(policy: nil, batteryAllowed: false)
            let base = ReadinessFixture.publication("capabilities")
            return .init(report: blocked, event: base.event, controllerContactAgeNanoseconds: 0)
        case "connected-awaiting", "connected-awaiting-blocked":
            // No requirements from the Studio yet, so the collector can say only requirementsUnknown; the blocked one is
            // also on battery with battery work not allowed (S-54).
            let waiting = ReadinessCollector(host: FixtureHostReadinessObserver(value: ReadinessFixture.host(power: name == "connected-awaiting")),
                leases: FixtureLeaseReadinessObserver(value: .init(available: true, occupied: 0, source: "authoritative-fixture")))
                .collect(policy: nil, batteryAllowed: false)
            let base = ReadinessFixture.publication("capabilities")
            return .init(report: waiting, event: base.event, controllerContactAgeNanoseconds: 0)
        case "work-restarted":
            let base = ReadinessFixture.publication("capabilities")
            return .init(report: .init(lease: .available, advice: .blocked, blockers: [.draining]),
                         event: base.event, controllerContactAgeNanoseconds: 0)
        case "connected-paused":
            let base = ReadinessFixture.publication("capabilities")
            return .init(report: .init(lease: .available, advice: .blocked, blockers: [.paused]),
                         event: base.event, controllerContactAgeNanoseconds: 0)
        case "connected-stale":
            // The Studio last heard from 35 seconds ago, while this Mac's own observation is current: contact is
            // stale, and the menu names its age in one line (S-23). The connection reads its own observation's age
            // from its own clock, so the late side a fixture can fix is the Studio's.
            let base = ReadinessFixture.publication("capabilities")
            return .init(report: base.report, event: base.event, controllerContactAgeNanoseconds: staleContactNanoseconds)
        default: return ReadinessFixture.publication("capabilities")
        }
    }
    /// How long ago the stale menu's Studio was last heard from: past the 30 seconds that make contact stale, short
    /// of the 60 that make it unavailable, and the age of the stale readiness picture.
    static let staleContactNanoseconds: UInt64 = 35_000_000_000
    /// Whether a capture draws the blocker list open. Only the blocked menu is drawn open, to show what would clear
    /// each blocker; every other state draws the list as the menu starts it, closed (S-21).
    static func drawnOpen(_ name: String) -> Bool { name == "connected-blocked" }
    @MainActor static func record(_ name: String, _ connection: ServiceConnection) -> Record {
        Record(fixture: name, registration: connection.registration, status: connection.label, menuStatus: MenuStatus.of(connection),
               menuBarStatus: MenuBarStatus.of(connection, simulateEnabled: name == "connected-ready"),
               menuBarSpoken: MenuBarReading.of(connection, simulateEnabled: name == "connected-ready").spoken("en"),
               replies: connection.preview?.replies ?? [], session: connection.session,
               pairing: connection.pairing, readiness: connection.readiness)
    }
}
/// The Settings window (S-22) over the same stand-ins as the real menu: a paired Mac, one with no Studio yet, and one
/// with no service. Each is the menu's own connection after it has asked once, read by the window as the menu reads it.
enum SettingsFixture {
    static let names = ["connected", "unpaired", "not-installed"]
    /// The real-menu fixture whose connection the window reads.
    static func service(_ name: String) -> String? {
        switch name {
        case "connected": "connected"
        case "unpaired": "connected-unpaired"
        case "not-installed": "not-installed"
        default: nil
        }
    }
    /// The Settings window of a paired Mac at the review budget, at its top and at its end (S-53).
    static let shortNames = ["short-connected", "short-connected-end"]
    static func accepts(_ name: String) -> Bool { names.contains(name) || shortNames.contains(name) }
    @MainActor static func connection(_ name: String) async throws -> ServiceConnection {
        guard let service = service(ShortDisplay.fixture(name).base) else { throw WorkerOptions.Invalid.arguments }
        return try await ServiceMenuFixture.connection(service)
    }
    @MainActor static func record(_ name: String, _ connection: ServiceConnection) -> ServiceMenuFixture.Record {
        ServiceMenuFixture.Record(fixture: name, label: "the Settings window over the real menu's stand-ins for the system's registration and the service's answers: nothing was registered, installed, connected, copied or stopped",
                                  registration: connection.registration, status: connection.label, menuStatus: MenuStatus.of(connection),
                                  session: connection.session, pairing: connection.pairing, readiness: connection.readiness)
    }
}
@MainActor enum NativeServiceMenuCapture {
    static func png(connection: ServiceConnection, language: String, dark: Bool, blockersExpanded: Bool = false, simulateEnabled: Bool = false, sample: PlaceSample? = nil,
                    height: ShortDisplay = .unlimited, end: Bool = false) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(WorkerStrings.text("Fixture preview", language)).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                MenuBarReading.of(connection, simulateEnabled: simulateEnabled).icon(language).font(.system(size: 16))
            }.padding(.horizontal, 20).padding(.top, 20)
            // The fixture's own standing, outside the menu: the menu itself claims nothing about execution (S-47).
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised").font(.caption)
                .foregroundStyle(Palette.secondaryText.color).padding(.horizontal, 20).padding(.top, 4)
            if simulateEnabled {
                Text(WorkerStrings.text("Simulated execution enabled", language)).font(.caption).padding(.horizontal, 20)
            }
            WorkerServiceMenu(connection: connection, language: language, blockersExpanded: blockersExpanded)
                .environment(\.sampledPlaceFill, sample?.fill)
                // The whole menu unless a short-display state names the budget it is held to (S-53).
                .environment(\.shortDisplay, height).environment(\.scrolledToEnd, end)
        }.frame(width: MenuFooter.width, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view, width: MenuFooter.width)
    }
}

/// The Worker's own controls at one moment of a recorded pause or drain, taken from inside the same replay the
/// drain fixtures run. The finished replays only show how each one ended, which is never paused and rarely
/// draining, so these are the pictures of those two states.
enum ControlsFixture {
    static let names = ["working", "paused", "draining"]
    struct Moment: Codable, Equatable, Sendable {
        let fixture: String
        var label = "one moment of a recorded pause or drain with a stand-in lease, processes, service and Studio: nothing was stopped, run or sent"
        var executionEnabled = false
        var xcodeInvoked = false
        var processSignalled = false
        var serviceStopped = false
        /// The drain replay this moment is taken from, and the step it follows.
        let replay: String
        let step: String
        let status: DrainStatus
        /// The answer to a simulator request made in that step, and the reasons given with it.
        let answer: AdmissionState?
        let diagnostics: [String]
    }
    static func source(_ name: String) -> (replay: String, step: String)? {
        switch name {
        case "working": ("pause", "tests running")
        case "paused": ("pause", "another request arrives")
        case "draining": ("drain", "another request arrives")
        default: nil
        }
    }
    static func run(_ name: String, scratch: URL) throws -> Moment {
        guard let source = source(name) else { throw UnitExecutionFixture.Invalid.name }
        let seen = Seen()
        let replay = try DrainFixture.run(source.replay, scratch: scratch) { step, status in seen.note(step, status) }
        guard let status = seen.first(source.step), let step = replay.steps.first(where: { $0.name == source.step })
        else { throw UnitExecutionFixture.Invalid.setup }
        return Moment(fixture: name, replay: source.replay, step: source.step, status: status, answer: step.answer, diagnostics: step.diagnostics)
    }
    /// How pause and drain stood after each step, noted from inside the recorded run.
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [(step: String, status: DrainStatus)] = []
        func note(_ step: String, _ status: DrainStatus) { lock.lock(); kept.append((step, status)); lock.unlock() }
        func first(_ step: String) -> DrainStatus? { lock.lock(); defer { lock.unlock() }; return kept.first { $0.step == step }?.status }
    }
}
@MainActor enum NativeControlsCapture {
    static func png(moment: ControlsFixture.Moment, language: String, dark: Bool) throws -> Data {
        let view = VStack(alignment: .leading, spacing: 14) {
            Text(WorkerStrings.text("Fixture — recorded pause and drain, no service or process stopped", language)).font(.headline)
                .accessibilityAddTraits(.isHeader).fixedSize(horizontal: false, vertical: true)
            WorkerControlsView(status: moment.status, language: language)
            Label(WorkerStrings.text("Execution disabled", language), systemImage: "hand.raised")
        }.padding(20).frame(width: 440, alignment: .leading)
            .foregroundStyle(Palette.text.color).background(Palette.surface.color)
            .environment(\.locale, Locale(identifier: language))
            .environment(\.colorScheme, dark ? .dark : .light)
        return try NativePairingCapture.render(view)
    }
}
