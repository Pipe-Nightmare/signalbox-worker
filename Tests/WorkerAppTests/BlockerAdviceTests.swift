import Foundation
import SignalboxCore
import Testing
@testable import SignalboxWorker

// What would clear each reason this Mac cannot take work (S-21), from plain values. The menu's one line and the list
// it opens are read in `InterfaceStateTests`.

/// A key's words in one language, read with a stand-in default so a missing translation is told apart from one that
/// happens to equal the English.
private func words(_ key: String, _ language: String) -> String? {
    let bundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:))
    let found = bundle?.localizedString(forKey: key, value: "\u{0}missing", table: nil)
    return found == "\u{0}missing" || found?.isEmpty != false ? nil : found
}

@MainActor struct BlockerAdviceTests {
    @Test func everyBlockerSaysWhatWouldClearItInAllFiveLanguages() {
        // Exhaustive over Core's own list, so a blocker Core adds fails here rather than showing an empty line.
        let remedies = ReadinessBlocker.allCases.map(BlockerAdvice.remedy)
        #expect(remedies.count == ReadinessBlocker.allCases.count && Set(remedies).count == remedies.count, "\(remedies)")
        for (blocker, remedy) in zip(ReadinessBlocker.allCases, remedies) {
            // One sentence, which is not the blocker's own label said again.
            #expect(remedy.hasSuffix(".") && remedy.dropLast().contains(".") == false && remedy != blocker.label, "\(blocker): \(remedy)")
            #expect(WorkerStrings.text(remedy, "en") == remedy, "\(blocker)")
            for language in WorkerStrings.languages.dropFirst() {
                let said = words(remedy, language)
                #expect(said != nil && said != remedy, "\(blocker) has no \(language) remedy")
            }
        }
        // Only what is true: the lease remedy says the owner enrols a Mac from the installed app's command line (S-44), and pause and drain say who
        // stopped work; the busy simulator says it is in use.
        #expect(BlockerAdvice.remedy(.leaseUnavailable).contains("enrolled") && BlockerAdvice.remedy(.leaseUnavailable).contains("command line"))
        #expect(BlockerAdvice.remedy(.paused).contains("from this Mac") && BlockerAdvice.remedy(.draining).hasPrefix("This Mac asked"))
        #expect(BlockerAdvice.remedy(.capacityOccupied).hasPrefix("The simulator is in use"))
    }

    @Test func onlyThePowerBlockerOffersAnAction() {
        let offered = ReadinessBlocker.allCases.filter { BlockerAdvice.action($0) != nil }
        #expect(offered == [.externalPowerRequired], "\(offered)")
        // The action is the menu's existing battery preference, in its existing words.
        #expect(BlockerAdvice.action(.externalPowerRequired) == .allowBattery && BlockerAdvice.Action.allowBattery.key == "Allow work on battery")
        for language in WorkerStrings.languages.dropFirst() {
            #expect(words("Allow work on battery", language) != nil, "\(language)")
        }
    }

    @Test func theCountOfTheRestFollowsEachLanguagesOwnRule() {
        // Since S-50 a blocked menu leads with one remedy and counts the rest: 1 more issue, 3 more issues.
        func shape(_ value: Int, _ language: String) -> String {
            (BlockerAdvice.more(value, language) ?? "").replacingOccurrences(of: String(value), with: "#")
        }
        // English has one form for one and another for several.
        #expect(BlockerAdvice.more(1, "en") == "1 more issue" && BlockerAdvice.more(3, "en") == "3 more issues")
        #expect(shape(2, "en") == shape(5, "en") && shape(1, "en") != shape(2, "en"))
        for language in WorkerStrings.languages {
            // Nothing more to count draws no line.
            #expect(BlockerAdvice.more(0, language) == nil)
            for value in [1, 2, 5, 21] {
                #expect(BlockerAdvice.more(value, language)?.contains(String(value)) == true, "\(language) \(value)")
            }
            #expect(language == "en" || shape(2, language) != "# more issues", "\(language) falls back to English")
        }
        // Japanese has no plural, and none is made up for it.
        #expect(Set([1, 2, 5, 21].map { shape($0, "ja") }).count == 1)
    }
    @Test func theListsOpenAndClosedWordsAreInAllFiveLanguages() {
        for key in ["Expanded", "Collapsed"] {
            #expect(WorkerStrings.text(key, "en") == key)
            for language in WorkerStrings.languages.dropFirst() { #expect(words(key, language) != nil, "\(key) \(language)") }
        }
        for language in WorkerStrings.languages {
            #expect(WorkerStrings.text("Expanded", language) != WorkerStrings.text("Collapsed", language), "\(language)")
        }
    }
}
