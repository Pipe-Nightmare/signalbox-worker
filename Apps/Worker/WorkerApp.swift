import AppKit
import SwiftUI
import SignalboxCore

struct WorkerOptions: Equatable {
    enum Invalid: Error { case arguments }
    var fixture = "unknown"
    var language = "en"
    var dark = false
    var readinessLocal = false
    var readinessToolRoot: String?
    var readinessFixture: String?
    var pairingFixture: String?
    var admissionFixture: String?
    var artifactFixture: String?
    var artifactScratch: String?
    var executionFixture: String?
    var executionScratch: String?
    var receiptFixture: String?
    var receiptScratch: String?
    var recoveryFixture: String?
    var recoveryScratch: String?
    var drainFixture: String?
    var drainScratch: String?
    var controlsFixture: String?
    var controlsScratch: String?
    var serviceFixture: String?
    var placeSample: PlaceSample?
    var settingsFixture: String?
    var reviewPlan = false
    var capture: String?
    var stateOutput: String?
    static func parse(_ arguments: [String]) throws -> Self {
        var result = Self(); var index = 0
        while index < arguments.count {
            guard index + 1 < arguments.count else { throw Invalid.arguments }
            let value = arguments[index + 1]
            switch arguments[index] {
            case "--readiness-tool-root": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.readinessToolRoot = value
            case "--readiness-observation": guard value == "local" else { throw Invalid.arguments }; result.readinessLocal = true
            case "--readiness-fixture": guard ReadinessFixture.names.contains(value) else { throw Invalid.arguments }; result.readinessFixture = value
            case "--admission-fixture": guard AdmissionFixture.names.contains(value) else { throw Invalid.arguments }; result.admissionFixture = value
            case "--artifact-fixture": guard ArtifactPackageFixture.names.contains(value) else { throw Invalid.arguments }; result.artifactFixture = value
            case "--artifact-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.artifactScratch = value
            case "--execution-fixture": guard UnitExecutionFixture.names.contains(value) else { throw Invalid.arguments }; result.executionFixture = value
            case "--execution-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.executionScratch = value
            case "--receipt-fixture": guard ReceiptFixture.names.contains(value) else { throw Invalid.arguments }; result.receiptFixture = value
            case "--receipt-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.receiptScratch = value
            case "--recovery-fixture": guard RecoveryFixture.names.contains(value) else { throw Invalid.arguments }; result.recoveryFixture = value
            case "--recovery-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.recoveryScratch = value
            case "--drain-fixture": guard DrainFixture.names.contains(value) else { throw Invalid.arguments }; result.drainFixture = value
            case "--drain-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.drainScratch = value
            case "--controls-fixture": guard ControlsFixture.names.contains(value) else { throw Invalid.arguments }; result.controlsFixture = value
            case "--controls-scratch": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.controlsScratch = value
            case "--place-fixture":
                guard result.placeSample == nil, let sample = PlaceSample(rawValue: value) else {
                    throw Invalid.arguments
                }
                result.placeSample = sample
            case "--service-fixture": guard ServiceMenuFixture.accepts(value) else { throw Invalid.arguments }; result.serviceFixture = value
            case "--settings-fixture": guard SettingsFixture.accepts(value) else { throw Invalid.arguments }; result.settingsFixture = value
            case "--review-plan": guard value == "tsv" else { throw Invalid.arguments }; result.reviewPlan = true
            case "--pairing-fixture": guard PairingFixture.modes.contains(value) else { throw Invalid.arguments }; result.pairingFixture = value
            case "--fixture": guard ReviewKind.menu.names.contains(value) else { throw Invalid.arguments }; result.fixture = value
            case "--language": guard WorkerStrings.languages.contains(value) else { throw Invalid.arguments }; result.language = value
            case "--appearance": guard ["light", "dark"].contains(value) else { throw Invalid.arguments }; result.dark = value == "dark"
            case "--capture": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.capture = value
            case "--state": guard value.hasPrefix("/") else { throw Invalid.arguments }; result.stateOutput = value
            default: throw Invalid.arguments
            }
            index += 2
        }
        if let sample = result.placeSample {
            // Only an isolated export may select a frame. Never override another source of readiness.
            let allowed = ["--place-fixture", "--capture", "--state", "--language", "--appearance"]
            guard result.capture != nil,
                  stride(from: 0, to: arguments.count, by: 2).allSatisfy({ allowed.contains(arguments[$0]) })
            else { throw Invalid.arguments }
            result.serviceFixture = sample.serviceFixture
        }
        guard result.readinessToolRoot == nil || result.readinessLocal else { throw Invalid.arguments }
        guard result.capture != nil || result.stateOutput == nil else { throw Invalid.arguments }
        guard (result.artifactFixture == nil) == (result.artifactScratch == nil) else { throw Invalid.arguments }
        guard (result.executionFixture == nil) == (result.executionScratch == nil) else { throw Invalid.arguments }
        guard (result.receiptFixture == nil) == (result.receiptScratch == nil) else { throw Invalid.arguments }
        guard (result.recoveryFixture == nil) == (result.recoveryScratch == nil) else { throw Invalid.arguments }
        guard (result.drainFixture == nil) == (result.drainScratch == nil) else { throw Invalid.arguments }
        guard (result.controlsFixture == nil) == (result.controlsScratch == nil) else { throw Invalid.arguments }
        guard !result.reviewPlan || result.capture == nil else { throw Invalid.arguments }
        return result
    }
    func state() -> WorkerState {
        let url = Bundle.main.url(forResource: fixture, withExtension: "json") ?? URL(fileURLWithPath: "/fixture-not-found")
        return FixtureSession.preview().load(url)
    }
    /// What this Mac reports about itself now, from the real read-only observers. They run child
    /// processes that take a second on a quiet host and many on a busy one, so this is deliberately
    /// not on the main actor: a caller that shares the main thread observes elsewhere and hands the
    /// result to `export(local:)`.
    func localContact(host: any HostReadinessObserving = NativeHostReadinessObserver(), leases: (any LeaseReadinessObserving)? = nil) -> NativeReadinessContact {
        var lease: LeaseReadiness?
        let root = readinessToolRoot.map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let report = ReadinessCollector(host: host, leases: leases ?? AuthoritativeLeaseObserver(root: root)).collect(policy: nil, batteryAllowed: UserDefaults.standard.bool(forKey: "com.signalbox.worker.allow-battery"), leaseObserved: { lease = $0 })
        let source = SourceIdentity(machine: .init(installationID: UUID()), localSourceID: "local-read-only-observation")
        var receiver = NativeReadinessReceiver(source: source)
        receiver.receive(.init(report: report, event: .init(source: source, generation: UUID(), sequence: 1, receivedAtNanoseconds: 0, kind: .full), leaseObservation: lease), at: 0)
        return receiver.contact(clock: FixedMonotonicClock(nanoseconds: 0))
    }
    /// Only the render needs the main actor. The export process has nothing else on its main
    /// thread, so it observes in place; anything else passes an observation it made off it.
    @MainActor func export(local observed: NativeReadinessContact? = nil) throws {
        guard let capture else { return }
        // The menu's own connection has to settle first; only `exportAll` can wait for it. Settings reads the same one.
        guard serviceFixture == nil, settingsFixture == nil else { throw Invalid.arguments }
        if let name = controlsFixture, let controlsScratch {
            let moment = try ControlsFixture.run(name, scratch: URL(fileURLWithPath: controlsScratch))
            try NativeControlsCapture.png(moment: moment, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(moment).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if readinessLocal {
            let contact = observed ?? localContact()
            try NativeReadinessCapture.png(contact: contact, language: language, dark: dark, fixture: false).write(to: URL(fileURLWithPath: capture))
            if let stateOutput { try JSONEncoder().encode(contact).write(to: URL(fileURLWithPath: stateOutput)) }
            return
        }
        if let name = readinessFixture {
            let contact = ReadinessFixture.contact(name)
            try NativeReadinessCapture.png(contact: contact, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput { try JSONEncoder().encode(contact).write(to: URL(fileURLWithPath: stateOutput)) }
            return
        }
        if let name = admissionFixture {
            let replay = try AdmissionFixture.replay(name)
            try NativeAdmissionCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let name = artifactFixture, let artifactScratch {
            let replay = try ArtifactPackageFixture.run(name, scratch: URL(fileURLWithPath: artifactScratch))
            try NativeArtifactCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let name = executionFixture, let executionScratch {
            let replay = try UnitExecutionFixture.run(name, scratch: URL(fileURLWithPath: executionScratch))
            try NativeExecutionCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let name = receiptFixture, let receiptScratch {
            let replay = try ReceiptFixture.run(name, scratch: URL(fileURLWithPath: receiptScratch))
            try NativeReceiptCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let name = recoveryFixture, let recoveryScratch {
            let replay = try RecoveryFixture.run(name, scratch: URL(fileURLWithPath: recoveryScratch))
            try NativeRecoveryCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let name = drainFixture, let drainScratch {
            let replay = try DrainFixture.run(name, scratch: URL(fileURLWithPath: drainScratch))
            try NativeDrainCapture.png(replay: replay, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(replay).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        if let mode = pairingFixture {
            let record = try PairingFixture.record(mode: mode)
            try NativePairingCapture.png(snapshot: record.snapshot, language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(record).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        try NativeWorkerCapture.png(state: state(), language: language, dark: dark).write(to: URL(fileURLWithPath: capture))
        if let stateOutput {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state().record(language: language)).write(to: URL(fileURLWithPath: stateOutput))
        }
    }
    /// Every export, including the one that waits for the real menu's connection to read its stand-ins.
    @MainActor func exportAll() async throws {
        if let capture, let name = settingsFixture {
            let connection = try await SettingsFixture.connection(name)
            let short = ShortDisplay.fixture(name)
            try NativeSettingsCapture.png(connection: connection, language: language, dark: dark, height: short.height, end: short.end).write(to: URL(fileURLWithPath: capture))
            if let stateOutput {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(SettingsFixture.record(name, connection)).write(to: URL(fileURLWithPath: stateOutput))
            }
            return
        }
        guard let capture, let name = serviceFixture else { try export(); return }
        let connection = try await ServiceMenuFixture.connection(name)
        // A short-display review state draws its fixture held to the review budget (S-53).
        let short = ShortDisplay.fixture(name)
        try NativeServiceMenuCapture.png(connection: connection, language: language, dark: dark, blockersExpanded: ServiceMenuFixture.drawnOpen(short.base),
                                         simulateEnabled: short.base == "connected-ready", sample: placeSample, height: short.height, end: short.end)
            .write(to: URL(fileURLWithPath: capture))
        if let stateOutput {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            var record = ServiceMenuFixture.record(name, connection)
            record.placeFraction = placeSample?.progress
            record.placeSample = placeSample?.rawValue
            record.placeFill = placeSample?.fill
            try encoder.encode(record).write(to: URL(fileURLWithPath: stateOutput))
        }
    }
}
@main struct SignalboxWorkerApp: App {
    private let options: WorkerOptions
    private let fixtureMode: Bool
    @StateObject private var service: ServiceConnection
    init() {
        let connection = ServiceConnection()
        _service = StateObject(wrappedValue: connection)
        let args = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? Array(CommandLine.arguments.dropFirst()) : []
        fixtureMode = args.contains("--readiness-observation") || args.contains("--readiness-fixture") || args.contains("--admission-fixture") || args.contains("--artifact-fixture") || args.contains("--execution-fixture") || args.contains("--receipt-fixture") || args.contains("--recovery-fixture") || args.contains("--drain-fixture") || args.contains("--controls-fixture") || args.contains("--service-fixture") || args.contains("--settings-fixture") || args.contains("--pairing-fixture") || args.contains("--fixture") || args.contains("--capture") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        if args.first == "--enrolment-fixture" {
            // Disposable records only: every place and identity comes from the given file, never this Mac's
            // enrolment, and no service is registered or contacted (S-44 demonstration).
            guard args.count == 3, let spec = try? EnrolmentFixture.read(URL(fileURLWithPath: args[1])),
                  let data = try? JSONEncoder().encode(spec.perform(args[2])) else { exit(2) }
            FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
            exit(0)
        }
        if args.first == "--service" {
            guard let command = try? ServiceCommandOptions.parse(args) else { exit(2) }
            options = WorkerOptions()
            Task { @MainActor in
                let connection = ServiceConnection()
                var enrolment: EnrolmentReport?
                var permission: PermissionReport?
                switch command.action {
                case "install": await connection.install()
                case "stop": await connection.stop()
                case "enrolment": enrolment = await connection.enrol("status")
                case "enrol", "renew": enrolment = await connection.enrol(command.action)
                case "permission": permission = await connection.permit("status")
                case "revoke": permission = await connection.permit("revoke")
                case "permit":
                    // The owner names the request; the service checks it and writes its own private record.
                    guard let file = command.file, let request = ServiceCommandOptions.request(file) else { exit(2) }
                    permission = await connection.permit("permit", payload: request)
                default: await connection.refresh()
                }
                if enrolment != nil || permission != nil { await connection.refresh() }
                let record = ServiceCommandRecord(registration: connection.registration, label: connection.label, session: connection.session,
                                                  enrolment: enrolment, permission: permission)
                if command.action == "capture" {
                    let view = WorkerServiceMenu(connection: connection, language: command.language)
                        .environment(\.locale, Locale(identifier: command.language))
                        .environment(\.colorScheme, command.dark ? .dark : .light)
                    guard let data = try? NativePairingCapture.render(view, width: MenuFooter.width) else { exit(1) }
                    FileHandle.standardOutput.write(data)
                } else if let data = try? JSONEncoder().encode(record) {
                    FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
                }
                let enrolled = enrolment.map { $0.refusal == nil && $0.standing == .enrolled } ?? false
                let permitted = permission.map { $0.refusal == nil } ?? false
                let success = connection.issue == nil && (["status", "capture"].contains(command.action) || (command.action == "stop" ? connection.registration == .missing
                    : ["enrolment", "enrol", "renew"].contains(command.action) ? enrolled
                    : ["permission", "permit", "revoke"].contains(command.action) ? permitted : connection.session != nil))
                connection.disconnect(); exit(success ? 0 : 2)
            }
            return
        }
        do { options = try WorkerOptions.parse(args) }
        catch { fputs("Invalid fixture arguments\n", stderr); exit(2) }
        if options.reviewPlan { print(InterfaceReview.plan(), terminator: ""); exit(0) }
        if options.capture != nil {
            if options.serviceFixture != nil || options.settingsFixture != nil {
                let chosen = options
                Task { @MainActor in
                    do { try await chosen.exportAll(); exit(0) }
                    catch { fputs("Native export failed: \(error)\n", stderr); exit(1) }
                }
                return
            }
            do { try options.export(); exit(0) }
            catch { fputs("Native export failed: \(error)\n", stderr); exit(1) }
        }
        // Poll once for the lifetime of the menu bar item, even while the popover is closed.
        if !fixtureMode {
            Task { @MainActor in
                while !Task.isCancelled {
                    await connection.refresh()
                    try await Task.sleep(for: .seconds(5))
                }
            }
        }
    }
    var body: some Scene {
        MenuBarExtra {
            // Each menu ends in its own footer (S-24), with Quit menu in it, so the scene adds no row of its own.
            if fixtureMode { WorkerMenu(state: options.state(), language: options.language) }
            else { WorkerServiceMenu(connection: service, language: options.language) }
        } label: {
            // One of four symbols, spoken with what the open menu says beside it (S-48).
            MenuBarReading.of(service).icon(options.language)
        }.menuBarExtraStyle(.window)
        // This Mac's details (S-22), opened from the menu's Settings…. It reads the menu's own connection, so it opens
        // no other connection and asks the service nothing on a timer of its own.
        Settings {
            WorkerSettingsView(connection: service, language: options.language)
        }
    }
}

/// The owner setup against disposable places and identities named in a file (S-44). Fixture only.
struct EnrolmentFixture: Codable {
    let directory: String, toolRoot: String, leaseRoot: String, policy: String
    let hardware: String, installation: UUID, executable: String
    struct Record: Codable {
        var label = "Fixture — disposable owner records, not this Mac's enrolment"
        let action: String
        let report: EnrolmentReport
    }
    static func read(_ url: URL) throws -> Self { try JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) }
    func perform(_ action: String) -> Record {
        let owner = OwnerEnrolment(places: .init(directory: URL(fileURLWithPath: directory), toolRoot: URL(fileURLWithPath: toolRoot),
                                                 leaseRoot: URL(fileURLWithPath: leaseRoot), policy: URL(fileURLWithPath: policy)),
                                   host: .init(hardware: hardware, user: getuid(), installation: installation,
                                               executable: URL(fileURLWithPath: executable)))
        return .init(action: action, report: OwnerEnrolment.perform(action, busy: false, enrolment: { owner }))
    }
}

struct ServiceCommandRecord: Codable {
    let registration: ServiceRegistration
    let label: String
    let session: ServiceSessionSnapshot?
    var enrolment: EnrolmentReport? = nil
    var permission: PermissionReport? = nil
}

struct ServiceCommandOptions: Equatable {
    let action: String
    var language = "en"
    var dark = false
    /// The owner's permission request, for `permit` only.
    var file: String? = nil
    static func parse(_ arguments: [String]) throws -> Self {
        guard arguments.first == "--service", arguments.count >= 2 else { throw WorkerOptions.Invalid.arguments }
        let action = arguments[1]
        if ["status", "install", "probe", "stop", "enrolment", "enrol", "renew", "permission", "revoke"].contains(action),
           arguments.count == 2 { return Self(action: action) }
        if action == "permit", arguments.count == 3, arguments[2].hasPrefix("/") { return Self(action: action, file: arguments[2]) }
        guard action == "capture", arguments.count == 4,
              WorkerStrings.languages.contains(arguments[2]), ["light", "dark"].contains(arguments[3]) else { throw WorkerOptions.Invalid.arguments }
        return Self(action: action, language: arguments[2], dark: arguments[3] == "dark")
    }
    /// An owner's request file: a regular file no larger than the contract allows. Its content is checked by the service.
    static func request(_ path: String) -> Data? {
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) <= UnitPermission.byteLimit else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }
}
