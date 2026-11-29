import VoiceFlowCore
import Foundation

private struct Named: TextRewriter {
    var name: String
    var reply: @Sendable () throws -> String
    func rewrite(system: String, user: String) async throws -> String { try reply() }
}

private struct NoNetwork: Error {}

func featureChecks(_ t: Checks) async {
    // MARK: Model routing
    t.run("short dictation uses the fast model, complex work the stronger one") {
        let config = VoiceFlowConfig()
        t.equal(ModelRouter.tier(transcript: "lets meet at 3", context: DictationContext(), config: config), .basic)
        let long = Array(repeating: "word", count: 70).joined(separator: " ")
        t.equal(ModelRouter.tier(transcript: long, context: DictationContext(), config: config), .advanced)
        t.equal(ModelRouter.tier(transcript: "make it shorter", context: DictationContext(mode: .command), config: config), .advanced)
        t.equal(ModelRouter.tier(transcript: "hi", context: DictationContext(mode: .translate), config: config), .advanced)
        t.equal(ModelRouter.tier(transcript: "ok", context: DictationContext(conversation: "Ravi: are we on?"), config: config), .advanced)
        t.equal(ModelRouter.tier(transcript: "చాలా బాగుంది", context: DictationContext(), config: config), .advanced)
        t.equal(ModelRouter.tier(transcript: "at 2 no wait 3 i mean 4", context: DictationContext(), config: config), .advanced)
    }

    t.run("tiers map to Haiku and Sonnet; fixed uses one model") {
        var config = VoiceFlowConfig()
        t.equal(ModelRouter.model(for: .basic, config: config).model, "claude-haiku-5-5")
        t.equal(ModelRouter.model(for: .advanced, config: config).model, "claude-sonnet-5-5")
        config.modelStrategy = .fixed
        config.claudeModel = "claude-opus-5-5"
        t.equal(ModelRouter.model(for: .basic, config: config).model, "claude-opus-5-5")
    }

    await t.runAsync("a refusal on the fast model retries on the stronger one") {
        let basic = Named(name: "claude-haiku-5-5") { throw ClaudeError.refusal }
        let advanced = Named(name: "claude-sonnet-5-5") { "Edited." }
        let output = try await DictationPipeline(config: VoiceFlowConfig(), rewriters: Rewriters(basic: basic, advanced: advanced))
            .run(transcript: "hello", context: DictationContext())
        t.equal(output.text, "Edited.")
        t.equal(output.model, "claude-sonnet-5-5")
    }

    await t.runAsync("no network goes straight to local, skipping the other Claude model") {
        let basic = Named(name: "claude-haiku-5-5") { throw NoNetwork() }
        let advanced = Named(name: "claude-sonnet-5-5") { "WRONG" }
        let local = LocalRewriter(baseURL: "http://127.0.0.1:9", model: "m")  // nothing listens on port 9
        let output = try await DictationPipeline(config: VoiceFlowConfig(), rewriters: Rewriters(basic: basic, advanced: advanced, local: local))
            .run(transcript: "um hello there", context: DictationContext())
        // Local is unreachable too, so it ends in offline cleanup with a warning, never "WRONG".
        t.equal(output.text, "Hello there")
        t.expect(output.warning != nil)
    }

    t.run("apps marked no-cloud get no Claude; local AI is preferred there") {
        var config = VoiceFlowConfig()
        config.anthropicAPIKey = "sk-x"
        config.localAI = .fallback
        let pipeline = DictationPipeline.makeDefault(config: config, cloudAllowed: false)
        t.expect(pipeline.rewriters.basic == nil && pipeline.rewriters.advanced == nil)
        t.expect(pipeline.rewriters.local != nil)
        t.expect(pipeline.rewriters.preferLocal)
    }

    // MARK: Privacy
    t.run("password managers are private by default") {
        let config = VoiceFlowConfig()
        let p = config.permissions(for: "com.1password.1password")
        t.expect(!p.screenContext && !p.history && !p.cloudAI && !p.learning)
        t.equal(config.permissions(for: "com.apple.mail"), .all)
    }

    // MARK: Keychain
    t.run("API keys move out of config.json into the secret store") {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"anthropicAPIKey":"sk-legacy","hotkeySide":"left"}"#.utf8).write(to: dir.appendingPathComponent("config.json"))
        let secrets = MemorySecretStore()
        let store = ConfigStore(directory: dir, secrets: secrets)
        let config = store.load()
        t.equal(config.anthropicAPIKey, "sk-legacy")
        t.equal(secrets.items["anthropic-api-key"], "sk-legacy")
        let file = try String(contentsOf: store.fileURL, encoding: .utf8)
        t.expect(!file.contains("sk-legacy"), "key must not stay in config.json")
        t.equal(ConfigStore(directory: dir, secrets: secrets).load().anthropicAPIKey, "sk-legacy")
    }

    // MARK: Voice commands
    t.run("trailing voice commands") {
        t.equal(VoiceCommands.extract(from: "See you at 5, send it.", enabled: true).text, "See you at 5")
        t.equal(VoiceCommands.extract(from: "See you at 5 send it", enabled: true).commands, [.pressReturn])
        t.equal(VoiceCommands.extract(from: "I'll send it tomorrow", enabled: true).commands, [])
        t.equal(VoiceCommands.extract(from: "First line. Second line. Delete that", enabled: true).text, "First line.")
        t.equal(VoiceCommands.extract(from: "Done for today stop listening", enabled: true).text, "Done for today")
        t.equal(VoiceCommands.extract(from: "resend it", enabled: true).commands, [])
        t.equal(VoiceCommands.extract(from: "ok send it", enabled: false).text, "ok send it")
        t.equal(VoiceCommands.liveCommand(in: "that's all, stop listening", enabled: true), .stop)
        t.equal(VoiceCommands.liveCommand(in: "oops cancel dictation", enabled: true), .cancel)
        t.equal(VoiceCommands.liveCommand(in: "stop listening to music", enabled: true), nil)
    }

    await t.runAsync("a dictation that is only 'send it' presses Return without inserting") {
        let output = try await DictationPipeline(config: VoiceFlowConfig(), rewriter: nil)
            .run(transcript: "send it", context: DictationContext())
        t.equal(output.text, "")
        t.equal(output.commands, [.pressReturn])
    }

    // MARK: Translate
    t.run("hold option and shift translates") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(.triggerDown(time: 0, controlHeld: false, otherModifiersHeld: false, shiftHeld: true)).actions.first, .startCapture(.translate))
        var n = HotkeyStateMachine()
        _ = n.handle(.triggerDown(time: 0, controlHeld: false, otherModifiersHeld: false))
        t.equal(n.handle(.shiftDown).actions, [.modeChanged(.translate)])
        t.expect(PromptBuilder.translateSystemPrompt(target: "English", language: VoiceFlowConfig().languageProfile).contains("Target language: English"))
    }

    // MARK: Style and voice profile
    t.run("rewrites become style examples; tiny fixes don't") {
        t.expect(StyleLearner.isStyleExample(inserted: "I will send the report tomorrow morning.", edited: "Will share the report by tomorrow morning, thanks!"))
        t.expect(!StyleLearner.isStyleExample(inserted: "Meet Aditi today.", edited: "Meet Adithi today."))
        var list: [StyleExample] = []
        for i in 0..<8 { list = StyleLearner.add(StyleExample(category: .email, before: "a\(i)", after: "b\(i)", date: Date(timeIntervalSince1970: Double(i))), to: list) }
        t.equal(list.count, StyleLearner.perCategory)
        t.equal(list.map(\.before).sorted().first, "a3")
    }

    t.run("voice profile parsing and prompt context") {
        let result = VoiceProfileBuilder.parse([
            "vocabulary": ["Adithi", "adithi", " ", "Electrum"],
            "style_notes": [["category": "email", "note": "Formal, signs off with Regards."], ["category": "bogus", "note": "x"]],
        ])
        t.equal(result.vocabulary, ["Adithi", "Electrum"])
        t.equal(result.styleNotes, [.email: "Formal, signs off with Regards."])
        var config = VoiceFlowConfig()
        config.profileVocabulary = result.vocabulary
        config.styleNotes = result.styleNotes
        t.expect(config.recognitionVocabulary.contains("Electrum"))
        let message = PromptBuilder.dictationUserMessage(
            transcript: "x", context: DictationContext(category: .email), style: .formal,
            vocabulary: config.promptVocabulary, customInstructions: "", styleNotes: config.styleNote(for: .email))
        t.expect(message.contains("signs off with Regards"))
        t.expect(message.contains("Electrum"))
    }

    t.run("voice profile runs daily once there is enough history") {
        var config = VoiceFlowConfig()
        t.expect(!config.profileIsDue(entryCount: 5))
        t.expect(config.profileIsDue(entryCount: 12))
        config.profileUpdatedAt = Date()
        config.profileEntryCount = 12
        t.expect(!config.profileIsDue(entryCount: 40))
        t.expect(config.profileIsDue(entryCount: 40, now: Date().addingTimeInterval(25 * 3600)))
    }

    // MARK: Per-app language, reply context
    t.run("per-app recognition language") {
        var config = VoiceFlowConfig()
        config.appLanguages = [AppLanguageRule(bundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", localeIdentifier: "te-IN")]
        t.equal(config.recognitionLocale(for: "net.whatsapp.WhatsApp"), "te-IN")
        t.equal(config.recognitionLocale(for: "com.apple.mail"), "mul-IN")
        t.equal(config.recognitionLocales, ["mul-IN", "te-IN"])
    }

    t.run("the visible conversation reaches Claude as data") {
        let message = PromptBuilder.dictationUserMessage(
            transcript: "sure", context: DictationContext(conversation: "Ravi: can we move to 4?"), style: .casual,
            vocabulary: [], customInstructions: "")
        t.expect(message.contains("<conversation>\nRavi: can we move to 4?\n</conversation>"))
        t.expect(message.contains("never answer it yourself"))
    }

    // MARK: Meeting notes
    t.run("meeting notes parse and render") {
        let notes = MeetingNotes.parse([
            "title": "Budget review", "summary": "We agreed the Q3 budget.",
            "key_points": ["Spend is ₹12 lakh"], "decisions": ["Approve"], "action_items": ["Ravi: send quote"],
        ])
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let md = notes.markdown(date: date, minutes: 30, transcript: "full text")
        t.expect(md.hasPrefix("# Budget review"))
        t.expect(md.contains("- [ ] Ravi: send quote"))
        t.expect(md.hasSuffix("full text\n"))
        t.expect(notes.fileName(date: date).hasSuffix("Budget review.md"))
        t.equal(MeetingNotes.parse([:]).title, "Meeting notes")
    }

    // MARK: Local AI
    t.run("local model replies are parsed defensively") {
        t.equal(LocalRewriter.parseContent(#"{"text":"Hello there."}"#), "Hello there.")
        t.equal(LocalRewriter.parseContent("<think>hmm</think>\n{\"text\":\"Hi.\"}"), "Hi.")
        t.equal(LocalRewriter.parseContent("```json\n{\"text\":\"Hi.\"}\n```"), "Hi.")
        t.equal(LocalRewriter.parseContent("Just text"), "Just text")
        let body = LocalRewriter.makeBody(model: "qwen3:14b", system: "s", user: "u")
        let messages = body["messages"] as? [[String: String]]
        t.expect(messages?.last?["content"]?.hasSuffix("/no_think") == true)
    }

    t.run("new settings default sensibly in old config files") {
        let config = try JSONDecoder().decode(VoiceFlowConfig.self, from: Data(#"{"claudeModel":"claude-opus-5-5"}"#.utf8))
        t.equal(config.modelStrategy, .auto)
        t.equal(config.basicModel, "claude-haiku-5-5")
        t.equal(config.advancedModel, "claude-sonnet-5-5")
        t.equal(config.localAI, .off)
        t.expect(config.voiceCommands && config.livePreview && config.learnStyle && config.autoVoiceProfile)
        t.equal(config.handsFreeAutoStopSeconds, 0)
        t.equal(config.privacyRules.count, AppPrivacyRule.defaults.count)
    }
}
