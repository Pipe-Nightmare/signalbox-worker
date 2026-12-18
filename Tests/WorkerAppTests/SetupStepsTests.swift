import AppKit
import Foundation
import SignalboxCore
import Testing
@testable import SignalboxWorker

// Setup as three numbered steps (S-19): derived from plain values, the first unfinished step current, exactly one
// current wherever there are steps, and none for a paired Mac or a configuration the app cannot find.

@MainActor struct SetupStepsTests {
    private let session = PreviewServiceTransport.session
    private let paired: PairingSnapshot, noIdentity: PairingSnapshot, noController: PairingSnapshot, candidate: PairingSnapshot
    init() throws {
        paired = try PairingFixture.record(mode: "approved").snapshot
        noIdentity = try PairingFixture.record(mode: "error").snapshot
        noController = try PairingFixture.record(mode: "unpaired").snapshot
        candidate = try PairingFixture.record(mode: "pending").snapshot
    }
    private func steps(_ pairing: PairingSnapshot, registration: ServiceRegistration = .enabled, session: ServiceSessionSnapshot?? = .none) -> SetupSteps? {
        SetupSteps.derive(registration: registration, session: session ?? self.session, pairing: pairing)
    }
    private func standings(_ steps: SetupSteps?) -> [SetupSteps.Standing] { SetupStep.allCases.compactMap { steps?.standing($0) } }

    @Test func theFixturesAreTheMacsTheyClaimToBe() {
        #expect(noIdentity.identityFingerprint == nil && noIdentity.candidate == nil && noIdentity.controller == nil)
        #expect(noController.identityFingerprint != nil && noController.candidate == nil && noController.controller == nil)
        #expect(candidate.identityFingerprint != nil && candidate.candidate != nil && candidate.controller == nil)
        #expect(paired.controller != nil)
    }

    @Test func eachStateGivesItsCurrentStep() {
        // No service: step 1, installed from its own button.
        let missing = steps(noIdentity, registration: .missing, session: .some(nil))
        #expect(missing == SetupSteps(current: .install, action: .install) && standings(missing) == [.current, .later, .later])
        // Installed but not yet allowed: still step 1, and its button opens Login Items.
        let approval = steps(noIdentity, registration: .approvalRequired, session: .some(nil))
        #expect(approval == SetupSteps(current: .install, action: .openLoginItems) && standings(approval) == [.current, .later, .later])
        // Enabled with no identity: step 1 ticked, step 2 current.
        let identity = steps(noIdentity)
        #expect(identity == SetupSteps(current: .identity, action: .createIdentity) && standings(identity) == [.done, .current, .later])
        // An identity and no controller: step 3 current, and a code to compare keeps it current, its one action
        // then approving the code (S-50).
        for (pairing, action) in [(noController, SetupSteps.Action.pair), (candidate, .approve)] {
            let pair = steps(pairing)
            #expect(pair == SetupSteps(current: .pair, action: action) && standings(pair) == [.done, .done, .current], "\(pairing.status)")
        }
        // A controller: no steps.
        #expect(steps(paired) == nil)
    }

    @Test func exactlyOneStepIsCurrentAndAProblemGivesNone() {
        let cases: [(ServiceRegistration, ServiceSessionSnapshot?, PairingSnapshot)] = [
            (.missing, nil, noIdentity), (.approvalRequired, nil, noIdentity), (.enabled, session, noIdentity),
            (.enabled, session, noController), (.enabled, session, candidate),
            // A registration the system reports before the service has said anything still asks for step 1.
            (.missing, session, paired), (.approvalRequired, session, noController)]
        for (registration, session, pairing) in cases {
            let found = SetupSteps.derive(registration: registration, session: session, pairing: pairing)
            #expect(standings(found).filter { $0 == .current }.count == 1, "\(registration) \(pairing.status)")
            // Steps before the current one are done and steps after it later, never the other way round.
            let order = standings(found)
            #expect(order == order.sorted { SetupSteps.Standing.allCases.firstIndex(of: $0)! < SetupSteps.Standing.allCases.firstIndex(of: $1)! })
        }
        // A configuration the app cannot find is a service problem, not a step, whatever the pairing says.
        for pairing in [noIdentity, noController, paired] {
            #expect(SetupSteps.derive(registration: .unavailable, session: nil, pairing: pairing) == nil)
            #expect(SetupSteps.derive(registration: .unavailable, session: session, pairing: pairing) == nil)
        }
        // A service that has not answered says nothing about pairing: its placeholder is never taken for step 2.
        #expect(SetupSteps.derive(registration: .enabled, session: nil, pairing: PairingSnapshot(status: "Unpaired")) == nil)
        #expect(SetupSteps.derive(registration: .enabled, session: nil, pairing: noIdentity) == nil)
    }

    @Test func theIdentityStepIsCurrentExactlyWhenTheIdentityIsOffered() {
        // A service that reported a failure in place of a pairing has nothing under way: the identity is offered.
        let failed = PairingSnapshot(status: "Pairing failed")
        #expect(PairingView.offersIdentityAction(failed) && steps(failed)?.current == .identity)
        for pairing in [noIdentity, noController, candidate] {
            #expect((steps(pairing)?.current == .identity) == PairingView.offersIdentityAction(pairing), "\(pairing.status)")
        }
    }

    @Test func theCurrentStepsButtonIsItsTitleOnlyWhenTheWordsAreTheSame() {
        #expect(SetupSteps(current: .install, action: .install).titleIsTheButton)
        #expect(SetupSteps(current: .identity, action: .createIdentity).titleIsTheButton)
        #expect(!SetupSteps(current: .install, action: .openLoginItems).titleIsTheButton)
        #expect(!SetupSteps(current: .pair, action: .pair).titleIsTheButton)
        // The pairing step's button is the address form's own, and the identity step's is the pairing view's.
        #expect(SetupSteps.Action.pair.key == "Request pairing" && SetupSteps.Action.createIdentity.key == "Create this Mac's identity")
        // The statuses each title already says, and only those, are not repeated under it.
        #expect(SetupSteps.titleSays("Worker identity required") && SetupSteps.titleSays("Unpaired"))
        for status in ["Compare both Macs", "Pairing failed", "Paired controller"] { #expect(!SetupSteps.titleSays(status), "\(status)") }
    }

    @Test func everyTitleStandingAndButtonIsInAllFiveLanguages() {
        #expect(SetupStep.allCases.map(\.key) == ["Install the service", "Create this Mac's identity", "Pair with the Studio"])
        let keys = SetupStep.allCases.map(\.key) + SetupSteps.Standing.allCases.map(\.key) + [SetupSteps.Action.openLoginItems.key]
        #expect(Set(keys).count == keys.count)
        for key in keys {
            #expect(WorkerStrings.text(key, "en") == key, "\(key)")
            for language in WorkerStrings.languages.dropFirst() {
                #expect(WorkerStrings.text(key, language) != key, "\(key) has no \(language) words")
            }
        }
        // Each step has its own number, and a finished one its tick, so the dimming never carries it alone.
        let symbols = SetupStep.allCases.map(\.symbol) + [SetupStep.doneSymbol]
        #expect(Set(symbols).count == symbols.count)
        for symbol in symbols { #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(symbol)") }
    }
}
