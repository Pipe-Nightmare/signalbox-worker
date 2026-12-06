import Foundation
import SignalboxCore

/// Process observation is explicit and disabled; Core supplies the other effect seams.
protocol WorkerProcessInspecting: Sendable { func inspect() throws -> ProcessIdentity }
struct DisabledProcessInspector: WorkerProcessInspecting {
    func inspect() throws -> ProcessIdentity { throw FixtureOnlyEffects.Disabled.fixtureOnly }
}
struct FixtureSession {
    let environment: FixtureEnvironment
    let process: any WorkerProcessInspecting
    func load(_ url: URL) -> WorkerState {
        WorkerState(transcript: environment.replayPresentation(url))
    }
    static func preview(clock: any MonotonicClock = FixedMonotonicClock(nanoseconds: 125),
                        reader: any FixtureReader = FileFixtureReader()) -> Self {
        let root = URL(fileURLWithPath: "/fixture-only-no-live-roots", isDirectory: true)
        return Self(environment: FixtureEnvironment(clock: clock,
            roots: FixtureRoots(fixtures: root, artifacts: root, evidence: root),
            processIdentity: ProcessIdentity(machineID: "fixture", bootID: "fixture", processID: 0, startNanoseconds: 0),
            transport: FixtureOnlyEffects(), executor: FixtureOnlyEffects(), reader: reader),
            process: DisabledProcessInspector())
    }
}

struct WorkerJob: Codable, Equatable {
    let repository: String?
    let title: String?
    let stageKey: String
    let knownLabel: String?
}
struct WorkerState {
    let transcript: PresentationTranscript
    var jobs: [WorkerJob] {
        transcript.projection.jobs.map { job in
            let repository: String?
            switch job.correlation {
            case .explicit(let run), .inferred(let run): repository = run.repository.key
            case .unknown: repository = nil
            }
            return WorkerJob(repository: repository, title: job.label.primaryItem?.title,
                stageKey: job.stageKey, knownLabel: job.label.knownLabel)
        }
    }
    var statusKey: String {
        guard transcript.issue == nil, !transcript.projection.sources.isEmpty,
              transcript.projection.sources.allSatisfy({ $0.status == .current || $0.status == .empty })
        else { return "Unknown" }
        return jobs.isEmpty ? "Idle" : "Fixture work"
    }
    func record(language: String) -> WorkerStateRecord {
        WorkerStateRecord(version: 1, mode: "fixture", pairing: "unpaired", executionEnabled: false,
            status: statusKey, jobs: jobs, accessibleTitles: jobs.map { $0.title ?? $0.knownLabel ?? WorkerStrings.text("Unknown", language) },
            language: language, transcript: transcript)
    }
}
struct WorkerStateRecord: Codable {
    let version: Int
    let mode: String
    let pairing: String
    let executionEnabled: Bool
    let status: String
    let jobs: [WorkerJob]
    let accessibleTitles: [String]
    let language: String
    let transcript: PresentationTranscript
}
