import Foundation
import CryptoKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

// The pinned adapter child, without the adapter. Every child here is `/bin/sh` standing in for it: it keeps
// each line the Worker writes and answers with the next prepared line. No Python, no engine, no Xcode, no
// simulator and no file of the tooling checkout is touched. The dialogues are the adapter's own recorded ones.

private final class ExecutorResourceBundle: NSObject {}
private typealias Fixture = UnitExecutionFixture
private typealias Launch = UnitExecutorChild.Launch

private func json(_ data: Data) throws -> NSDictionary { try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary) }
private func bytes(_ object: Any) throws -> Data { try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]) }
private func decoded<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T { try JSONDecoder().decode(T.self, from: bytes(try #require(value))) }
private func line(_ members: [String: Any]) throws -> Data {
    try bytes(members.merging(["api": UnitExecutorPin.contract]) { first, _ in first })
}
private func failure(_ body: () throws -> UnitRunRecord) -> UnitAdapterFailure? {
    do { _ = try body(); return nil } catch { return error as? UnitAdapterFailure }
}
/// How long a test waits for a stand-in to do what it is expected to do. A child can go unscheduled for seconds on
/// a heavily loaded Mac, so a wait that should succeed is generous: it ends as soon as the stand-in answers and
/// runs out only when something is really wrong. A wait whose running out is what a test checks stays short
/// (B-11, D-09).
private let patience: TimeInterval = 60
private func appears(_ url: URL, within seconds: TimeInterval = patience) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !FileManager.default.fileExists(atPath: url.path), Date() < deadline { usleep(10_000) }
    return FileManager.default.fileExists(atPath: url.path)
}
private final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var value = 0
    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    @discardableResult func add() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}

/// The adapter's recorded dialogues, copied byte for byte from claude-config
/// `scripts/PreparedArtifacts/Tests/PreparedArtifactsTests/Fixtures/unit-executor-v3` at the pinned revision.
private enum Recorded {
    static let digests = [
        "denied": "2ab836d00e2ce5c28d7f24c04a50702716b7011210302c47a094be26607d6b94",
        "failed": "1981d0a467709d980704337d5cdb2296a2ddf74e612349cd5ec55bec68b03840",
        "foreign": "78dc44a860a1ee1047d664ac950af715abf2cc13b1828152a64710a81df8b5a2",
        "interrupted": "59247b0be0fdff862e52a727696839052e4152839876c3a2290a6b104db67524",
        "passed": "139cb77f9007af0144fc4aa88bbcd0220e8c35330afc317c630ee9e92252800e",
        "refused": "b8a6a701409fb5489c7bc1c76bde30f05133401cc9d2088a6795334eec06c338",
        "remote": "12b5f7b034487a56ca7c359be4f50fe07528dfcdc582087213ac021608af4ffa",
    ]
    struct Dialogue {
        /// Owner and adapter lines in turn, owner first.
        var owner: [NSDictionary] = []
        var adapter: [NSDictionary] = []
    }
    static func dialogue(_ name: String) throws -> Dialogue {
        let url = try #require(Bundle(for: ExecutorResourceBundle.self).url(forResource: "unit-executor-v3-" + name, withExtension: "jsonl"))
        let data = try Data(contentsOf: url)
        #expect(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == digests[name])
        var dialogue = Dialogue()
        for (index, text) in data.split(separator: 10).enumerated() {
            let entry = try json(Data(text))
            let said = try #require(entry["line"] as? NSDictionary)
            // Strict turns: the owner speaks first and every line is answered by one line.
            #expect(entry["from"] as? String == (index % 2 == 0 ? "owner" : "adapter"))
            if index % 2 == 0 { dialogue.owner.append(said) } else { dialogue.adapter.append(said) }
        }
        #expect(dialogue.owner.count == dialogue.adapter.count && !dialogue.owner.isEmpty)
        return dialogue
    }
}

/// `/bin/sh` in the adapter's place. Reply N is written, exactly as prepared, after owner line N is kept.
private final class StandIn: @unchecked Sendable {
    let directory: URL
    private var replies = 0
    /// With `reply-N` missing the stand-in leaves with the adapter's own "dialogue broken" code.
    static let recordedLeader: UnitExecutorChild.LeaderCheck = { leader, _, _ in leader == Fixture.recordedProcess }
    static let script = """
        n=0
        while IFS= read -r line; do
          printf '%s\\n' "$line" > "$D/owner-$n"
          [ -e "$D/reply-$n" ] || exit 4
          /bin/cat "$D/reply-$n"
          n=$((n+1))
        done
        : > "$D/input-closed"
        exit 0
        """
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-unit-executor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    deinit { Self.remove(directory) }
    /// Removes the folder until nothing is left. The shell can still be writing its last marker when the
    /// stand-in is released, and a file made after the folder was emptied but before it was removed would
    /// otherwise stay behind (H-01). Once the folder itself is gone nothing can write there again: a
    /// redirect makes no folder, and the name is never reused.
    static func remove(_ directory: URL, within limit: TimeInterval = patience) {
        let deadline = Date().addingTimeInterval(limit)
        repeat { try? FileManager.default.removeItem(at: directory) }
        while FileManager.default.fileExists(atPath: directory.path) && Date() < deadline
    }
    func file(_ name: String) -> URL { directory.appendingPathComponent(name) }
    /// The next reply, as raw bytes: a test decides whether it ends in a newline.
    func reply(raw: Data) throws { try raw.write(to: file("reply-" + String(replies))); replies += 1 }
    func reply(_ members: [String: Any]) throws { try reply(raw: line(members) + Data([10])) }
    func reply(recorded: NSDictionary) throws { try reply(raw: bytes(recorded) + Data([10])) }
    func owner(_ index: Int) throws -> NSDictionary { try json(Data(contentsOf: file("owner-" + String(index)))) }
    var kept: Int { ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).filter { $0.hasPrefix("owner-") }.count }
    func launch(_ script: String = StandIn.script, extra: [String: String] = [:]) -> Launch {
        Launch(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
               environment: ["PATH": "/usr/bin:/bin", "D": directory.path].merging(extra) { first, _ in first })
    }
    /// A child over this stand-in, counting how many times a process was asked for.
    func child(_ starts: Counter = Counter(), script: String = StandIn.script, timeout: TimeInterval = patience) -> UnitExecutorChild {
        let started = launch(script)
        return UnitExecutorChild(open: { starts.add(); return started }, timeout: timeout, exitGrace: patience, checkLeader: StandIn.recordedLeader)
    }
}

/// An owner that answers from what a test gave it and remembers what it was asked.
private final class ScriptedOwner: UnitRunOwner {
    struct Refused: Error {}
    var authorization: UnitRunAuthorization?
    var claim: Data?
    var cleanup: Bool?
    private(set) var asked: [String] = []
    private(set) var bindings: [AdmissionBinding] = []
    func currentExecution(for binding: AdmissionBinding) throws -> UnitRunAuthorization {
        asked.append("currentExecution"); bindings.append(binding)
        guard let authorization else { throw Refused() }
        return authorization
    }
    func currentAdmission(for binding: AdmissionBinding) throws -> Data {
        asked.append("currentAdmission"); bindings.append(binding)
        guard let claim else { throw Refused() }
        return claim
    }
    var recorded = true
    func recordProcess(_ process: OwnedProcessRecord, for binding: AdmissionBinding) -> Bool {
        asked.append("recordProcess"); bindings.append(binding)
        return recorded
    }
    func finishExecution(for binding: AdmissionBinding, processExited: Bool) throws -> Bool {
        asked.append("finishExecution(" + String(processExited) + ")"); bindings.append(binding)
        guard let cleanup else { throw Refused() }
        return cleanup
    }
}

/// What a recorded dialogue's owner was given to say, rebuilt as the seam's own values.
private struct Scene {
    let binding: AdmissionBinding
    let localOwner: QualifiedProcessIdentity
    let roots: ExecutionRoots
    let owner = ScriptedOwner()

