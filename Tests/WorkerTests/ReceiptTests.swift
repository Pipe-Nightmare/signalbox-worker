import Foundation
import AppKit
import SignalboxCore
import Testing
@testable import SignalboxWorker

private typealias Fixture = UnitExecutionFixture
private typealias Bench = UnitExecutionFixture.Bench
private typealias Script = RecordedUnitRunner.Script
private typealias Package = ArtifactPackageFixture.Package

/// An owned scratch area. Every bench gets its own directory beneath it.
private final class Scratch {
    let root: String
    private var made = 0
    init() throws {
        // Storage roots must be canonical and BuildDrive is a link, so resolve it first.
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("BuildDrive/scratch").resolvingSymlinksInPath().path
        root = base + "/signalbox-receipt-tests-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
    deinit { ArtifactTree.remove(root) }
    func directory() throws -> String {
        made += 1
        let path = root + "/bench-" + String(made)
        guard mkdir(path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return path
    }
}
private func names(_ path: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted() }
/// Every regular file beneath a directory, by relative path, with its hash.
private func tree(_ path: String) -> [String: String] {
    var found: [String: String] = [:]
    guard let walker = FileManager.default.enumerator(atPath: path) else { return found }
    for case let relative as String in walker {
        var info = stat()
        if lstat(path + "/" + relative, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
           let bytes = FileManager.default.contents(atPath: path + "/" + relative) { found[relative] = EvidenceDigest.hex(bytes) }
    }
    return found
}
/// Replaces a file with a new one of the same name, so it keeps a single name.
private func rewrite(_ path: String, _ bytes: Data) throws {
    unlink(path)
    try bytes.write(to: URL(fileURLWithPath: path))
}
private var failing: Script {
    var script = Script(tests: [Fixture.test("testAdmitsOneSimulator()"), Fixture.test("testKeepsItsTicket()", .failed), Fixture.test("testRefusesAForeignRelease()")])
    script.exitCode = 1
    return script
}
private let pendingEverywhere = AggregateStanding(gate: .pending, landing: .pending, acceptance: .pending)

/// One attempt that ran to its end, with what it was ordered as and what came back.
private struct Finished {
    let bench: Bench
    let package: Package
    let binding: AdmissionBinding
    let order: PartitionOrder
    let result: PartitionResult
    var name: String { binding.backendAttemptID.uuidString.lowercased() }
    var directory: String { bench.roots.evidence.path + "/" + name }
    var collector: ResultCollector { ResultCollector(evidenceRoot: bench.roots.evidence) }
    func collect(_ limits: EvidenceLimits = EvidenceLimits()) throws -> EvidenceReceipt {
        try ResultCollector(evidenceRoot: bench.roots.evidence, limits: limits).collect(result, order: order)
    }
    func uploader(_ transport: any ReceiptTransport, _ limits: EvidenceLimits = EvidenceLimits()) -> ReceiptUploader {
        ReceiptUploader(transport: transport, evidenceRoot: bench.roots.evidence, limits: limits)
    }
    func moved(to directory: String) -> PartitionResult {
        PartitionResult(receipt: result.receipt, directory: URL(fileURLWithPath: directory), rawResult: result.rawResult, report: result.report)
    }
}
private func reference(_ receipt: EvidenceReceipt) throws -> String { EvidenceReceipt.reference(try receipt.header()) }

/// Loses the last byte of every piece on the way.
private final class LossyTransport: ItemReceiptTransport, @unchecked Sendable {
    let studio = RecordedStudio()
    func open(reference: String, header: Data) throws -> ReceiptHolding { try studio.open(reference: reference, header: header) }
    func send(_ chunk: ReceiptChunk) throws {
        try studio.send(.init(reference: chunk.reference, item: chunk.item, offset: chunk.offset, bytes: Data(chunk.bytes.dropLast()), last: chunk.last))
    }
    func commit(reference: String) throws -> ReceiptAnswer { try studio.commit(reference: reference) }
}

/// Serialized so this suite's file work does not crowd the timed checks in the suites beside it.
@Suite(.serialized) struct ReceiptTests {
    private func finish(_ scratch: Scratch, script: Script = .init(tests: Fixture.passing), binding: AdmissionBinding = Fixture.binding()) throws -> Finished {
        let bench = try Bench(root: try scratch.directory(), script: script)
        let package = try ArtifactPackageFixture.makePackage()
        #expect(try bench.admit(package) != nil)
        #expect(bench.ask(binding).state == .admitted)
        let order = Fixture.order(package, binding)
        return Finished(bench: bench, package: package, binding: binding, order: order, result: try bench.executor.execute(order))
    }
    /// Core's own reading of the receipt for a required partition whose current attempt is `current`.
    private func gate(_ done: Finished, _ receipt: EvidenceReceipt, current: AttemptIdentity, expected: [ResultTestIdentity]) -> ResultCompleteness {
        let manifest = done.package.manifest
        return ResultCompletenessPolicy.evaluate(.init(run: done.binding.attempt.run, candidateTree: manifest.candidateTree, plan: manifest.plan,
            required: [.init(manifest: manifest, manifestDigest: done.package.offer.manifestDigest, currentAttempt: current, expectedTests: expected)],
            authority: done.bench.executor.attempts, receipts: [receipt.result]))
    }

    // MARK: What a receipt binds

    @Test func aReceiptBindsTheAttemptTheAdmittedWorkAndWhatWasExpectedAndWhatRan() throws {
        let scratch = try Scratch()
        let done = try finish(scratch)
        let receipt = try done.collect()
        let offer = done.package.offer, manifest = done.package.manifest, attempt = done.binding.attempt
        #expect(receipt.api == "signalbox-worker-receipt-v1" && receipt.attempt == attempt)
        #expect(receipt.attempt.run.controller == AdmissionFixture.controller && receipt.attempt.run.controller.epoch == AdmissionFixture.controller.epoch)
        #expect(receipt.attempt.run.runID == attempt.run.runID && receipt.attempt.partitionID == manifest.partition.identifier && receipt.attempt.generation == 1)
        #expect(receipt.manifestDigest == offer.manifestDigest && receipt.provenanceDigest == offer.provenanceDigest)
        #expect(receipt.candidateTree == manifest.candidateTree && receipt.plan == manifest.plan && receipt.configuration == manifest.configuration)
        #expect(receipt.environment == manifest.environment && receipt.expected == manifest.partition)
        // The adapter's own Core receipt, word for word, and the identities a person looks for first.
        #expect(receipt.result == done.result.receipt && receipt.result.tests == Fixture.passing && receipt.result.owner == Fixture.localOwner)
        #expect(receipt.result.bundlePaths == manifest.partition.bundlePaths)
        #expect(receipt.failed.isEmpty && receipt.skipped == [Fixture.passing[3].identity])
        #expect(receipt.exitCode == 0 && receipt.observation == .testsPassed && receipt.doubts.isEmpty && receipt.cleanupConfirmed)
        #expect(receipt.complete && receipt.gaps.isEmpty && !receipt.fullGateProof && receipt.location == done.name)
        #expect(receipt.items.map(\.path) == ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult/recorded.txt"])
        #expect(receipt.items.map(\.kind) == [.record, .record, .log, .log, .rawResult])
        for item in receipt.items {
            let bytes = try Data(contentsOf: URL(fileURLWithPath: done.directory + "/" + item.path))
            #expect(item.sha256 == EvidenceDigest.hex(bytes) && item.bytes == bytes.count && !item.cut && item.sourceBytes == bytes.count && item.sourceSHA256 == item.sha256)
        }
        #expect(receipt.bytes(.rawResult) == receipt.items[4].bytes && receipt.bytes(.log) == receipt.items[2].bytes + receipt.items[3].bytes)

        // The same evidence gives the same bytes and so the same reference. Nothing in them is a path on this Mac.
        let header = try receipt.header()
        let again = try done.collect()
        let repeated = try again.header()
        #expect(again == receipt && repeated == header)
        #expect(try JSONDecoder().decode(EvidenceReceipt.self, from: header) == receipt)
        let text = String(decoding: header, as: UTF8.self)
        #expect(!text.contains(scratch.root) && !text.contains("/Users/") && !text.contains("/Volumes/") && text.contains("\"fullGateProof\":false"))
        #expect(EvidenceReceipt.reference(header).count == 64 && EvidenceReceipt.reference(header) == EvidenceDigest.hex(header))

        // Core's completeness policy takes the Core part as the current attempt's, and as stale for any other.
        let expected = Fixture.passing.map(\.identity)
        let current = gate(done, receipt, current: attempt, expected: expected)
        #expect(current.verdict == .passed && current.diagnostics.isEmpty && current.executedTests == 3 && current.skippedTests == 1)
        #expect(!current.authorizesWholeRunProof && !current.authorizesRemoteLanding)
        let stale = gate(done, receipt, current: .init(run: attempt.run, partitionID: attempt.partitionID, generation: 2), expected: expected)
        #expect(stale.verdict == .unableToVerify && stale.diagnostics.map(\.issue) == [.staleAttempt])
        // The Studio's expected set decides: a test it expected and the receipt lacks is not covered by a Worker's pass.
        let wider = gate(done, receipt, current: attempt, expected: expected + [Fixture.test("testTheStudioAlsoExpected()").identity])
        #expect(wider.verdict == .unableToVerify && wider.diagnostics.map(\.issue) == [.missingTests])
    }

    @Test func aFailureKeepsItsIdentitiesAndARunWithoutAResultIsNeverAPass() throws {
        let scratch = try Scratch()
        let failed = try finish(scratch, script: failing)
        let receipt = try failed.collect()
        #expect(receipt.observation == .testsFailed && receipt.exitCode == 1 && receipt.complete && receipt.result.tests.count == 3)
        #expect(receipt.failed == [Fixture.test("testKeepsItsTicket()").identity] && receipt.skipped.isEmpty)
        let judged = gate(failed, receipt, current: failed.binding.attempt, expected: failing.tests.map(\.identity))
        #expect(judged.verdict == .failed && judged.diagnostics.contains { $0.issue == .testFailure })

        // No test ran: every file is there, so collection is complete, and it is still not a pass.
        let empty = try finish(scratch, script: .init(tests: []))
        let nothing = try empty.collect()
        #expect(nothing.observation == .unableToVerify && nothing.exitCode == 2 && nothing.doubts.contains(.noTests) && nothing.result.tests.isEmpty)
        #expect(nothing.complete && nothing.items.count == 5 && nothing.failed.isEmpty)

        // A test process that never left: the evidence is kept and listed, and cleanup is not claimed.
        var stuck = Script(tests: Fixture.passing)
        stuck.processExited = false
        let held = try finish(scratch, script: stuck)
        let kept = try held.collect()
        #expect(kept.observation == .unableToVerify && !kept.cleanupConfirmed && kept.doubts.contains(.cleanup))
        #expect(kept.items.map(\.path) == ["invocation.json", "selection.json", "test.log", "test.xcresult/recorded.txt"] && kept.complete)
    }

    // MARK: Complete, or exactly why not

    @Test func missingOversizedUnsafeOrUnparsedEvidenceIsNamedAndNeverAPass() throws {
        struct Case {
            let name: String
            var script: Script?
            var limits = EvidenceLimits()
            var change: (String) throws -> Void = { _ in }
            let gaps: [EvidenceGap]
            var observation = ExecutionVerdict.unableToVerify
        }
        func limits(_ change: (inout EvidenceLimits) -> Void) -> EvidenceLimits { var limits = EvidenceLimits(); change(&limits); return limits }
        var unparseable = Script(tests: Fixture.passing), unextracted = Script(tests: Fixture.passing)
        unparseable.parseState = .unparseable; unextracted.parseState = .missing
        let cases: [Case] = [
            .init(name: "missing log", change: { unlink($0 + "/test.log") }, gaps: [.logMissing]),
            .init(name: "log over the adapter's bound", limits: limits { $0.logSourceBytes = 8 }, gaps: [.logOverBound]),
            .init(name: "unreadable log", change: { chmod($0 + "/test.log", 0) }, gaps: [.unsafeEntry]),
            .init(name: "missing raw result", change: { ArtifactTree.remove($0 + "/test.xcresult") }, gaps: [.rawResultMissing]),
            .init(name: "empty raw result", change: { unlink($0 + "/test.xcresult/recorded.txt") }, gaps: [.rawResultEmpty]),
            .init(name: "raw result that is a link", change: {
                ArtifactTree.remove($0 + "/test.xcresult")
                symlink("/private/etc", $0 + "/test.xcresult")
            }, gaps: [.unsafeEntry]),
            .init(name: "link inside the raw result", change: { symlink("/private/etc/hosts", $0 + "/test.xcresult/hosts") }, gaps: [.unsafeEntry]),
            .init(name: "second name inside the raw result", change: { link($0 + "/test.xcresult/recorded.txt", $0 + "/test.xcresult/twin") },
                  gaps: [.unsafeEntry, .rawResultEmpty]),
            .init(name: "unreadable file inside the raw result", change: { chmod($0 + "/test.xcresult/recorded.txt", 0) }, gaps: [.unsafeEntry, .rawResultEmpty]),
            .init(name: "unreadable directory inside the raw result", change: { mkdir($0 + "/test.xcresult/Data", 0) }, gaps: [.unsafeEntry]),
            .init(name: "pipe inside the raw result", change: { mkfifo($0 + "/test.xcresult/pipe", 0o600) }, gaps: [.unsafeEntry]),
            .init(name: "raw result over its byte bound", limits: limits { $0.rawResultBytes = 4 }, gaps: [.rawResultTooLarge]),
            .init(name: "raw result over its entry bound", limits: limits { $0.rawResultEntries = 1 }, change: {
                mkdir($0 + "/test.xcresult/Data", 0o700)
                try Data("second".utf8).write(to: URL(fileURLWithPath: $0 + "/test.xcresult/Data/second"))
            }, gaps: [.rawResultTooLarge]),
            .init(name: "missing adapter record", change: { unlink($0 + "/selection.json") }, gaps: [.recordMissing]),
            .init(name: "record over its bound", limits: limits { $0.recordBytes = 4 }, gaps: [.recordTooLarge]),
            .init(name: "unreadable record", change: { chmod($0 + "/invocation.json", 0) }, gaps: [.unsafeEntry]),
            .init(name: "unknown directory", change: { mkdir($0 + "/extra", 0o700) }, gaps: [.unsafeEntry]),
            .init(name: "unreadable attempt directory", change: { chmod($0, 0) }, gaps: [.unsafeEntry]),
            .init(name: "extraction could not read the result", script: unparseable, gaps: [.extractionUnparseable]),
            .init(name: "extraction found no result", script: unextracted, gaps: [.extractionMissing]),
            // A failure stays a failure beside a gap; it is never turned into anything else.
            .init(name: "failure beside a missing log", script: failing, change: { unlink($0 + "/test.log") }, gaps: [.logMissing], observation: .testsFailed),
        ]
        let scratch = try Scratch()
        for example in cases {
            let done = try finish(scratch, script: example.script ?? .init(tests: Fixture.passing))
            // What the executor read before the evidence was disturbed. Only the collector's reading narrows it.
            if example.script == nil { #expect(done.result.report.verdict == .testsPassed, "\(example.name)") }
            try example.change(done.directory)
            let receipt = try done.collect(example.limits)
            #expect(receipt.gaps == example.gaps, "\(example.name): \(receipt.gaps)")
            #expect(!receipt.complete && receipt.observation == example.observation && receipt.observation != .testsPassed, "\(example.name)")
            #expect(receipt.attempt == done.binding.attempt && !receipt.fullGateProof, "\(example.name)")
            // Nothing that was not read whole, as it stood, is listed.
            for item in receipt.items { #expect(tree(done.directory)[item.path] == item.sourceSHA256, "\(example.name): \(item.path)") }
            chmod(done.directory, 0o700)
        }
        #expect(Set(cases.flatMap(\.gaps)) == Set(EvidenceGap.allCases).subtracting([.location]))
    }

    @Test func aLogLongerThanItsBoundIsCutAroundAMarkerAndSaysSo() throws {
        let scratch = try Scratch()
        let done = try finish(scratch)
        let whole = Data(repeating: UInt8(ascii: "H"), count: 70_000) + Data(repeating: UInt8(ascii: "m"), count: 400_000)
            + Data(repeating: UInt8(ascii: "T"), count: 200_000)
        try rewrite(done.directory + "/test.log", whole)
        let receipt = try done.collect()
        let log = try #require(receipt.items.first { $0.path == "test.log" }), other = try #require(receipt.items.first { $0.path == "simulator-shutdown.log" })
        // A bounded log is the contract, so collection is still complete; the cut is stated with the whole log's size and hash.
        #expect(receipt.complete && receipt.observation == .testsPassed)
        #expect(log.cut && log.sourceBytes == 670_000 && log.sourceSHA256 == EvidenceDigest.hex(whole) && log.bytes <= 256 * 1024 && !other.cut)
        let evidence = try #require(AttemptEvidence(root: done.bench.roots.evidence, name: done.name))
        var sent = Data(), offsets: [Int] = [], lasts = 0, largest = 0
        try evidence.read(log, limits: EvidenceLimits()) { offset, bytes, last in
            offsets.append(offset); #expect(offset == sent.count)
            sent.append(bytes); lasts += last ? 1 : 0; largest = max(largest, bytes.count)
        }
        #expect(sent.count == log.bytes && EvidenceDigest.hex(sent) == log.sha256 && lasts == 1 && largest <= 65_536 && offsets.count == 4)
        #expect(sent.prefix(65_536).allSatisfy { $0 == UInt8(ascii: "H") } && sent.suffix(196_480).allSatisfy { $0 == UInt8(ascii: "T") })
        #expect(String(decoding: sent, as: UTF8.self).contains("\n[signalbox-worker: 407984 bytes left out here; the whole log stays on the Worker]\n"))
        // The whole log is still where it was.
        #expect(FileManager.default.contents(atPath: done.directory + "/test.log") == whole)

        // A bound smaller than the marker keeps only the beginning.
        var tiny = EvidenceLimits(); tiny.logKeptBytes = 16; tiny.logHeadBytes = 100
        let cut = AttemptEvidence.bounded(whole, limits: tiny)
        #expect(cut.prefix(8) == whole.prefix(8) && String(decoding: cut.dropFirst(8), as: UTF8.self).hasPrefix("\n[signalbox-worker: 669992 bytes left out here"))
        #expect(AttemptEvidence.bounded(Data("short".utf8), limits: tiny) == Data("short".utf8))
        // An empty log is one empty piece.
        try rewrite(done.directory + "/test.log", Data())
        let empty = try #require(try done.collect().items.first { $0.path == "test.log" })
        var pieces: [Bool] = []
        try evidence.read(empty, limits: EvidenceLimits()) { _, bytes, last in pieces.append(bytes.isEmpty && last) }
        #expect(empty.bytes == 0 && pieces == [true])
    }

    // MARK: Where evidence may be read from

    @Test func evidenceIsReadOnlyFromTheAttemptsOwnDirectoryAndNamesAreNeverCommands() throws {
        let scratch = try Scratch()
        let done = try finish(scratch)
        let root = done.bench.roots.evidence
        // A result is collected only for the attempt it finished as.
        #expect(throws: ResultCollector.Refusal.foreign) { try done.collector.collect(done.result, order: Fixture.order(done.package, Fixture.binding(2, generation: 2))) }
        var running = done.result.report
        running.stage = .running
        #expect(throws: ResultCollector.Refusal.foreign) {
            try done.collector.collect(.init(receipt: done.result.receipt, directory: done.result.directory, rawResult: done.result.rawResult, report: running), order: done.order)
        }

        // Anywhere but the attempt's own directory beneath the evidence root: nothing is read.
        let elsewhere = try scratch.directory() + "/" + done.name
        try FileManager.default.copyItem(atPath: done.directory, toPath: elsewhere)
        let alias = UUID().uuidString.lowercased(), shouting = UUID().uuidString
        #expect(symlink(done.directory, root.path + "/" + alias) == 0)
        try FileManager.default.copyItem(atPath: done.directory, toPath: root.path + "/not-a-reservation")
        try FileManager.default.copyItem(atPath: done.directory, toPath: root.path + "/" + shouting)
        var doubted = done.result.report
        doubted.doubts = [.location]; doubted.verdict = .unableToVerify
        let misplaced = [done.moved(to: elsewhere), done.moved(to: root.path + "/" + alias), done.moved(to: root.path + "/not-a-reservation"),
                         done.moved(to: root.path + "/" + shouting), done.moved(to: root.path + "/" + UUID().uuidString.lowercased()),
                         PartitionResult(receipt: done.result.receipt, directory: done.result.directory, rawResult: done.result.rawResult, report: doubted)]
        for result in misplaced {
            let receipt = try done.collector.collect(result, order: done.order)
            #expect(receipt.gaps == [.location] && receipt.items.isEmpty && receipt.location == nil && !receipt.complete && receipt.observation == .unableToVerify)
        }
        // An evidence root reached through a link is not the approved root.
        let linked = try scratch.directory() + "/evidence"
        #expect(symlink(root.path, linked) == 0)
        #expect(AttemptEvidence(root: URL(fileURLWithPath: linked), name: done.name) == nil)
        #expect(try ResultCollector(evidenceRoot: URL(fileURLWithPath: linked)).collect(done.moved(to: linked + "/" + done.name), order: done.order).gaps == [.location])

        let evidence = try #require(AttemptEvidence(root: root, name: done.name))
        #expect(try evidence.resolve("test.xcresult/recorded.txt") == done.directory + "/test.xcresult/recorded.txt")
        #expect(symlink(done.directory + "/test.xcresult", done.directory + "/shortcut") == 0)
        for bad in ["", "/etc/hosts", "../" + done.name + "/test.log", "test.xcresult/../test.log", "test.xcresult//recorded.txt", "./test.log",
                    "test.log/", "missing.txt", "a\u{0}b", "shortcut/recorded.txt", "shortcut"] {
            #expect(throws: EvidenceFailure.path, "\(bad)") { try evidence.resolve(bad) }
        }
        unlink(done.directory + "/shortcut")

        // Names that would be commands in a shell are names here: listed as they are, sent as they are, and nothing runs.
        let hostile = ["$(touch INJECTED)", "; touch INJECTED ;", "`touch INJECTED`", "a b|c>INJECTED", "-rf", "--help", "&& touch INJECTED"]
        for name in hostile { try Data(name.utf8).write(to: URL(fileURLWithPath: done.directory + "/test.xcresult/" + name)) }
        try Data("log".utf8).write(to: URL(fileURLWithPath: done.directory + "/$(touch INJECTED).log"))
        try Data("record".utf8).write(to: URL(fileURLWithPath: done.directory + "/; touch INJECTED"))
        let receipt = try done.collect()
        #expect(receipt.complete && receipt.observation == .testsPassed)
        #expect(Set(hostile.map { "test.xcresult/" + $0 }).isSubset(of: Set(receipt.items.map(\.path))))
        #expect(receipt.items.contains { $0.path == "$(touch INJECTED).log" && $0.kind == .log } && receipt.items.contains { $0.path == "; touch INJECTED" && $0.kind == .record })
        let studio = RecordedStudio()
        let sent = done.uploader(studio).upload(receipt)
        #expect(sent.stage == .held && sent.itemsSent == receipt.items.count)
        let held = studio.items(try reference(receipt))
        for name in hostile { #expect(held.values.contains(Data(name.utf8)), "\(name)") }
        for place in [scratch.root, FileManager.default.currentDirectoryPath, NSTemporaryDirectory(), NSHomeDirectory()] {
            #expect(!FileManager.default.fileExists(atPath: place + "/INJECTED"))
        }
        #expect(!(FileManager.default.subpaths(atPath: scratch.root) ?? []).contains { ($0 as NSString).lastPathComponent == "INJECTED" })

        // A link put where the raw result was, after collection, is not followed even to the same bytes.
        let swapped = try finish(scratch)
        let collected = try swapped.collect()
        #expect(rename(swapped.directory + "/test.xcresult", swapped.directory + "/kept.xcresult") == 0)
        #expect(symlink(swapped.directory + "/kept.xcresult", swapped.directory + "/test.xcresult") == 0)
        let fresh = RecordedStudio()
        let refused = swapped.uploader(fresh).upload(collected)
        #expect(refused.stage == .refused && refused.refusal == "evidenceChanged" && fresh.receipts.isEmpty)
    }

    // MARK: Sending

    @Test func sendingAgainChangesNothingAndNoAttemptIsEverReplaced() throws {
        let scratch = try Scratch()
        let done = try finish(scratch, script: failing)
        let receipt = try done.collect(), name = try reference(receipt)
        let studio = RecordedStudio()
        let uploader = done.uploader(studio)
        #expect(uploader.outbox.isEmpty)
        let first = uploader.upload(receipt)
        #expect(first.stage == .held && first.reference == name && first.attempt == done.binding.attempt && first.refusal == nil)
        #expect(first.itemsSent == 5 && first.bytesSent == receipt.items.reduce(0) { $0 + $1.bytes } && first.standing == pendingEverywhere)
        let header = try receipt.header()
        #expect(studio.receipts == [name] && studio.header(name) == header && studio.opens == 1)
        #expect(Set(studio.items(name).keys) == Set(receipt.items.map(\.sha256)))
        for item in receipt.items { #expect(studio.items(name)[item.sha256] == FileManager.default.contents(atPath: done.directory + "/" + item.path)) }

        // The same receipt again: the Studio is asked, nothing is sent, and it still holds one.
        let pieces = studio.sends
        let second = uploader.upload(receipt)
        #expect(second.stage == .held && second.itemsSent == 0 && second.bytesSent == 0 && second.standing == pendingEverywhere)
        #expect(studio.sends == pieces && studio.receipts == [name] && studio.opens == 2 && uploader.outbox == [second])
        // What the Studio keeps is the failure, with its failed test.
        let kept = try JSONDecoder().decode(EvidenceReceipt.self, from: try #require(studio.header(name)))
        #expect(kept == receipt && kept.observation == .testsFailed && kept.failed == [Fixture.test("testKeepsItsTicket()").identity])

        // A different receipt for the attempt already reported is refused, and the first stays everywhere.
        try rewrite(done.directory + "/simulator-shutdown.log", Data("rewritten after the attempt was reported\n".utf8))
        let later = try done.collect()
        let laterName = try reference(later)
        #expect(laterName != name && later.attempt == receipt.attempt)
        let third = uploader.upload(later)
        #expect(third.stage == .refused && third.refusal == "attemptAlreadyReported" && third.itemsSent == 0)
        #expect(uploader.outbox == [second] && studio.receipts == [name] && studio.header(laterName) == nil && studio.sends == pieces)
        // Another uploader, as after a restart, is told by the Studio that it already holds the first.
        let restarted = done.uploader(studio).upload(receipt)
        #expect(restarted.stage == .held && restarted.itemsSent == 0 && studio.sends == pieces && studio.receipts == [name])

        // An attempt that could not be verified and a later generation of the same partition are both kept.
        let early = try finish(scratch, script: .init(tests: []))
        let inconclusive = try early.collect()
        let both = RecordedStudio()
        let outbox = early.uploader(both)
        #expect(outbox.upload(inconclusive).stage == .held)
        early.bench.runner.rescript(.init(tests: Fixture.passing))
        let next = Fixture.binding(2, generation: 2), order = Fixture.order(early.package, next)
        #expect(early.bench.ask(next).state == .admitted)
        let passed = try ResultCollector(evidenceRoot: early.bench.roots.evidence).collect(try early.bench.executor.execute(order), order: order)
        #expect(passed.observation == .testsPassed && passed.attempt.generation == 2)
        #expect(outbox.upload(passed).stage == .held)
        let references = [try reference(inconclusive), try reference(passed)]
        #expect(outbox.outbox.map(\.reference) == references && outbox.outbox.map(\.attempt?.generation) == [1, 2] && both.receipts == references)
        #expect(try JSONDecoder().decode(EvidenceReceipt.self, from: try #require(both.header(references[0]))).observation == .unableToVerify)
        #expect(names(early.directory) == ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"])
    }

    @Test func anInterruptedUploadKeepsTheEvidenceAndCarriesOnWithWhatIsMissing() throws {
        let scratch = try Scratch()
        let done = try finish(scratch)
        let receipt = try done.collect(), name = try reference(receipt), before = tree(done.directory)
        #expect(before.count == 5)
        let studio = RecordedStudio()
        studio.drop(after: 2)
        let uploader = done.uploader(studio)
        let cut = uploader.upload(receipt)
        #expect(cut.stage == .interrupted && cut.itemsSent == 2 && cut.refusal == nil && cut.standing == AggregateStanding() && cut.reference == name)
        #expect(studio.receipts.isEmpty && studio.items(name).count == 2 && tree(done.directory) == before && uploader.outbox == [cut])
        // The Studio stays away: still interrupted, nothing more sent, nothing lost.
        let again = uploader.upload(receipt)
        #expect(again.stage == .interrupted && again.itemsSent == 0 && studio.sends == 2 && tree(done.directory) == before)
        // It comes back: only the three items it does not hold are sent.
        studio.drop(after: nil)
        let resumed = uploader.upload(receipt)
        #expect(resumed.stage == .held && resumed.itemsSent == 3 && studio.sends == 5 && studio.receipts == [name] && uploader.outbox == [resumed])
        #expect(resumed.standing == pendingEverywhere && tree(done.directory) == before)
        // Once the Studio has said it holds a receipt, a later failure to reach it does not unsay that.
        studio.drop(after: 0)
        #expect(uploader.upload(receipt).stage == .held && studio.receipts == [name])

        // A Studio that cannot be reached at all.
        let down = RecordedStudio()
        down.drop(after: 0)
        let unreached = done.uploader(down).upload(receipt)
        #expect(unreached.stage == .interrupted && unreached.itemsSent == 0 && down.opens == 0 && down.receipts.isEmpty && tree(done.directory) == before)

        // Bytes lost on the way are not held as the item, so the Studio refuses to keep the receipt.
        let lossy = LossyTransport()
        let short = done.uploader(lossy).upload(receipt)
        #expect(short.stage == .refused && short.refusal == "evidenceIncomplete" && lossy.studio.receipts.isEmpty && lossy.studio.items(name).isEmpty)
        #expect(tree(done.directory) == before)

        // Small pieces: every item still arrives whole.
        var small = EvidenceLimits(); small.chunkBytes = 7
        let pieced = RecordedStudio()
        #expect(done.uploader(pieced, small).upload(receipt).stage == .held && pieced.sends > 5)
        for item in receipt.items { #expect(pieced.items(name)[item.sha256] == FileManager.default.contents(atPath: done.directory + "/" + item.path)) }

        // A receipt larger than a receipt may be is not offered.
        var narrow = EvidenceLimits(); narrow.headerBytes = 64
        let unasked = RecordedStudio()
        let narrowUploader = done.uploader(unasked, narrow)
        let oversized = narrowUploader.upload(receipt)
        #expect(oversized.stage == .refused && oversized.refusal == "headerTooLarge" && unasked.opens == 0 && narrowUploader.outbox == [oversized])

        // A receipt whose evidence was never read has only itself to send.
        let nowhere = try done.collector.collect(done.moved(to: scratch.root + "/" + done.name), order: done.order)
        let bare = RecordedStudio()
        let alone = done.uploader(bare).upload(nowhere)
        #expect(alone.stage == .held && alone.itemsSent == 0 && bare.sends == 0 && bare.receipts.count == 1)

        // Evidence that changed after collection is not sent as that receipt: rewritten, shortened, or gone.
        for change in ["rewritten", "shortened", "removed", "log rewritten"] {
            let other = try finish(scratch)
            let collected = try other.collect()
            switch change {
            case "rewritten": try rewrite(other.directory + "/test.xcresult/recorded.txt", Data(repeating: 0x41, count: collected.items[4].bytes))
            case "shortened": try rewrite(other.directory + "/test.xcresult/recorded.txt", Data("short".utf8))
            case "removed": unlink(other.directory + "/invocation.json")
            default: try rewrite(other.directory + "/test.log", Data("another log\n".utf8))
            }
            let untouched = RecordedStudio()
            let refused = other.uploader(untouched).upload(collected)
            #expect(refused.stage == .refused && refused.refusal == "evidenceChanged" && untouched.receipts.isEmpty, "\(change)")
            #expect(UploadRefusal.allCases.map(\.rawValue).contains(try #require(refused.refusal)))
        }
        #expect(UploadRefusal.allCases.count == 5)
    }

    // MARK: What a person sees

    @Test @MainActor func theStudiosWordIsRepeatedAndNeverWorkedOutFromTheTests() throws {
        let scratch = try Scratch()
        func texts(_ receipt: EvidenceReceipt, _ upload: UploadReport?, _ language: String = "en") -> [String] {
            AttemptDetailView.evidence(receipt, upload, language: language).map(\.text)
        }
        // A status this Worker does not know is unknown, never the nearest one it does.
        let heard = try JSONDecoder().decode(AggregateStanding.self, from: Data(#"{"gate":"passed-ish","landing":"pending","acceptance":"reached"}"#.utf8))
        #expect(heard == AggregateStanding(gate: .unknown, landing: .pending, acceptance: .reached))
        #expect(try JSONDecoder().decode(AggregateStanding.self, from: JSONEncoder().encode(pendingEverywhere)) == pendingEverywhere)
        let nothing = AggregateStanding()
        #expect([nothing.gateLabel, nothing.landingLabel, nothing.acceptanceLabel] == ["Gate status unknown", "Landing status unknown", "Acceptance status unknown"])
        let standingLabels = AggregateStanding.gateLabels + AggregateStanding.landingLabels + AggregateStanding.acceptanceLabels
        #expect(Set(standingLabels).count == 12 && Set(standingLabels).isDisjoint(with: ExecutionVerdict.allCases.map(\.label)))

        // Tests passed, and nothing else is claimed: before any upload the gate, landing and acceptance are unknown.
        let done = try finish(scratch)
        let receipt = try done.collect()
        let unsent = texts(receipt, nil)
        // Since S-52 the files, sizes and counts are said once elsewhere: the tests above, the files under Details.
        #expect(unsent == ["Evidence complete", "Receipt not sent", "Gate status unknown", "Landing status unknown", "Acceptance status unknown"])
        #expect(done.result.report.verdict == .testsPassed && !unsent.contains("Gate passed") && !unsent.contains("Landed") && !unsent.contains("Accepted"))
        // The Studio holds it and says each is pending, or says otherwise; the Worker repeats exactly that.
        let studio = RecordedStudio()
        let uploader = done.uploader(studio)
        let held = uploader.upload(receipt)
        let name = try reference(receipt)
        #expect(Array(texts(receipt, held).suffix(4)) == ["Studio holds the receipt", "Gate pending", "Landing pending", "Acceptance pending"])
        #expect(AttemptDetailView.details(done.result.report, receipt, held, language: "en").map(\.text).contains("Receipt reference: " + name))
        studio.say(.init(gate: .reached, landing: .pending, acceptance: .unknown))
        let told = uploader.upload(receipt)
        #expect(told.standing == AggregateStanding(gate: .reached, landing: .pending, acceptance: .unknown))
        #expect(Array(texts(receipt, told).suffix(3)) == ["Gate passed", "Landing pending", "Acceptance status unknown"])
        studio.say(.init(gate: .notReached, landing: .notReached, acceptance: .notReached))
        #expect(Array(texts(receipt, uploader.upload(receipt)).suffix(3)) == ["Gate not passed", "Not landed", "Not accepted"])
        studio.say(.init(gate: .reached, landing: .reached, acceptance: .reached))
        #expect(Array(texts(receipt, uploader.upload(receipt)).suffix(3)) == ["Gate passed", "Landed", "Accepted"])
        // An interrupted upload has heard nothing.
        let away = RecordedStudio()
        away.drop(after: 1)
        #expect(Array(texts(receipt, done.uploader(away).upload(receipt)).suffix(4))
                == ["Upload interrupted — evidence kept on this Mac", "Gate status unknown", "Landing status unknown", "Acceptance status unknown"])

        // Failures stay in view, each by name, and more than the view lists are counted.
        // The attempt and its receipt name the same failure, and it is said once (S-52).
        let failed = try finish(scratch, script: failing)
        let failedReceipt = try failed.collect()
        let failure = AttemptDetailView.outcome(failed.result.report, failedReceipt, language: "en").map(\.text)
        #expect(failure.filter { $0 == "Fixture.app · FixtureTests/testKeepsItsTicket()" }.count == 1 && texts(failedReceipt, nil).contains("Evidence complete"))
        #expect(!texts(failedReceipt, nil).contains { $0.contains("testKeepsItsTicket") || $0.contains("failed test") })
        var crowd = Script(tests: (0..<12).map { Fixture.test("testNumber\($0)()", .failed) })
        crowd.exitCode = 1
        let crowded = try finish(scratch, script: crowd)
        let many = AttemptDetailView.outcome(crowded.result.report, try crowded.collect(), language: "en").map(\.text)
        #expect(many.contains("12 tests run · 0 passed · 12 failed") && many.contains("+4") && many.filter { $0.hasPrefix("Fixture.app · FixtureTests/testNumber") }.count == AttemptDetailView.shownFailures)
        // A gap is named, a cut log says so, and a refusal shows its code.
        let gapped = try finish(scratch)
        try rewrite(gapped.directory + "/test.log", Data(repeating: 0x2e, count: 300_000))
        unlink(gapped.directory + "/selection.json")
        let partial = try gapped.collect()
        let lines = texts(partial, nil)
        #expect(partial.items[2].cut && partial.items[2].path == "test.log")
        #expect(lines.prefix(2) == ["Evidence inconclusive", "Evidence gaps: recordMissing"] && partial.observation == .unableToVerify)
        #expect(AttemptDetailView.details(gapped.result.report, partial, nil, language: "en").map(\.text)
                .contains("test.log · " + AttemptDetailView.count("%lld bytes", partial.items[2].bytes, "en") + " · Cut to its bound"))
        let refused = done.uploader(LossyTransport()).upload(receipt)
        let turnedAway = texts(receipt, refused)
        #expect(turnedAway.contains("Receipt refused") && turnedAway.contains("evidenceIncomplete") && Array(turnedAway.suffix(3)) == Array(unsent.suffix(3)))
        #expect(Set(UploadStage.allCases.map(AttemptDetailView.symbol)).count == 6 && Set(AggregateStanding.State.allCases.map(AttemptDetailView.symbol)).count == 4)
    }

    @Test @MainActor func receiptLabelsAndCountsCoverEveryLocaleAndFixturesRenderAndExport() async throws {
        let scratch = try Scratch()
        let root = URL(fileURLWithPath: scratch.root, isDirectory: true)
        let heading = "Fixture — recorded invocation and stand-in Studio, no Xcode run or upload"
        let labels = ["Evidence receipt", "Evidence complete", "Evidence inconclusive", "Evidence gaps", "Cut to its bound", "Receipt reference", heading]
            + UploadStage.allCases.map(\.label) + AggregateStanding.gateLabels + AggregateStanding.landingLabels + AggregateStanding.acceptanceLabels
        #expect(Set(labels).count == 25 && labels.count == 25)
        let counts = ["%lld raw result files", "%lld bytes", "%lld failed tests", "%lld skipped tests"]
        for language in WorkerStrings.languages {
            for label in labels {
                #expect(!WorkerStrings.text(label, language).isEmpty)
                if language != "en" { #expect(WorkerStrings.text(label, language) != label, "\(language): \(label)") }
            }
            // Every count is in the language's own words and its own plural forms.
            for key in counts {
                let one = AttemptDetailView.count(key, 1, language), two = AttemptDetailView.count(key, 2, language)
                #expect(one.contains("1") && two.contains("2") && !one.contains("%") && !two.contains("%") && !one.contains("lld"), "\(language): \(key)")
                // Spanish says "bytes" as English does.
                if language != "en", key != "%lld bytes" { #expect(two != AttemptDetailView.count(key, 2, "en"), "\(language): \(key)") }
                if language != "ja" { #expect(one.replacingOccurrences(of: "1", with: "") != two.replacingOccurrences(of: "2", with: ""), "\(language): \(key)") }
            }
        }
        #expect(AttemptDetailView.count("%lld failed tests", 1, "en") == "1 failed test" && AttemptDetailView.count("%lld failed tests", 2, "en") == "2 failed tests")
        #expect(AttemptDetailView.count("%lld failed tests", 0, "en") == "0 failed tests")
        #expect(AttemptDetailView.count("%lld failed tests", 1, "de") == "1 fehlgeschlagener Test" && AttemptDetailView.count("%lld failed tests", 3, "de") == "3 fehlgeschlagene Tests")
        #expect(AttemptDetailView.count("%lld failed tests", 1, "es") == "1 prueba fallida" && AttemptDetailView.count("%lld failed tests", 5, "es") == "5 pruebas fallidas")
        // French counts nothing as one.
        #expect(AttemptDetailView.count("%lld failed tests", 0, "fr") == "0 test échoué" && AttemptDetailView.count("%lld failed tests", 2, "fr") == "2 tests échoués")
        #expect(AttemptDetailView.count("%lld failed tests", 1, "ja") == "失敗したテスト 1 件" && AttemptDetailView.count("%lld bytes", 2, "ja") == "2 バイト")
        #expect(AttemptDetailView.count("%lld raw result files", 2, "de") == "2 Dateien im Rohergebnis" && AttemptDetailView.count("%lld skipped tests", 1, "fr") == "1 test ignoré")

        // Every fixture renders and every language renders, one of each at a time.
        #expect(ReceiptFixture.names == ["delivered", "failed", "zero-tests", "interrupted", "repeated"] && ReceiptFixture.names.count == WorkerStrings.languages.count)
        var replays: [String: ReceiptFixture.Replay] = [:]
        let kept = ["invocation.json", "selection.json", "simulator-shutdown.log", "test.log", "test.xcresult"]
        for (index, (name, language)) in zip(ReceiptFixture.names, WorkerStrings.languages).enumerated() {
            let replay = try ReceiptFixture.run(name, scratch: root)
            replays[name] = replay
            let image = try #require(NSBitmapImageRep(data: NativeReceiptCapture.png(replay: replay, language: language, dark: index % 2 == 1)))
            #expect(image.pixelsWide == 880 && image.pixelsHigh > 700)
            // A replay says what it is and carries no path on this Mac, and no backend token.
            let exported = String(decoding: try JSONEncoder().encode(replay), as: UTF8.self)
            #expect(!exported.contains(scratch.root) && !exported.contains("/Users/") && !exported.contains("/Volumes/") && !exported.contains("00000000-0000-0000-0000-000000000001"))
            #expect(replay.label == "recorded invocation and a stand-in Studio, not an Xcode run or a real upload")
            #expect(!replay.executionEnabled && !replay.xcodeInvoked && !replay.studioContacted && !replay.receipt.fullGateProof && replay.leftovers.isEmpty)
            // Whatever became of the upload, the evidence is where the attempt left it.
            #expect(replay.evidenceKept == kept && replay.upload == replay.uploads.last)
            await Task.yield()
        }
        let delivered = try #require(replays["delivered"]), failed = try #require(replays["failed"]), zero = try #require(replays["zero-tests"])
        let interrupted = try #require(replays["interrupted"]), repeated = try #require(replays["repeated"])
        #expect(delivered.report.verdict == .testsPassed && delivered.receipt.observation == .testsPassed && delivered.receipt.complete)
        #expect(delivered.upload.stage == .held && delivered.upload.standing == pendingEverywhere && delivered.studioItems == 5)
        #expect(delivered.studioReceipts == [try #require(delivered.upload.reference)] && delivered.uploads.count == 1)
        #expect(failed.receipt.observation == .testsFailed && failed.receipt.failed.count == 1 && failed.upload.stage == .held && failed.studioReceipts.count == 1)
        #expect(zero.receipt.observation == .unableToVerify && zero.receipt.result.tests.isEmpty && zero.receipt.complete && zero.upload.stage == .held)
        #expect(interrupted.upload.stage == .interrupted && interrupted.studioReceipts.isEmpty && interrupted.studioItems == 2 && interrupted.upload.standing == AggregateStanding())
        #expect(repeated.uploads.map(\.stage) == [.held, .held] && repeated.uploads.map(\.itemsSent) == [5, 0] && repeated.studioReceipts.count == 1)

        // The view on its own: with a receipt it says more than without one, in any language.
        let plain = try #require(NSBitmapImageRep(data: NativePairingCapture.render(AttemptDetailView(report: failed.report, language: "ja").frame(width: 440))))
        let full = try #require(NSBitmapImageRep(data: NativePairingCapture.render(
            AttemptDetailView(report: failed.report, language: "ja", receipt: failed.receipt, upload: failed.upload).frame(width: 440))))
        #expect(full.pixelsHigh > plain.pixelsHigh + 200)

        let options = try WorkerOptions.parse(["--receipt-fixture", "delivered", "--receipt-scratch", scratch.root])
        #expect(options.receiptFixture == "delivered" && options.receiptScratch == scratch.root)
        for arguments in [["--receipt-fixture", "live", "--receipt-scratch", scratch.root], ["--receipt-fixture", "delivered"],
                          ["--receipt-scratch", scratch.root], ["--receipt-fixture", "delivered", "--receipt-scratch", "relative"]] {
            #expect(throws: WorkerOptions.Invalid.self) { try WorkerOptions.parse(arguments) }
        }
        try WorkerOptions.parse(["--receipt-fixture", "interrupted", "--receipt-scratch", scratch.root, "--capture", "/dev/null", "--state", "/dev/null"]).export()
        try WorkerOptions.parse(["--receipt-fixture", "failed", "--receipt-scratch", scratch.root, "--language", "de", "--appearance", "dark", "--capture", "/dev/null"]).export()
        #expect(throws: (any Error).self) {
            try WorkerOptions.parse(["--receipt-fixture", "delivered", "--receipt-scratch", scratch.root + "/missing", "--capture", "/dev/null"]).export()
        }
        #expect(throws: Fixture.Invalid.self) { try ReceiptFixture.run("live", scratch: root) }
        #expect(throws: Fixture.Invalid.self) { try ReceiptFixture.run("delivered", scratch: URL(fileURLWithPath: scratch.root + "/missing")) }
        #expect(names(scratch.root).isEmpty)
    }
}

extension ReceiptTests {
    @Test func nativeStreamBoundsChunksAndRejectsUnsupportedPaths() throws {
        let scratch = try Scratch()
        let done = try finish(scratch)
        let evidence = try #require(AttemptEvidence(root: done.bench.roots.evidence, name: done.name))
        let directory = done.directory + "/test.xcresult/"
        try rewrite(directory + "recorded.txt", Data(repeating: 7, count: 65_536))
        try rewrite(directory + "A", Data())
        let source = try NativeResultStream(evidence: evidence, items: done.collect().items, limits: .init())
        var pieces = [Data]()
        try source.raw { pieces.append($0) }
        #expect(pieces.map(\.count) == [65_536, 41])
        #expect(pieces.first?.prefix(19) == Data("SBXR0001".utf8) + Data([0, 1]) + Data(repeating: 0, count: 8) + Data("A".utf8))
        try rewrite(directory + "bad:name", Data())
        let invalid = try NativeResultStream(evidence: evidence, items: done.collect().items, limits: .init())
        #expect(throws: EvidenceFailure.path) { try invalid.raw { _ in } }
    }

    @Test @MainActor func failedOrderResumesAtTheAuthenticatedCheckpoint() async throws {
        try await UnitExecutionTests().exerciseReceipts()
    }

    @MainActor private static func waitFor(_ ready: () -> Bool) async throws {
        for _ in 0..<1000 {
            if ready() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
    }

    @MainActor static func awaitStage(_ stage: UploadStage, _ supervisor: AuthoritySupervisor) async throws {
        try await waitFor { supervisor.keptReceipts.first?.stage == stage }
        #expect(supervisor.keptReceipts.count == 1)
        #expect(supervisor.keptReceipts.first?.standing == AggregateStanding())
    }

    @MainActor static func inspectFailure(_ service: ServiceAuthority, lane: ProductLane,
        connection: ControllerConnection, dialer: ControllerFixtureDialer, store: PairingStore, worker: WorkerIdentity,
        order: UnitOrder, key: UUID, result: PartitionResult, change: Bool, reject: Bool, disconnect: Bool) async throws {
        let authority = try #require(service.supervisor)
        let session = order.acknowledgement.session
        let original = tree(result.directory.path)
        func offer(_ source: ControllerFixtureDialer) async throws -> Data {
            try await waitFor { source.first().frames().contains { $0.operation.kind == .evidenceOffer } }
            return try ControlFrameCodec.encode(#require(source.first().frames().last))
        }
        func acknowledge(_ reply: EvidenceAcknowledgement, _ link: ControllerConnection,
                         _ source: ControllerFixtureDialer, _ target: ProductLane) async throws {
            source.first().feed(try ControlFrameCodec.encode(.init(version: .init(minor: 6), requestID: UUID(),
                                                                   operation: .evidenceAcknowledgement(reply))))
            let frame = try await link.receiveControl()
            let routed = try target.route(frame, capabilities: nil)
            #expect(routed)
        }
        func chunk(_ source: ControllerFixtureDialer) async throws -> Data {
            try await waitFor { source.last().bulkIsHeld() }
            let bytes = try #require(source.last().bulkWrites().first)
            try #require(bytes.count > 4)
            #expect(bytes.prefix(4).reduce(0) { $0 * 256 + Int($1) } == bytes.count - 4)
            source.last().releaseBulk()
            return Data(bytes.dropFirst(4))
        }
        let request = try await offer(dialer)
        var studio = try EvidenceExchange(request: request, orderID: key, order: order,
                                           environment: result.receipt.environment)
        let raw = studio.offer.result
        // Cross-checked with the verifier's independent native result serializer.
        #expect(raw.digest.sha256 == "538103f4eccdde11df9f9c58245f16a93c6fa6d8d0b51eed2cd1df24d58454ee")
        #expect(studio.offer.receipt == result.receipt)
        #expect(studio.offer.receipt.tests.first?.outcome == .failed)
        var studioAuthority = try AttemptAuthority(controller: session.controller)
        let id = order.binding.attempt
        let assignment = AttemptAssignment(identity: id, owner: result.receipt.owner)
        for action in [AttemptAction.heartbeat(worker.machine), .assign(assignment), .start(id)] {
            let transition = studioAuthority.apply(.init(atNanoseconds: 1, action: action))
            try #require(transition.rejection == nil)
        }
        let start = try studio.checkpoint(request: request, from: session, authority: studioAuthority.snapshot)
        let before = authority.journaled
        dialer.first().feed(try ControlFrameCodec.encode(.init(version: .init(minor: 3), requestID: UUID(),
            operation: .renewAttempt(id, sequence: 2))))
        _ = try await lane.route(connection.receiveControl(), capabilities: nil, service: service)
        #expect(authority.journaled == before)
        #expect(start.reply.offset == 0 && start.receipt == nil)
        try await acknowledge(start.reply, connection, dialer, lane)
        let bytes = try await chunk(dialer)
        #expect(bytes.count == 86)
        try studio.append(path: raw.path, at: 0, bytes: bytes, session: session)
        if reject {
            // A genuine checkpoint, but for the wrong prefix.
            try await acknowledge(start.reply, connection, dialer, lane)
        } else {
            // The Studio has the raw stream, but its acknowledgement is lost.
            lane.cancel()
            connection.close()
        }
        try await awaitStage(.interrupted, authority)
        #expect(original == tree(result.directory.path))
        let reference = try #require(authority.keptReceipts.first?.reference)
        let header = try #require(authority.keptHeader(reference))
        let receipt = try JSONDecoder().decode(EvidenceReceipt.self, from: header)
        #expect(!receipt.fullGateProof && receipt.observation == .testsFailed)
        if reject { return }

        if change {
            try rewrite(result.rawResult.path + "/recorded.txt", Data(repeating: 0, count: 56))
        }
        let fresh = ControllerFixtureDialer()
        fresh.controlBytes = Data()
        let link = ControllerConnection(store: store, dialer: fresh, worker: worker)
        try await link.reconnect(.init(host: "fixture.invalid", port: 4433))
        defer { link.close() }
        let next = try link.productLane(cache: nil)
        defer { next.cancel() }
        let renewed = ProductSession(controller: session.controller, presentationID: UUID(), worker: worker.machine)
        fresh.first().feed(try ControlFrameCodec.encode(.init(version: .init(minor: 3), requestID: renewed.presentationID,
            operation: .presentController(renewed.controller))))
        _ = try await next.route(link.receiveControl(), capabilities: nil, service: service)
        if change {
            try await awaitStage(.refused, authority)
            #expect(authority.keptReceipts.first?.refusal == UploadRefusal.evidenceChanged.rawValue)
            #expect(fresh.first().frames().isEmpty && fresh.last().bulkWrites().isEmpty)
            #expect(authority.keptHeader(reference) == header)
            return
        }
        let reoffered = try await offer(fresh)
        #expect(reoffered == request)
        if disconnect {
            // The real Studio drops the attempt and discards unpublished intake on
            // a link loss. Even retaining the staged bytes cannot defeat that fence.
            let lost = studioAuthority.apply(.init(atNanoseconds: 2, action: .disconnect(worker.machine)))
            try #require(lost.rejection == nil)
            #expect(throws: EvidenceRejection.fenced) {
                try studio.checkpoint(request: reoffered, from: renewed, authority: lost.snapshot)
            }
            next.cancel()
            link.close()
            try await awaitStage(.interrupted, authority)
            #expect(fresh.last().bulkWrites().isEmpty && authority.keptHeader(reference) == header)
            #expect(original == tree(result.directory.path))
            print("PAIRED_RECEIPT Studio disconnect fenced checkpoint, no resumed bytes, evidence retained")
            return
        }
        let prefix = try studio.checkpoint(request: reoffered, from: renewed, authority: studioAuthority.snapshot)
        #expect(prefix.reply.offset == raw.byteCount && prefix.receipt == nil)
        try await acknowledge(prefix.reply, link, fresh, next)
        let log = try await chunk(fresh)
        #expect(log == Data("recorded invocation: no Xcode process was started\n".utf8))
        try studio.append(path: studio.offer.log.path, at: prefix.reply.offset, bytes: log, session: renewed)
        let final = try studio.checkpoint(request: reoffered, from: renewed, authority: studioAuthority.snapshot)
        #expect(final.receipt == result.receipt)
        try await acknowledge(final.reply, link, fresh, next)
        try await awaitStage(.held, authority)
        #expect(authority.keptReceipts.first?.bytesSent == log.count)
        #expect(fresh.last().bulkWrites().count == 1)
        #expect(original == tree(result.directory.path))
        print("PAIRED_RECEIPT failed partition", key, "raw", raw.digest.sha256, "interrupted and resumed at",
              prefix.reply.offset, "log", log.count, "final", final.reply.offset, "held, unchanged, no gate proof")
    }
}
