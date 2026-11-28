import VoiceFlowCore
import Foundation

/// Stand-in for the system spell checker.
private let english: Set<String> = ["meet", "at", "the", "office", "tomorrow", "there", "their", "is", "a",
    "problem", "monday", "tuesday", "see", "you", "on", "sorry", "tick", "send", "it", "today", "ok", "i", "will",
    "call", "and", "then", "we", "go", "please", "check", "report", "mind", "he"]
private func isEnglish(_ word: String) -> Bool { english.contains(word) }

private func learn(_ inserted: String, _ edited: String) -> [CorrectionLearner.Candidate] {
    CorrectionLearner.corrections(inserted: inserted, edited: edited, isEnglishWord: isEnglish)
}

func correctionChecks(_ t: Checks) {
    t.run("a misheard name is learned and always replaced") {
        t.equal(learn("Meet Aditi at the office tomorrow.", "Meet Adithi at the office tomorrow."),
                [.init(wrong: "Aditi", right: "Adithi", forced: true)])
    }

    t.run("a misheard Telugu word is learned") {
        t.equal(learn("Ok, a mind he?", "Ok, emaindi?"), [.init(wrong: "a mind he", right: "emaindi", forced: false)])
        t.equal(learn("Sorry andi, I will call.", "Sare andi, I will call."),
                [.init(wrong: "Sorry", right: "Sare", forced: false)])  // "sorry" is English: a hint, never forced
    }

    t.run("English homophones are hints") {
        t.equal(learn("There is a problem with there report.", "There is a problem with their report."),
                [.init(wrong: "there", right: "their", forced: false)])
    }

    t.run("a change of mind is not learned") {
        t.equal(learn("See you on Monday.", "See you on Tuesday."), [])
    }

    t.run("rewrites, pure additions and punctuation are not learned") {
        t.equal(learn("Meet at the office tomorrow.", "Please check the report and call me back."), [])
        t.equal(learn("Send it today.", "Send it today please."), [])
        t.equal(learn("Send it today", "Send it today!"), [])
    }

    t.run("typing on after a fix at the end still learns the fix") {
        t.equal(learn("Meet Aditi", "Meet Adithi and then we go"), [.init(wrong: "Aditi", right: "Adithi", forced: true)])
    }

    t.run("capitalization fixes are hints") {
        t.equal(learn("call ramesh today", "call Ramesh today"), [.init(wrong: "ramesh", right: "Ramesh", forced: false)])
    }

    t.run("merge adds, counts repeats and forgets undone fixes") {
        let now = Date(timeIntervalSince1970: 1000)
        var list = CorrectionLearner.merge([.init(wrong: "Aditi", right: "Adithi", forced: true)], into: [], now: now).list
        t.equal(list.count, 1)
        list = CorrectionLearner.merge([.init(wrong: "aditi", right: "Adithi", forced: true)], into: list, now: now).list
        t.equal(list.count, 1)
        t.equal(list.first?.timesSeen, 2)
        let undone = CorrectionLearner.merge([.init(wrong: "Adithi", right: "Aditi", forced: true)], into: list, now: now)
        t.equal(undone.list, [])
        t.equal(undone.learned, [])
    }

    do {
        t.run("forced fixes run before Claude; all fixes reach Claude and the recognizer") {
            var config = VoiceFlowConfig()
            config.learnedCorrections = [
                LearnedCorrection(wrong: "Aditi", right: "Adithi", forced: true),
                LearnedCorrection(wrong: "sorry", right: "sare", forced: false),
            ]
            t.equal(config.effectiveReplacements.map(\.written), ["Adithi"])
            t.expect(config.recognitionVocabulary.contains("sare"))
            let message = PromptBuilder.dictationUserMessage(
                transcript: "x", context: DictationContext(), style: .casual, vocabulary: [], customInstructions: "",
                corrections: config.recentCorrections)
            t.expect(message.contains("Aditi → Adithi"))
            t.expect(message.contains("sorry → sare"))
        }
    }

    t.run("old config files get learning on and no fixes") {
        let config = try JSONDecoder().decode(VoiceFlowConfig.self, from: Data(#"{"hotkeySide":"left"}"#.utf8))
        t.expect(config.learnFromEdits)
        t.equal(config.learnedCorrections, [])
    }
}