    init(_ dialogue: Recorded.Dialogue) throws {
        let execute = dialogue.owner[0]
        binding = try decoded(AdmissionBinding.self, execute["binding"])
        localOwner = try decoded(QualifiedProcessIdentity.self, execute["localOwner"])
        let named = try #require(execute["roots"] as? [String: String])
        roots = ExecutionRoots(arena: URL(fileURLWithPath: try #require(named["arena"])), evidence: URL(fileURLWithPath: try #require(named["evidence"])))
        for said in dialogue.owner.dropFirst() where said["op"] as? String == "answer" {
            switch said["question"] as? String {
            case "currentExecution": owner.authorization = try Scene.authorization(try #require(said["authorization"] as? NSDictionary))
            case "currentAdmission": owner.claim = Data(try #require(said["claim"] as? String).utf8)
            case "recordProcess": owner.recorded = try #require(said["recorded"] as? Bool)
            default: owner.cleanup = try #require(said["cleanupConfirmed"] as? Bool)
            }
        }
    }

    /// Core's reducer has no serialized form, so the recorded policy and snapshot are reached the way a
    /// service reaches them: this Worker is heard from, and the attempt is assigned and started, at one instant.
    static func authorization(_ recorded: NSDictionary) throws -> UnitRunAuthorization {
        let authority = try #require(recorded["authority"] as? NSDictionary)
        let snapshot = try decoded(AttemptSnapshot.self, authority["snapshot"])
        var reducer = try AttemptAuthority(controller: snapshot.controller, policy: try decoded(AttemptPolicy.self, authority["policy"]))
        let attempt = try #require(snapshot.attempts.first).assignment
        for action in [AttemptAction.heartbeat(attempt.owner.machine), .assign(attempt), .start(attempt.identity)] {
            let rejection = reducer.apply(.init(atNanoseconds: snapshot.atNanoseconds, action: action)).rejection
            #expect(rejection == nil)
        }
        #expect(reducer.snapshot == snapshot)
        return UnitRunAuthorization(authority: reducer, envelope: try decoded(RunEnvelope.self, recorded["envelope"]),
                                    manifestDigest: try decoded(ArtifactDigest.self, recorded["manifestDigest"]),
                                    provenanceDigest: try decoded(ArtifactDigest.self, recorded["provenanceDigest"]),
                                    manifest: try decoded(ArtifactManifest.self, recorded["manifest"]),
                                    package: URL(fileURLWithPath: try #require(recorded["package"] as? String)),
                                    location: try decoded(ArtifactExecutionLocation.self, recorded["location"]),
                                    remoteEvidence: try recorded["remoteEvidence"].map { try decoded(ArtifactRemoteEvidence.self, $0) },
                                    capabilities: try decoded(WorkerCapabilities.self, recorded["capabilities"]))
    }
    func run(_ child: UnitExecutorChild) throws -> UnitRunRecord { try child.run(binding, owner: owner, localOwner: localOwner, roots: roots) }
}

private func record(_ said: NSDictionary) throws -> UnitRunRecord {
    let record = try #require(said["record"] as? NSDictionary)
    return UnitRunRecord(resultDirectory: URL(fileURLWithPath: try #require(record["resultDirectory"] as? String)),
                         receipt: try decoded(ResultReceipt.self, record["receipt"]), exitCode: try #require(record["exitCode"] as? Int),
                         cleanupConfirmed: try #require(record["cleanupConfirmed"] as? Bool),
                         manifestDigest: try decoded(ArtifactDigest.self, record["manifestDigest"]),
                         provenanceDigest: try decoded(ArtifactDigest.self, record["provenanceDigest"]),
                         isolation: try #require(record["isolation"] as? [String]))
}

/// A runner that claims there was no adapter after it has already asked the owner something.
private struct AskThenUnavailable: UnitRunning {
    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity, roots: ExecutionRoots) throws -> UnitRunRecord {
        _ = try owner.currentExecution(for: binding)
        throw UnitAdapterFailure.unavailable(.notPrepared)
    }
}

/// A runner whose adapter launched a test process, had it recorded, then refused: a test may have run.
private struct RecordThenRefuse: UnitRunning {
    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity, roots: ExecutionRoots) throws -> UnitRunRecord {
        _ = try owner.currentExecution(for: binding)
        _ = owner.recordProcess(.init(processID: 4242, startMicroseconds: 7), for: binding)
        throw UnitAdapterFailure.refused(.init(reason: .adapter, detail: "trusted execution changed"))
    }
}

/// A runner whose adapter refused with its own reason before it asked anything.
private struct Refusing: UnitRunning {
    let refusal: UnitAdapterRefusal
    func run(_ binding: AdmissionBinding, owner: any UnitRunOwner, localOwner: QualifiedProcessIdentity, roots: ExecutionRoots) throws -> UnitRunRecord {
        throw UnitAdapterFailure.refused(refusal)
    }
}

/// Serialized: every test here starts real, harmless child processes.
@Suite(.serialized) struct UnitExecutorChildTests {
    // MARK: The stand-in's own folder
    /// H-01. A file that appears while the folder is being removed does not keep the folder.
    @Test func aStandInsFolderIsRemovedWhileSomethingIsStillWritingIntoIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-unit-executor-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let end = Date().addingTimeInterval(0.3)
            var written = 0
            while Date() < end {
                FileManager.default.createFile(atPath: directory.appendingPathComponent("late-" + String(written)).path, contents: nil)
                written += 1
                if written == 1 { started.signal() }
            }
            finished.signal()
        }
        started.wait()
        StandIn.remove(directory)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        finished.wait()
        // The writer kept trying after the folder went, and made nothing: no folder is made for a file.
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        // The stand-in itself removes its folder the same way when it is released.
        var path = ""
        do {
            let stand = try StandIn()
            path = stand.directory.path
            try stand.reply(raw: Data("kept".utf8))
            #expect(FileManager.default.fileExists(atPath: path))
        }
        #expect(!path.isEmpty && !FileManager.default.fileExists(atPath: path))
    }
    // MARK: The contract, from the adapter's own recorded dialogues

    @Test func theAdaptersRecordedRunsAreSpokenLineForLineByOneChild() throws {
        let passed = try Recorded.dialogue("passed"), failed = try Recorded.dialogue("failed")
        let stand = try StandIn(), starts = Counter()
        let remote = try Recorded.dialogue("remote")
        for said in passed.adapter + failed.adapter + remote.adapter { try stand.reply(recorded: said) }
        let child = stand.child(starts)
        var offset = 0
        for (dialogue, exitCode) in [(passed, 0), (failed, 1), (remote, 0)] {
            let scene = try Scene(dialogue)
            let returned = try scene.run(child)
            // The record is the adapter's, member for member, and the verdict is its own exit code.
            let expected = try record(try #require(dialogue.adapter.last))
            #expect(returned == expected && returned.exitCode == exitCode)
            #expect(returned.receipt.owner == scene.localOwner && returned.cleanupConfirmed)
            // Every line this side wrote is the recorded owner's line: no member more, none fewer, none renamed.
            for (index, expected) in dialogue.owner.enumerated() {
                let written = try stand.owner(offset + index)
                #expect(written == expected, "\(index)")
            }
            // Each question became one call of the owner's own method, in the adapter's order, for this run's binding.
            let questions = dialogue.adapter.dropLast().map { said -> String in
                let name = said["question"] as? String ?? ""
                return name == "finishExecution" ? name + "(" + String(said["processExited"] as? Bool ?? false) + ")" : name
            }
            #expect(scene.owner.asked == questions && scene.owner.asked.contains("finishExecution(true)"))
            let bindings = scene.owner.bindings
            #expect(bindings.allSatisfy { $0 == scene.binding } && bindings.count == questions.count)
            offset += dialogue.owner.count
        }
        // One process served all three runs, and closing its input is how it is told to leave.
        #expect(starts.count == 1 && stand.kept == offset)
        #expect(!FileManager.default.fileExists(atPath: stand.file("input-closed").path))
        child.close(); child.close()
        #expect(appears(stand.file("input-closed")))
        #expect(failure { try Scene(passed).run(child) } == .ended && starts.count == 1)
    }

    @Test func aRecordedRefusalLeavesTheDialogueIntactForTheNextRun() throws {
        let refused = try Recorded.dialogue("refused"), passed = try Recorded.dialogue("passed")
        let stand = try StandIn(), starts = Counter()
        for said in refused.adapter + passed.adapter { try stand.reply(recorded: said) }
        let child = stand.child(starts)
        // The recorded owner refuses its first question, as its method would have thrown.
        let scene = try Scene(refused)
        #expect(scene.owner.authorization == nil)
        #expect(failure { try scene.run(child) } == .refused(.init(reason: .adapter, detail: nil)))
        #expect(scene.owner.asked == ["currentExecution"])
        for (index, expected) in refused.owner.enumerated() {
            let written = try stand.owner(index)
            #expect(written == expected, "\(index)")
        }
        // A refusal is a reply, so the same process takes the next order.
        #expect(try Scene(passed).run(child).exitCode == 0 && starts.count == 1)
        #expect(UnitAdapterRefusal.Reason.allCases.map(\.rawValue) == ["owner", "roots", "configuration", "adapter", "oversized"])
        #expect(UnitExecutorChild.executeLimit == 65_536 && UnitExecutorChild.answerLimit == 1_048_576 && UnitExecutorChild.replyLimit == 16_777_216)
    }

    @Test func anAnswerThatCannotBeCarriedIsARefusalAndEveryQuestionReachesItsOwnMethod() throws {
        let passed = try Recorded.dialogue("passed")
        // Claims the contract cannot carry: none, empty, over its bound, and bytes that are not text.
        let claims: [Data?] = [nil, Data(), Data(repeating: 0x61, count: UnitExecutorChild.claimLimit + 1), Data([0xFF, 0xFE])]
        for claim in claims {
            let stand = try StandIn(), scene = try Scene(passed)
            scene.owner.claim = claim; scene.owner.cleanup = nil
            try stand.reply(["kind": "ask", "question": "currentAdmission"])
            try stand.reply(["kind": "ask", "question": "finishExecution", "processExited": false])
            try stand.reply(["kind": "refused", "reason": "adapter", "detail": "admission claim unavailable"])
            let child = stand.child()
            #expect(failure { try scene.run(child) } == .refused(.init(reason: .adapter, detail: "admission claim unavailable")))
            let first = try stand.owner(1), second = try stand.owner(2)
            let noClaim = try json(line(["op": "refuse", "question": "currentAdmission"]))
            let noFinish = try json(line(["op": "refuse", "question": "finishExecution"]))
            // The owner's method threw, and the adapter's own word that the process may still be alive reached it.
            #expect(first == noClaim && second == noFinish)
            #expect(scene.owner.asked == ["currentAdmission", "finishExecution(false)"])
        }
        // A claim at its bound crosses as the text it is, and a held place is said as it is.
        let stand = try StandIn(), scene = try Scene(passed)
        let atBound = Data(repeating: 0x62, count: UnitExecutorChild.claimLimit)
        scene.owner.claim = atBound; scene.owner.cleanup = false
        try stand.reply(["kind": "ask", "question": "currentAdmission"])
        try stand.reply(["kind": "ask", "question": "finishExecution", "processExited": false])
        // A reason text that names a path is not kept.
        try stand.reply(["kind": "refused", "reason": "roots", "detail": "arena /private/x unavailable"])
        #expect(failure { try scene.run(stand.child()) } == .refused(.init(reason: .roots, detail: nil)))
        let claimed = try stand.owner(1), finished = try stand.owner(2)
        let asText = try json(line(["op": "answer", "question": "currentAdmission", "claim": String(decoding: atBound, as: UTF8.self)]))
        let held = try json(line(["op": "answer", "question": "finishExecution", "cleanupConfirmed": false]))
        #expect(claimed == asText && finished == held)
    }

    // MARK: The pin

    @Test func onlyThePinnedBytesAreStartedAndARefusalSaysWhichWereFound() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("signalbox-unit-executor-pin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("scripts"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let script = root.appendingPathComponent(UnitExecutorPin.script)
        func refusal(digest: ((URL) throws -> String)? = nil) -> UnitAdapterFailure? {
            do { _ = try digest.map { try UnitExecutorChild.launch(toolRoot: root, digest: $0) } ?? UnitExecutorChild.launch(toolRoot: root); return nil }
            catch { return error as? UnitAdapterFailure }
        }
        #expect(UnitExecutorPin.script == "scripts/worker-unit-executor.py" && UnitExecutorPin.contract == "verifier-unit-executor-v3")
        #expect(UnitExecutorPin.sourceHash == "6f032aeb7e96d6744d4912b592b26d034314a45c18e08778a789ffe7223a8e11")
        #expect(UnitExecutorPin.revision == "9ac17a2085f17847b2732e2741e64153e2935161")
        // No script, a directory in its place, and a file too large to be the script: nothing to hash, nothing started.
        #expect(refusal() == .unavailable(.scriptAbsent))
        try FileManager.default.createDirectory(at: script, withIntermediateDirectories: true)
        #expect(refusal() == .unavailable(.scriptAbsent))
        try FileManager.default.removeItem(at: script)
        try Data(count: 1_048_577).write(to: script)
        #expect(refusal() == .unavailable(.scriptAbsent))
        // Other bytes at the pinned place are refused by their real digest, and the refusal names both.
        let other = Data("#!/usr/bin/env python3\nprint('not the pinned adapter')\n".utf8)
        try other.write(to: script)
        let found = SHA256.hash(data: other).map { String(format: "%02x", $0) }.joined()
        #expect(refusal() == .unavailable(.scriptNotPinned(found: found)) && found != UnitExecutorPin.sourceHash)
        let said = UnitAdapterUnavailability.scriptNotPinned(found: found).diagnostic
        #expect(said.contains(found) && said.contains(UnitExecutorPin.sourceHash))
        let diagnostics = [UnitAdapterUnavailability.scriptAbsent, .scriptNotPinned(found: found), .notStarted, .notPrepared,
                           .ownerNotEnrolled, .ownerChanged].map(\.diagnostic)
        #expect(Set(diagnostics).count == 6 && !diagnostics.contains { $0.contains("/") || $0.isEmpty })
        // One changed byte is another digest. A digest that cannot be taken is an absent script.
        #expect(refusal(digest: { _ in String(UnitExecutorPin.sourceHash.dropLast()) + "3" }) == .unavailable(.scriptNotPinned(found: String(UnitExecutorPin.sourceHash.dropLast()) + "3")))
        #expect(refusal(digest: { _ in throw CocoaError(.fileReadNoPermission) }) == .unavailable(.scriptAbsent))
        // The pinned bytes are started one way only: the system Python, the one script, the one operation.
        let hashed = Counter()
        let launch = try UnitExecutorChild.launch(toolRoot: root, digest: { url in
            if url.path == script.path { hashed.add() }
            return UnitExecutorPin.sourceHash
        }, owner: { .enrolled })
        #expect(hashed.count == 1 && launch.executable.path == "/usr/bin/python3" && launch.arguments == ["-B", script.path, "worker-service"])
        #expect(launch.environment == ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C", "HOME": FileManager.default.homeDirectoryForCurrentUser.path])

        // Through the seam: an unpinned script starts no process and asks the owner nothing, and the next run looks again.
        let passed = try Recorded.dialogue("passed"), stand = try StandIn(), opens = Counter()
        for said in passed.adapter { try stand.reply(recorded: said) }
        let standIn = stand.launch()
        let child = UnitExecutorChild(open: { if opens.add() == 1 { return try UnitExecutorChild.launch(toolRoot: root) }; return standIn }, timeout: patience, exitGrace: patience, checkLeader: StandIn.recordedLeader)
        let scene = try Scene(passed)
        #expect(failure { try scene.run(child) } == .unavailable(.scriptNotPinned(found: found)))
        #expect(scene.owner.asked.isEmpty && stand.kept == 0)
        #expect(try scene.run(child).exitCode == 0 && opens.count == 2)
        // A script that cannot be started at all is the same state.
        let missing = UnitExecutorChild(open: { Launch(executable: URL(fileURLWithPath: "/nonexistent/python3"), arguments: [], environment: [:]) })
        #expect(failure { try scene.run(missing) } == .unavailable(.notStarted))
    }

    // MARK: Unavailable is not broken

    @Test func aHostWithNoPreparedEngineIsUnavailableAndTheNextRunLooksAgain() throws {
        let passed = try Recorded.dialogue("passed"), stand = try StandIn(), opens = Counter()
        for said in passed.adapter { try stand.reply(recorded: said) }
        // The pinned script's own way of saying so: one short line on standard error and exit 3, nothing written.
        let unprepared = stand.launch("echo 'worker-unit-executor.py: unavailable: no engine prepared from the pinned files on this host' >&2; exit 3")
        let prepared = stand.launch()
        let child = UnitExecutorChild(open: { opens.add() <= 2 ? unprepared : prepared }, timeout: patience, exitGrace: patience, checkLeader: StandIn.recordedLeader)
        let scene = try Scene(passed)
        #expect(failure { try scene.run(child) } == .unavailable(.notPrepared))
        #expect(failure { try scene.run(child) } == .unavailable(.notPrepared))
        #expect(scene.owner.asked.isEmpty && opens.count == 2)
        // Nothing was left behind, so once the host is prepared the same owner object simply works.
        #expect(try scene.run(child).exitCode == 0 && opens.count == 3)

        // Exit 3 after the adapter has spoken is not that state, and neither is any other exit before a line.
        let table: [(String, UnitDialogueBreak)] = [
            ("IFS= read -r line; /usr/bin/printf '%s\\n' \"$ASK\"; IFS= read -r line; exit 3", .left(3)),
            ("exit 4", .left(4)), ("exit 0", .left(0)), ("IFS= read -r line; exit 2", .left(2)), ("kill -KILL $$", .left(nil)),
        ]
        let ask = String(decoding: try line(["kind": "ask", "question": "currentAdmission"]), as: UTF8.self)
        for (script, expected) in table {
            let starts = Counter(), launch = stand.launch(script, extra: ["ASK": ask])
            let broken = UnitExecutorChild(open: { starts.add(); return launch }, timeout: patience, exitGrace: patience)
            #expect(failure { try scene.run(broken) } == .broken(expected), "\(script)")
            #expect(failure { try scene.run(broken) } == .ended && starts.count == 1, "\(script)")
        }
    }

    // MARK: A broken dialogue

    @Test func aLineThatIsNotTheContractsEndsTheChildForGood() throws {
        let passed = try Recorded.dialogue("passed")
        let result = try #require(passed.adapter.last)
        func changed(_ edit: (NSMutableDictionary) throws -> Void) throws -> Data {
            let copy = try #require(try JSONSerialization.jsonObject(with: bytes(result), options: [.mutableContainers]) as? NSMutableDictionary)
            try edit(copy)
            return try bytes(copy) + Data([10])
        }
        func inner(_ object: NSMutableDictionary, _ keys: String...) throws -> NSMutableDictionary {
            try keys.reduce(object) { try #require($0[$1] as? NSMutableDictionary) }
        }
        let ask: [String: Any] = ["kind": "ask", "question": "currentExecution"]
        var replies: [(String, Data, UnitDialogueBreak)] = [
            ("not JSON", Data("ready\n".utf8), .malformed),
            ("not an object", Data("[]\n".utf8), .malformed),
            ("original contract", try bytes(ask.merging(["api": "verifier-unit-executor-v1"]) { $1 }) + Data([10]), .malformed),
            ("another contract", try bytes(ask.merging(["api": "verifier-unit-executor-v2"]) { $1 }) + Data([10]), .malformed),
            ("no kind", try line(["question": "currentExecution"]) + Data([10]), .malformed),
            ("unknown kind", try line(["kind": "hello"]) + Data([10]), .malformed),
            ("unknown question", try line(["kind": "ask", "question": "currentOwner"]) + Data([10]), .malformed),
            ("extra member on a question", try line(ask.merging(["command": "xcodebuild"]) { $1 }) + Data([10]), .malformed),
            ("finish without its flag", try line(["kind": "ask", "question": "finishExecution"]) + Data([10]), .malformed),
            ("finish before recording", try line(["kind": "ask", "question": "finishExecution", "processExited": true]) + Data([10]), .malformed),
            ("result before recording", try bytes(result) + Data([10]), .malformed),
            ("finish with a number for a flag", try line(["kind": "ask", "question": "finishExecution", "processExited": 1]) + Data([10]), .malformed),
            ("flag on another question", try line(["kind": "ask", "question": "currentAdmission", "processExited": true]) + Data([10]), .malformed),
            ("unknown refusal reason", try line(["kind": "refused", "reason": "busy"]) + Data([10]), .malformed),
            ("refusal with an extra member", try line(["kind": "refused", "reason": "adapter", "path": "x"]) + Data([10]), .malformed),
            ("refusal whose detail is not text", try line(["kind": "refused", "reason": "adapter", "detail": 7]) + Data([10]), .malformed),
            ("two lines at once", try line(ask) + Data([10]) + line(ask) + Data([10]), .stray),
            ("bytes after the newline", try line(ask) + Data("\nx".utf8), .stray),
        ]
        // The recorded result, each time with one thing the contract does not have.
        replies += [
            ("extra member beside the record", try changed { $0["verdict"] = "passed" }, .malformed),
            ("extra member in the record", try changed { try inner($0, "record")["command"] = "xcodebuild" }, .malformed),
            ("record member missing", try changed { try inner($0, "record").removeObject(forKey: "isolation") }, .malformed),
            ("member Core's receipt does not carry", try changed { try inner($0, "record", "receipt")["note"] = "x" }, .malformed),
            ("member Core's digest does not carry", try changed { try inner($0, "record", "manifestDigest")["md5"] = "x" }, .malformed),
            ("exit code as a flag", try changed { try inner($0, "record")["exitCode"] = true }, .malformed),
            ("exit code as a fraction", try changed { try inner($0, "record")["exitCode"] = 0.5 }, .malformed),
            ("cleanup as a number", try changed { try inner($0, "record")["cleanupConfirmed"] = 1 }, .malformed),
            ("relative result directory", try changed { try inner($0, "record")["resultDirectory"] = "evidence/x" }, .malformed),
            ("result directory with a step back", try changed { try inner($0, "record")["resultDirectory"] = "/recorded/../x" }, .malformed),
        ]
        for (name, reply, expected) in replies {
            let stand = try StandIn(), starts = Counter(), scene = try Scene(passed)
            try stand.reply(raw: reply)
            let child = stand.child(starts)
            #expect(failure { try scene.run(child) } == .broken(expected), "\(name)")
            // Its pipes are closed and it is never asked again; no second child is started to carry on.
            #expect(failure { try scene.run(child) } == .ended && starts.count == 1, "\(name)")
            #expect(stand.kept == 1 && scene.owner.asked.isEmpty, "\(name)")
            #expect(appears(stand.file("input-closed")), "\(name)")
        }
    }

    @Test func aSilentOrOversizedAdapterIsBoundedAndIsLeftToEndItself() throws {
        let passed = try Recorded.dialogue("passed"), scene = try Scene(passed)
        // A line with no end: the bound is the contract's, newline included.
        let endless = try StandIn(), flooded = Counter()
        let flood = endless.launch("IFS= read -r line; head -c 16900000 /dev/zero | tr '\\0' a; IFS= read -r line; : > \"$D/input-closed\"; exit 4")
        let drowned = UnitExecutorChild(open: { flooded.add(); return flood }, timeout: patience, exitGrace: patience)
        #expect(failure { try scene.run(drowned) } == .broken(.limit))
        #expect(failure { try scene.run(drowned) } == .ended && flooded.count == 1)
        // An adapter that says nothing: this owner's own wait ends, the pipes are closed, and no signal is
        // sent, so the stand-in sees its input close and leaves by itself, as the adapter does to stop its tests.
        let silent = try StandIn(), starts = Counter()
        let waiting = silent.launch("IFS= read -r line; : > \"$D/execute-read\"; IFS= read -r line; : > \"$D/input-closed\"; exit 4")
        let child = UnitExecutorChild(open: { starts.add(); return waiting }, timeout: 0.3)
        let began = Date()
        #expect(failure { try scene.run(child) } == .broken(.timeout))
        #expect(Date().timeIntervalSince(began) < patience && FileManager.default.fileExists(atPath: silent.file("execute-read").path))
        #expect(appears(silent.file("input-closed")))
        #expect(failure { try scene.run(child) } == .ended && starts.count == 1)
        // An adapter that stops reading cannot hold a write for ever either: an answer larger than a pipe holds.
        let deaf = try StandIn(), deafStarts = Counter()
        try deaf.reply(["kind": "ask", "question": "currentExecution"])
        let stuck = deaf.launch("IFS= read -r line; /bin/cat \"$D/reply-0\"; exec sleep 3")
        let unread = UnitExecutorChild(open: { deafStarts.add(); return stuck }, timeout: 0.3)
        let recorded = try #require(passed.owner[1]["authorization"] as? NSDictionary)
        let large = try #require(try JSONSerialization.jsonObject(with: bytes(recorded), options: [.mutableContainers]) as? NSMutableDictionary)
        let entries = try #require((large["manifest"] as? NSMutableDictionary)?["entries"] as? NSMutableArray)
        for number in 0..<4000 { entries.add(["kind": "directory", "mode": 365, "path": "Debug-iphonesimulator/Padding-" + String(number)] as [String: Any]) }
        let wide = try Scene(passed)
        wide.owner.authorization = try Scene.authorization(large)
        #expect(failure { try wide.run(unread) } == .broken(.timeout))
        #expect(failure { try wide.run(unread) } == .ended && deafStarts.count == 1 && wide.owner.asked == ["currentExecution"])
    }

    @Test func aLineTheAdapterWritesOutOfTurnIsRefusedBeforeTheNextRun() throws {
        // Two marker files order the two sides, so nothing here depends on scheduling: the stand-in holds its
        // stray line until the refusal has been read, and the next run is held until that line is in the pipe.
        let passed = try Recorded.dialogue("passed"), stand = try StandIn(), starts = Counter()
        try stand.reply(["kind": "refused", "reason": "adapter"])
        try stand.reply(raw: try line(["kind": "result"]) + Data([10]))
        let script = "IFS= read -r line; /bin/cat \"$D/reply-0\"; until [ -e \"$D/first-read\" ]; do sleep 0.01; done; "
            + "/bin/cat \"$D/reply-1\"; : > \"$D/stray-written\"; IFS= read -r line; : > \"$D/input-closed\"; exit 4"
        let child = stand.child(starts, script: script)
        let scene = try Scene(passed)
        #expect(failure { try scene.run(child) } == .refused(.init(reason: .adapter, detail: nil)))
        try Data().write(to: stand.file("first-read"))
        try #require(appears(stand.file("stray-written")))
        // The line was never asked for. It is refused unread, nothing is written, and the child is finished.
        #expect(failure { try scene.run(child) } == .broken(.stray))
        #expect(failure { try scene.run(child) } == .ended && starts.count == 1 && scene.owner.asked.isEmpty)
        #expect(appears(stand.file("input-closed")))
    }

    // MARK: Through the real owner

    private struct Ready {
        let scratch: String
        let bench: Fixture.Bench
        let package: ArtifactPackageFixture.Package
        let binding: AdmissionBinding
        let executor: PartitionExecutor
        var order: PartitionOrder { Fixture.order(package, binding) }
    }
    /// The real cache, receiver, coordinator and executor, with the pinned child as the executor's runner.
    private func prepared(_ runner: any UnitRunning, journaled: Bool = false) throws -> Ready {
        // Storage roots must be canonical and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        let scratch = base + "/signalbox-unit-executor-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let bench = try Fixture.Bench(root: scratch, lifetime: .init(journaled: journaled))
        let package = try ArtifactPackageFixture.makePackage(), binding = Fixture.binding()
        #expect(try bench.admit(package) != nil)
        #expect(bench.ask(binding).state == .admitted)
        let executor = try PartitionExecutor(cache: bench.cache, admission: bench.coordinator, runner: runner, simulator: bench.simulator,
                                             capabilities: { ArtifactPackageFixture.capabilities }, clock: bench.clock, controller: AdmissionFixture.controller,
                                             localOwner: Fixture.localOwner, roots: bench.roots, supervisor: bench.supervisor)
        return Ready(scratch: scratch, bench: bench, package: package, binding: binding, executor: executor)
    }
    private func refused(_ ready: Ready) -> ExecutionRefusal? {
        do { _ = try ready.executor.execute(ready.order); return nil } catch { return error as? ExecutionRefusal }
    }
    private func udid(_ binding: AdmissionBinding) -> UUID { UUID(uuidString: binding.resource.localResourceID)! }
    private func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }

    @Test func aLiveLeaderMustBelongToTheExpectedParentAndBoot() throws {
        var boot = [CChar](repeating: 0, count: 64), length = boot.count
        try #require(sysctlbyname("kern.bootsessionuuid", &boot, &length, nil, 0) == 0)
        let generation = try #require(UUID(uuidString: String(cString: boot)))
        let host = try #require(OwnedProcessInspector.record(of: getpid()))
        func owner(_ bootID: UUID) -> QualifiedProcessIdentity {
            .init(machine: Fixture.localOwner.machine, bootGeneration: bootID, processID: getpid(),
                  startNanoseconds: host.startMicroseconds * 1000)
        }
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        defer { sleeper.terminate(); sleeper.waitUntilExit() }
        let leader = try #require(OwnedProcessInspector.record(of: sleeper.processIdentifier))
        #expect(UnitExecutorChild.liveLeader(leader, adapter: getpid(), owner: owner(generation)))
        #expect(!UnitExecutorChild.liveLeader(leader, adapter: getppid(), owner: owner(generation)))
        #expect(!UnitExecutorChild.liveLeader(leader, adapter: getpid(), owner: owner(UUID())))
        let reused = OwnedProcessRecord(processID: leader.processID, startMicroseconds: leader.startMicroseconds + 1)
        #expect(!UnitExecutorChild.liveLeader(reused, adapter: getpid(), owner: owner(generation)))
    }

    @Test func theRemainingRecordedDialoguesKeepTheOwnersExactAnswers() throws {
        for name in ["denied", "foreign", "interrupted"] {
            let dialogue = try Recorded.dialogue(name), scene = try Scene(dialogue), stand = try StandIn()
            for reply in dialogue.adapter { try stand.reply(recorded: reply) }
            let child = stand.child()
            let outcome = failure { try scene.run(child) }
            if name == "interrupted" {
                #expect(outcome == .broken(.left(4)))
                let answer = try stand.owner(dialogue.owner.count)
                #expect(answer["recorded"] as? Bool == true)
            } else {
                let detail = dialogue.adapter.last?["detail"] as? String
                #expect(outcome == .refused(.init(reason: .adapter, detail: detail)))
            }
            for (index, expected) in dialogue.owner.enumerated() {
                let written = try stand.owner(index)
                #expect(written == expected)
            }
        }
    }

    /// The recorded protocol child disappears immediately after receiving the answer.
    /// Copy the journal from its side of the pipe before it can disappear.
    @Test func interruptionTargetsOnlyTheRecordedGroupAndReuseKeepsCapacityHeld() throws {
        let stand = try StandIn()
        let script = """
        IFS= read -r line
        /bin/cat "$D/reply-0"
        IFS= read -r answer
        printf '%s\\n' "$answer" > "$D/owner-1"
        /bin/cp "$D/journal/recovery.json" "$D/at-answer"
        exit 4
        """
        let ready = try prepared(stand.child(script: script), journaled: true)
        defer { ArtifactTree.remove(ready.scratch) }
        try FileManager.default.createSymbolicLink(atPath: stand.file("journal").path, withDestinationPath: ready.scratch + "/journal")
        let interrupted = try Recorded.dialogue("interrupted")
        var ask = try #require(interrupted.adapter.last as? [String: Any])
        ask["binding"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ready.binding))
        try stand.reply(recorded: ask as NSDictionary)
        #expect(refused(ready) == .adapter)
        let answer = try stand.owner(1)
        #expect(answer["recorded"] as? Bool == true)
        let leader = try decoded(OwnedProcessRecord.self, answer["process"])
        let journal = try JSONDecoder().decode(RecoveryRecord.self, from: Data(contentsOf: stand.file("at-answer")))
        let entry = try #require(journal.attempts.first)
        #expect(entry.binding == ready.binding && entry.owner == Fixture.localOwner && !entry.finished)
        #expect(entry.processes == [leader] && leader == Fixture.recordedProcess)
        #expect(ready.executor.status.cleanupConfirmed == false && ready.executor.supervisor.report.quarantined)
        print("Journal at acknowledgement", entry.binding.backendAttemptID, entry.processes, entry.cleanup)
        let inspector = ready.bench.processes
        inspector.set(leader, .replaced)
        let reused = ready.executor.reconcile()
        #expect(reused.quarantined && inspector.stopRequests.isEmpty && ready.bench.simulator.stopped.isEmpty)
        print("Reused PID", reused.attempts.first?.processes as Any, "stop requests", inspector.stopRequests)
        inspector.set(leader, .running)
        let settled = ready.executor.reconcile()
        #expect(!settled.quarantined && inspector.stopRequests == [leader])
        #expect(ready.bench.coordinator.snapshot().records.map(\.state) == [.released])
        print("Exact recovery target", inspector.stopRequests, "quarantined", settled.quarantined)
    }

    @Test func aBadProcessOrFailedWriteCannotReleaseTheReservation() throws {
        for scenario in ["foreign", "owner", "unknown", "malformed", "unwritable", "absent", "duplicate"] {
            let stand = try StandIn()
            let script = scenario == "unwritable" ? "chmod 500 \"$D/journal/\"\n" + StandIn.script : StandIn.script
            let ready = try prepared(stand.child(script: script), journaled: scenario != "absent")
            defer { ArtifactTree.remove(ready.scratch) }
            let directory = ready.scratch + "/journal"
            if scenario == "unwritable" {
                try FileManager.default.createSymbolicLink(atPath: stand.file("journal").path, withDestinationPath: directory)
            }
            defer { if scenario == "unwritable" { _ = chmod(directory, 0o700) } }
            let binding = scenario == "foreign" ? Fixture.binding(2) : ready.binding
            let pid: Int32 = scenario == "owner" ? Fixture.localOwner.processID : 5151
            let start = scenario == "malformed" ? 0 : scenario == "unknown" ? 8 : 7
            let question: [String: Any] = ["kind": "ask", "question": "recordProcess",
                "binding": try JSONSerialization.jsonObject(with: JSONEncoder().encode(binding)),
                "process": ["processID": Int(pid), "startMicroseconds": start]]
            try stand.reply(question)
            if scenario == "duplicate" { try stand.reply(question) }
            try stand.reply(["kind": "ask", "question": "finishExecution", "processExited": true])
            #expect(refused(ready) == .adapter)
            if scenario == "malformed" {
                #expect(stand.kept == 1)
            } else {
                let answer = try stand.owner(1)
                #expect(answer["recorded"] as? Bool == (scenario == "duplicate"))
                #expect(stand.kept == 2)
            }
            if scenario == "unwritable" { #expect(ready.executor.supervisor.journalState == .unwritable) }
            #expect(ready.executor.status.cleanupConfirmed == false && ready.executor.supervisor.report.quarantined)
            #expect(ready.bench.simulator.stopped.isEmpty && ready.bench.coordinator.snapshot().records.map(\.state) == [.admitted])
            if scenario != "duplicate" { #expect(ready.executor.supervisor.report.attempts.first?.recordedProcesses == 0) }
        }
    }

    @Test func anUnavailableAdapterIsAStateOfTheHostAndNotAFailedRun() throws {
        let stand = try StandIn(), starts = Counter()
        let unprepared = stand.launch("exit 3")
        let ready = try prepared(UnitExecutorChild(open: { starts.add(); return unprepared }, timeout: patience, exitGrace: patience))
        defer { ArtifactTree.remove(ready.scratch) }
        #expect(refused(ready) == .adapterUnavailable && starts.count == 1)
        let status = ready.executor.status
        #expect(status.stage == .refused && status.refusal == "adapterUnavailable" && status.refusalLabel == "Execution adapter unavailable")
        // Nothing ran, so there is no verdict and no cleanup to speak of, confirmed or otherwise.
        #expect(status.verdict == nil && status.cleanupConfirmed == true && status.beforeAnyTest == true)
        #expect(status.tests.isEmpty && status.rawResult == nil && status.fence == nil)
        // No test ran, so the owner gives the reservation back the way the adapter's finish would (B-24): its one
        // simulator is stopped and the backend releases it. Nothing else is written and the package is let go.
        let operations = ready.bench.backend.requests.map { $0["operation"] }
        #expect(operations == ["acquire", "release"] && ready.bench.simulator.stopped == [udid(ready.binding)])
        #expect(ready.bench.cache.snapshot().pinned.isEmpty && names(ready.bench.roots.arena.path).isEmpty)
        #expect(names(ready.bench.roots.evidence.path) == [ready.binding.backendAttemptID.uuidString.lowercased()])
        #expect(ready.bench.coordinator.snapshot().records.map(\.state) == [.released])
        // Core hears an attempt that gave no result and left nothing to clean, so this Worker is not quarantined.
        let attempt = try #require(ready.executor.attempts.attempts.first)
        #expect(attempt.outcome == .infrastructureInconclusive && attempt.cleanup == .confirmed && attempt.phase == .finished)
        let report = ready.executor.supervisor.report
        let worker = ready.executor.attempts.workers.first { $0.machine == Fixture.localOwner.machine }
        #expect(!report.quarantined && report.attempts.isEmpty && worker?.quarantined == false)

        // The same from a script that is not the pinned one: the executor is told, and nothing is started.
        let unpinned = try prepared(UnitExecutorChild(open: { throw UnitAdapterFailure.unavailable(.scriptNotPinned(found: "0")) }))
        defer { ArtifactTree.remove(unpinned.scratch) }
        #expect(refused(unpinned) == .adapterUnavailable && !unpinned.executor.supervisor.report.quarantined)

        // A runner that says so after it asked the owner something is not believed: something may have started.
        let late = try prepared(AskThenUnavailable())
        defer { ArtifactTree.remove(late.scratch) }
        #expect(refused(late) == .adapter && late.executor.status.cleanupConfirmed == false)
        let held = try #require(late.executor.attempts.attempts.first)
        #expect(held.cleanup == .unconfirmed && late.executor.supervisor.report.quarantined)
    }

    /// B-20: the adapter's `refused` line names the check that refused. The executor's report keeps that
    /// name and the adapter's path-free reason, so a refused remote attempt says which check it was instead of
    /// only "Execution adapter refused".
    @Test func anAdapterRefusalKeepsTheCheckItNamed() throws {
        let cases: [(UnitAdapterRefusal.Reason, String?)] = [(.roots, nil), (.adapter, "current private F-03 claim unavailable or foreign")]
        for (reason, detail) in cases {
            let ready = try prepared(Refusing(refusal: .init(reason: reason, detail: detail)))
            defer { ArtifactTree.remove(ready.scratch) }
            #expect(refused(ready) == .adapter)
            let status = ready.executor.status
            #expect(status.stage == .refused && status.refusal == "adapter" && status.refusalLabel == "Execution adapter refused")
            #expect(status.adapterRefusal == reason.rawValue && status.adapterDetail == detail, "\(reason)")
        }
        // A failure that is not the adapter's own refusal names no check.
        let late = try prepared(AskThenUnavailable())
        defer { ArtifactTree.remove(late.scratch) }
        #expect(refused(late) == .adapter && late.executor.status.adapterRefusal == nil && late.executor.status.adapterDetail == nil)
    }

    /// B-24: an adapter refusal before any test ends the attempt here. On 2026-12-16 the MacBook's adapter refused a
    /// unit "authority clock unavailable" before it launched anything, and the simulator claim stayed held, with
    /// cleanup unconfirmed, until the controller's deadline. Now the owner stops the reserved simulator and the
    /// backend takes the reservation back, through the same finish the adapter would have asked for.
    @Test func aRefusalBeforeAnyTestGivesTheReservationBack() throws {
        let ready = try prepared(Refusing(refusal: .init(reason: .adapter, detail: "authority clock unavailable")), journaled: true)
        defer { ArtifactTree.remove(ready.scratch) }
        #expect(refused(ready) == .adapter)
        let status = ready.executor.status
        #expect(status.adapterRefusal == "adapter" && status.adapterDetail == "authority clock unavailable")
        #expect(status.beforeAnyTest == true && status.cleanupConfirmed == true && status.verdict == nil)
        #expect(ready.bench.simulator.stopped == [udid(ready.binding)])
        #expect(ready.bench.coordinator.snapshot().records.map(\.state) == [.released])
        let attempt = try #require(ready.executor.attempts.attempts.first)
        #expect(attempt.outcome == .infrastructureInconclusive && attempt.cleanup == .confirmed && attempt.phase == .finished)
        #expect(!ready.executor.supervisor.report.quarantined)
        let journaled = try #require(ready.executor.supervisor.journaled.first)
        #expect(journaled.claim == .released && journaled.cleanup == .confirmed && journaled.processes.isEmpty)
        #expect(ready.bench.cache.snapshot().pinned.isEmpty)

        // Once a test process was recorded a test may have run: nothing is given back and the place stays held.
        let launched = try prepared(RecordThenRefuse(), journaled: true)
        defer { ArtifactTree.remove(launched.scratch) }
        #expect(refused(launched) == .adapter)
        #expect(launched.executor.status.beforeAnyTest == false && launched.executor.status.cleanupConfirmed == false)
        #expect(launched.bench.simulator.stopped.isEmpty && launched.bench.coordinator.snapshot().records.map(\.state) == [.admitted])
        #expect(launched.executor.supervisor.report.quarantined)
    }

    @Test func theRealOwnersAnswersCrossThePipeAndABrokenDialogueLeavesNothingAssumedFree() throws {
        let stand = try StandIn(), starts = Counter()
        try stand.reply(["kind": "ask", "question": "currentExecution"])
        try stand.reply(["kind": "ask", "question": "currentAdmission"])
        try stand.reply(["kind": "ask", "question": "finishExecution", "processExited": false])
        try stand.reply(raw: Data("not the contract\n".utf8))
        let child = stand.child(starts)
        let ready = try prepared(child)
        defer { ArtifactTree.remove(ready.scratch) }
        #expect(refused(ready) == .adapter && starts.count == 1 && stand.kept == 4)

        // The order as one line: this attempt's binding, this service's own identity and its two roots.
        let execute = try stand.owner(0)
        #expect(Set(execute.allKeys as? [String] ?? []) == ["api", "op", "binding", "localOwner", "roots"] && execute["op"] as? String == "execute")
        let ordered = try decoded(AdmissionBinding.self, execute["binding"]), ownedBy = try decoded(QualifiedProcessIdentity.self, execute["localOwner"])
        #expect(ordered == ready.binding && ownedBy == Fixture.localOwner)
        #expect(execute["roots"] as? [String: String] == ["arena": ready.bench.roots.arena.path, "evidence": ready.bench.roots.evidence.path])

        // The authorization: the seam's nine remote members, the Worker's remote location, and Core's own record
        // of this attempt as running and owned by this service.
        let answered = try stand.owner(1)
        let authorization = try #require(answered["authorization"] as? NSDictionary)
        #expect(Set(answered.allKeys as? [String] ?? []) == ["api", "op", "question", "authorization"] && answered["op"] as? String == "answer")
        #expect(Set(authorization.allKeys as? [String] ?? []) == ["authority", "envelope", "manifestDigest", "provenanceDigest", "manifest", "package", "location", "capabilities", "remoteEvidence"])
        #expect(try decoded(ArtifactRemoteEvidence.self, authorization["remoteEvidence"]) == ready.package.offer.remoteEvidence)
        let authority = try #require(authorization["authority"] as? NSDictionary)
        #expect(Set(authority.allKeys as? [String] ?? []) == ["policy", "snapshot"] && authorization["location"] as? String == "remote")
        let snapshot = try decoded(AttemptSnapshot.self, authority["snapshot"])
        let running = try #require(snapshot.attempts.first)
        #expect(running.assignment.identity == ready.order.attempt && running.assignment.owner == Fixture.localOwner && running.phase == .running)
        let policy = try decoded(AttemptPolicy.self, authority["policy"]), manifest = try decoded(ArtifactManifest.self, authorization["manifest"])
        let digest = try decoded(ArtifactDigest.self, authorization["manifestDigest"]), envelope = try decoded(RunEnvelope.self, authorization["envelope"])
        #expect(policy == AttemptPolicy() && manifest == ready.package.manifest && digest == ready.package.offer.manifestDigest && envelope == ready.order.envelope)
        let object = try #require(ready.bench.cache.lookup(ready.package.offer.manifestDigest))
        #expect(authorization["package"] as? String == object.package.path)

        // The claim is the lease backend's own reply line for this reservation, as text.
        let claimed = try stand.owner(2)
        let claim = try LeaseReply.decode(Data(try #require(claimed["claim"] as? String).utf8))
        #expect(claim.state == .granted && claim.udid == ready.binding.resource.localResourceID && claim.token != nil)
        // The adapter could not say its process left, so the owner held everything and said so.
        let finished = try stand.owner(3)
        let held = try json(line(["op": "answer", "question": "finishExecution", "cleanupConfirmed": false]))
        #expect(finished == held)
        #expect(ready.bench.simulator.stopped.isEmpty && ready.bench.coordinator.snapshot().records.map(\.state) == [.admitted])

        // The dialogue then broke. That is a failed run: unconfirmed, quarantined, the package still referenced.
        let status = ready.executor.status
        #expect(status.stage == .refused && status.refusal == "adapter" && status.cleanupConfirmed == false)
        let attempt = try #require(ready.executor.attempts.attempts.first)
        #expect(attempt.outcome == .infrastructureInconclusive && attempt.cleanup == .unconfirmed)
        #expect(ready.executor.supervisor.report.quarantined && ready.bench.cache.snapshot().pinned.count == 1)
        #expect(appears(stand.file("input-closed")))
    }

    // MARK: The enrolled owner (S-44)

    /// The adapter starts only for the service its owner enrolled. A replaced service binary is refused before
    /// anything starts, a plain repeat of the setup will not trust it, and only the owner's explicit renewal does.
    @Test func aReplacedServiceIsRefusedUntilItsOwnerExplicitlyRenews() throws {
        let scene = try OwnerScene()
        defer { scene.remove() }
        func refusal(_ owner: OwnerEnrolment) -> UnitAdapterFailure? {
            do { _ = try UnitExecutorChild.launch(toolRoot: scene.root, digest: { _ in UnitExecutorPin.sourceHash }, owner: { owner.standing() }); return nil }
            catch { return error as? UnitAdapterFailure }
        }
        // Not enrolled: nothing starts.
        #expect(refusal(scene.owner()) == .unavailable(.ownerNotEnrolled))
        #expect(try scene.owner().setup(renew: false) == .enrolled)
        #expect(refusal(scene.owner()) == nil)
        let enrolled = try scene.record(OwnerEnrolment.executionName)

        // The service binary is replaced in place: its digest drifts from the record.
        let replaced = try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/false"))
        try replaced.write(to: scene.host.executable)
        #expect(try OwnerEnrolment.sha256(scene.host.executable) != enrolled["owner_sha256"] as? String)
        #expect(scene.owner().standing() == .renewalRequired)
        #expect(refusal(scene.owner()) == .unavailable(.ownerChanged))
        // A plain setup refuses and changes nothing; the record still names the old binary.
        #expect(throws: OwnerEnrolment.Refusal.renewalRequired) { _ = try scene.owner().setup(renew: false) }
        #expect(try scene.record(OwnerEnrolment.executionName) as NSDictionary == enrolled as NSDictionary)
        // The same service moved to another path is the same refusal.
        let moved = scene.root.appendingPathComponent("Moved Service")
        try FileManager.default.copyItem(at: scene.host.executable, to: moved)
        #expect(refusal(scene.owner(scene.host(executable: moved))) == .unavailable(.ownerChanged))

        // An interrupted renewal leaves a service that may not execute: the old record is gone, the new one not yet written.
        let stop = OwnerSceneLog()
        #expect(throws: OwnerEnrolment.Refusal.storage) {
            _ = try scene.owner().setup(renew: true) { name in
                stop.add(name, false)
                if name == OwnerEnrolment.executionName { throw OwnerEnrolment.Refusal.storage }
            }
        }
        #expect(stop.calls == [[OwnerEnrolment.executionName, "idle"]])
        #expect(!FileManager.default.fileExists(atPath: scene.places.directory.appendingPathComponent(OwnerEnrolment.executionName).path))
        #expect(scene.owner().standing() == .notEnrolled)
        #expect(refusal(scene.owner()) == .unavailable(.ownerNotEnrolled))

        // The owner's explicit renewal trusts the replaced binary, and the adapter starts again.
        #expect(try scene.owner().setup(renew: true) == .enrolled)
        #expect(try scene.record(OwnerEnrolment.executionName)["owner_sha256"] as? String == (try OwnerEnrolment.sha256(scene.host.executable)))
        #expect(refusal(scene.owner()) == nil)
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: scene.host.executable)
        #expect(refusal(scene.owner()) == .unavailable(.ownerChanged))
        #expect(try scene.owner().setup(renew: true) == .renewed)
        #expect(refusal(scene.owner()) == nil)
        // A service binary that cannot be read is not the one the record names.
        let kept = scene.root.appendingPathComponent("kept-service")
        try FileManager.default.moveItem(at: scene.host.executable, to: kept)
        #expect(scene.owner().standing() == .renewalRequired)
        #expect(refusal(scene.owner()) == .unavailable(.ownerChanged))
        try FileManager.default.moveItem(at: kept, to: scene.host.executable)
        #expect(refusal(scene.owner()) == nil)
        // Records that name another Mac are not this owner's, and a renewal does not adopt them.
        try scene.write(OwnerEnrolment.executionName, try scene.execution(hardware: "ANOTHER-MAC"))
        #expect(refusal(scene.owner()) == .unavailable(.ownerNotEnrolled))
        #expect(throws: OwnerEnrolment.Refusal.foreignHost) { _ = try scene.owner().setup(renew: true) }
    }

    /// A first setup stopped part way leaves no execution record, so no partial set authorizes anything; running the
    /// setup again completes it.
    @Test func anInterruptedFirstSetupAuthorizesNothingUntilItIsRun() throws {
        let scene = try OwnerScene()
        defer { scene.remove() }
        for stopAt in [OwnerEnrolment.enrollmentName, OwnerEnrolment.admissionName, OwnerEnrolment.executionName] {
            #expect(throws: OwnerEnrolment.Refusal.storage) {
                _ = try scene.owner().setup(renew: false) { name in if name == stopAt { throw OwnerEnrolment.Refusal.storage } }
            }
            #expect(!FileManager.default.fileExists(atPath: scene.places.directory.appendingPathComponent(OwnerEnrolment.executionName).path))
            #expect(scene.owner().standing() == .notEnrolled)
            #expect(throws: UnitAdapterFailure.unavailable(.ownerNotEnrolled)) {
                _ = try UnitExecutorChild.launch(toolRoot: scene.root, digest: { _ in UnitExecutorPin.sourceHash }, owner: { scene.owner().standing() })
            }
        }
        // Nothing half-written is left behind under a record's name.
        let names = try FileManager.default.contentsOfDirectory(atPath: scene.places.directory.path)
        #expect(Set(names) == [OwnerEnrolment.enrollmentName, OwnerEnrolment.admissionName])
        #expect(try scene.owner().setup(renew: false) == .enrolled)
        #expect(scene.owner().standing() == .enrolled)
    }
}

/// Replay the pinned remote turns with the current authenticated assignment.
final class PairedChildReplay {
    private let stand: StandIn
    let runner: UnitExecutorChild
    private let starts = Counter()
    init(_ binding: AdmissionBinding, package: ArtifactPackageFixture.Package, storage: WorkerStorage) throws {
        stand = try StandIn()
        let turns = try Recorded.dialogue("remote")
        let name = binding.backendAttemptID.uuidString.lowercased()
        let directory = try #require(storage.evidence).appendingPathComponent(name)
        let arena = try #require(storage.arena).appendingPathComponent(name)
        let manifest = package.manifest, digest = package.offer.manifestDigest
        let receipt = ResultReceipt(attempt: binding.attempt, owner: Fixture.localOwner, manifestDigest: digest,
            candidateTree: manifest.candidateTree, plan: manifest.plan, configuration: manifest.configuration,
            environment: manifest.environment, parseState: .parsed, bundlePaths: manifest.partition.bundlePaths,
            tests: [Fixture.test("testOne()")])
        for turn in turns.adapter {
            var response = try #require(turn as? [String: Any])
            if response["binding"] != nil {
                response["binding"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(binding))
            }
            if var record = response["record"] as? [String: Any] {
                record["receipt"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt))
                record["manifestDigest"] = ["sha256": digest.sha256]
                record["provenanceDigest"] = ["sha256": package.offer.provenanceDigest.sha256]
                record["isolation"] = manifest.partition.bundlePaths
                record["resultDirectory"] = directory.path
                response["record"] = record
            }
            try stand.reply(recorded: response as NSDictionary)
        }
        let invocation: [String: Any] = [
            "xctestrun": arena.appendingPathComponent("Install/" + manifest.xctestrunPath).path,
            "simulator": binding.resource.localResourceID, "arena": arena.path,
            "result": directory.appendingPathComponent("test.xcresult").path,
            "configuration": manifest.configuration, "suites": manifest.partition.testIdentifiers
        ]
        try bytes(invocation).write(to: stand.file("recorded"))
        let selection: [String: Any] = ["manifestDigest": digest.sha256,
            "provenanceDigest": package.offer.provenanceDigest.sha256,
            "partition": manifest.partition.identifier, "isolation": manifest.partition.bundlePaths]
        try bytes(selection).write(to: stand.file("selection"))
        let script = StandIn.script.replacingOccurrences(of: "/bin/cat", with: """
        if [ "$n" = 6 ]; then
            case "$line" in *'"recorded":true'*) ;; *) exit 4 ;; esac
            /bin/mkdir -m 700 "$E" "$E/test.xcresult" || exit 4
            /bin/cp "$D/recorded" "$E/invocation.json"
            /bin/cp "$D/selection" "$E/selection.json"
            echo 'recorded result placeholder, not an Xcode result bundle' > "$E/test.xcresult/recorded.txt"
            echo 'recorded unit invocation' >> "$E/test.log"
        fi
        /bin/cat
        """)
        let launch = stand.launch(script, extra: ["E": directory.path])
        runner = UnitExecutorChild(open: { [starts] in starts.add(); return launch }, timeout: patience,
                                   checkLeader: StandIn.recordedLeader)
    }
    deinit { runner.close() }

    func verify(_ binding: AdmissionBinding, envelope: RunEnvelope, package: ArtifactPackageFixture.Package,
                object: ArtifactCacheObject) throws {
        #expect(starts.count == 1)
        #expect(try decoded(AdmissionBinding.self, stand.owner(0)["binding"]) == binding)
        let auth = try #require(stand.owner(1)["authorization"] as? NSDictionary)
        #expect(try decoded(RunEnvelope.self, auth["envelope"]) == envelope)
        #expect(try decoded(ArtifactRemoteEvidence.self, auth["remoteEvidence"]) == package.offer.remoteEvidence)
        #expect(auth["package"] as? String == object.package.path)
        #expect(try stand.owner(6)["recorded"] as? Bool == true)
    }
}
