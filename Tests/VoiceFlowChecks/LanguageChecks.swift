import VoiceFlowCore
import Foundation

func languageChecks(_ t: Checks) {
    t.run("Indian English with Hindi and Telugu is the default") {
        let config = VoiceFlowConfig()
        t.equal(config.languageProfile, LanguageProfile(indianEnglish: true, mixed: [.hindi, .telugu], script: .roman))
        t.equal(config.effectiveLocaleIdentifier, "mul-IN")  // Indian multilingual hears Hinglish best
        // Whisper must auto-detect while mixing, or it translates Hindi/Telugu into English.
        t.equal(config.whisperLanguage, nil)
    }

    t.run("a language picked in Settings wins") {
        var config = VoiceFlowConfig()
        config.localeIdentifier = "hi-IN"
        t.equal(config.effectiveLocaleIdentifier, "hi-IN")
        t.equal(config.whisperLanguage, "hi")
    }

    t.run("plain Indian English pins Whisper to English") {
        var config = VoiceFlowConfig()
        config.mixHindi = false
        config.mixTelugu = false
        t.equal(config.effectiveLocaleIdentifier, "en-IN")
        t.equal(config.whisperLanguage, "en")
        t.expect(PromptBuilder.dictationSystemPrompt(for: config.languageProfile).contains("lakh"))
        t.expect(!PromptBuilder.dictationSystemPrompt(for: config.languageProfile).contains("Tenglish"))
    }

    t.run("turning everything off gives the original prompts and system locale") {
        var config = VoiceFlowConfig()
        config.indianEnglish = false
        config.mixHindi = false
        config.mixTelugu = false
        t.equal(config.effectiveLocaleIdentifier, "")
        t.equal(PromptBuilder.dictationSystemPrompt(for: config.languageProfile), PromptBuilder.dictationSystemPrompt)
        t.equal(PromptBuilder.commandSystemPrompt(for: config.languageProfile), PromptBuilder.commandSystemPrompt)
        t.equal(config.languageProfile.whisperPrompt(vocabulary: []), nil)
    }

    t.run("dictation prompt covers Indian English and code-mixing in English letters") {
        let prompt = PromptBuilder.dictationSystemPrompt(for: VoiceFlowConfig().languageProfile)
        t.expect(prompt.hasPrefix(PromptBuilder.dictationSystemPrompt))
        for needle in ["₹", "1,50,000", "prepone", "Hinglish, Tenglish", "Never translate", "English letters", "baagundi", "garu"] {
            t.expect(prompt.contains(needle), "missing \(needle)")
        }
        t.expect(!prompt.contains("\\("), "unfilled interpolation")
    }

    t.run("native script asks for Devanagari and Telugu script") {
        var config = VoiceFlowConfig()
        config.mixedScript = .native
        let prompt = PromptBuilder.dictationSystemPrompt(for: config.languageProfile)
        t.expect(prompt.contains("Hindi words in Devanagari and Telugu words in Telugu script"))
        t.expect(prompt.contains("చాలా బాగుంది"))
        t.expect(PromptBuilder.commandSystemPrompt(for: config.languageProfile).contains("Telugu in Telugu script"))
    }

    t.run("only Telugu selected leaves Hindi out") {
        var config = VoiceFlowConfig()
        config.mixHindi = false
        let profile = config.languageProfile
        t.equal(profile.mixed, [.telugu])
        let prompt = PromptBuilder.dictationSystemPrompt(for: profile)
        t.expect(prompt.contains("mixes Telugu words"))
        t.expect(!prompt.contains("theek hai,"))
        t.expect(!profile.recognizerHints(vocabulary: []).contains("yaar"))
    }

    t.run("recognizer hints put the user's words first without duplicates") {
        let hints = VoiceFlowConfig().languageProfile.recognizerHints(vocabulary: ["Electrum", "Yaar", " "])
        t.equal(Array(hints.prefix(2)), ["Electrum", "Yaar"])
        t.equal(hints.filter { $0.lowercased() == "yaar" }.count, 1)
        t.expect(hints.contains("baagundi"))
        t.expect(!hints.contains(""))
    }

    t.run("Whisper prompt is a code-mixed example in the chosen script") {
        var config = VoiceFlowConfig()
        t.equal(config.languageProfile.whisperPrompt(vocabulary: ["Electrum"]),
                "Electrum. Theek hai yaar, I'll send it kal. Chala baagundi andi, thanks.")
        config.mixedScript = .native
        t.expect(config.languageProfile.whisperPrompt(vocabulary: [])?.contains("ठीक है") == true)
    }

    t.run("old config files get the language defaults") {
        let json = #"{"hotkeySide":"right","mixedScript":"klingon"}"#
        let config = try JSONDecoder().decode(VoiceFlowConfig.self, from: Data(json.utf8))
        t.expect(config.indianEnglish && config.mixHindi && config.mixTelugu)
        t.equal(config.mixedScript, .roman)
    }
}
