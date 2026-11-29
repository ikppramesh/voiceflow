import Foundation

public struct PipelineOutput: Equatable, Sendable {
    /// Text to insert (may start with a space to join the text before the cursor).
    public var text: String
    public var aiUsed: Bool
    /// Shown to the user when we had to fall back (e.g. the API was unreachable).
    public var warning: String?
    /// The model that edited the text, if any.
    public var model: String?
    /// Spoken commands to run after inserting ("send it").
    public var commands: [VoiceCommand]

    public init(text: String, aiUsed: Bool, warning: String? = nil, model: String? = nil, commands: [VoiceCommand] = []) {
        self.text = text
        self.aiUsed = aiUsed
        self.warning = warning
        self.model = model
        self.commands = commands
    }
}

public enum PipelineError: Error, LocalizedError, Equatable {
    case emptyTranscript
    case commandNeedsAI

    public var errorDescription: String? {
        switch self {
        case .emptyTranscript: return "No speech detected"
        case .commandNeedsAI: return "This needs AI editing — add an Anthropic API key in Settings, or turn on local AI."
        }
    }
}

/// The models a dictation can use.
public struct Rewriters: Sendable {
    /// Everyday dictation (Haiku by default).
    public var basic: TextRewriter?
    /// Complex jobs: Command Mode, translation, long or tangled dictation (Sonnet by default).
    public var advanced: TextRewriter?
    /// On-device model (Ollama / llama.cpp): offline, or for apps that must not use the cloud.
    public var local: TextRewriter?
    /// Use `local` first, not only when the cloud fails.
    public var preferLocal: Bool

    public init(basic: TextRewriter? = nil, advanced: TextRewriter? = nil, local: TextRewriter? = nil, preferLocal: Bool = false) {
        self.basic = basic
        self.advanced = advanced
        self.local = local
        self.preferLocal = preferLocal
    }

    public var isEmpty: Bool { basic == nil && advanced == nil && local == nil }
}

/// Raw transcript → final text: dictionary, snippets, AI editing (or offline cleanup), spacing.
public struct DictationPipeline: Sendable {
    public var config: VoiceFlowConfig
    public var rewriters: Rewriters

    public init(config: VoiceFlowConfig, rewriters: Rewriters) {
        self.config = config
        self.rewriters = rewriters
    }

    /// One model for every tier (tests, fixed setups).
    public init(config: VoiceFlowConfig, rewriter: TextRewriter?) {
        self.init(config: config, rewriters: Rewriters(basic: rewriter, advanced: rewriter))
    }

    /// Claude by tier when AI editing is on and a key is available (and the app allows the
    /// cloud); the local model when configured.
    public static func makeDefault(config: VoiceFlowConfig, cloudAllowed: Bool = true) -> DictationPipeline {
        let key = config.effectiveAnthropicKey
        var rewriters = Rewriters()
        if config.aiCleanupEnabled, cloudAllowed, !key.isEmpty {
            for tier in [ModelTier.basic, .advanced] {
                let choice = ModelRouter.model(for: tier, config: config)
                let claude = ClaudeRewriter(apiKey: key, model: choice.model, effort: choice.effort)
                if tier == .basic { rewriters.basic = claude } else { rewriters.advanced = claude }
            }
        }
        if config.aiCleanupEnabled, config.localAI != .off {
            rewriters.local = LocalRewriter(baseURL: config.localAIURL, model: config.localAIModel)
            rewriters.preferLocal = config.localAI == .always || !cloudAllowed
        }
        return DictationPipeline(config: config, rewriters: rewriters)
    }

    public func run(transcript: String, context: DictationContext) async throws -> PipelineOutput {
        let raw = transcript.trimmed
        guard !raw.isEmpty else { throw PipelineError.emptyTranscript }
        let corrected = Personalization.applyReplacements(raw, config.effectiveReplacements)
        let tier = ModelRouter.tier(transcript: corrected, context: context, config: config)

        switch context.mode {
        case .meeting:
            // Meetings are summarized by MeetingRecorder, not inserted.
            throw PipelineError.emptyTranscript

        case .command, .translate:
            guard !rewriters.isEmpty else { throw PipelineError.commandNeedsAI }
            let system = context.mode == .command
                ? PromptBuilder.commandSystemPrompt(for: config.languageProfile)
                : PromptBuilder.translateSystemPrompt(target: config.translateTarget, language: config.languageProfile)
            let user = context.mode == .command
                ? PromptBuilder.commandUserMessage(
                    instruction: corrected, context: context, vocabulary: config.promptVocabulary,
                    customInstructions: config.customInstructions, corrections: config.recentCorrections,
                    styleNotes: config.styleNote(for: context.category))
                : PromptBuilder.dictationUserMessage(
                    transcript: corrected, context: context, style: config.style(for: context.category),
                    vocabulary: config.promptVocabulary, customInstructions: config.customInstructions,
                    styleNotes: config.styleNote(for: context.category))
            let (result, model) = try await edit(system: system, user: user, tier: tier)
            guard !result.trimmed.isEmpty else { throw PipelineError.emptyTranscript }
            // With a selection, the paste replaces it exactly; otherwise join the surrounding text.
            let text = context.selectedText == nil
                ? Spacing.join(preceding: context.precedingText, inserted: result)
                : result
            return PipelineOutput(text: text, aiUsed: true, model: model)

        case .dictation:
            let spoken = VoiceCommands.extract(from: corrected, enabled: config.voiceCommands)
            guard !spoken.text.trimmed.isEmpty || !spoken.commands.isEmpty else { throw PipelineError.emptyTranscript }
            if spoken.text.trimmed.isEmpty {
                return PipelineOutput(text: "", aiUsed: false, commands: spoken.commands)
            }
            let (tokenized, snippetMap) = Personalization.insertSnippetPlaceholders(spoken.text, config.snippets)
            var text: String
            var model: String?
            var warning: String?
            if !rewriters.isEmpty {
                do {
                    let user = PromptBuilder.dictationUserMessage(
                        transcript: tokenized, context: context, style: config.style(for: context.category),
                        vocabulary: config.promptVocabulary, customInstructions: config.customInstructions,
                        corrections: config.recentCorrections, styleNotes: config.styleNote(for: context.category),
                        styleExamples: config.styleExamples(for: context.category))
                    (text, model) = try await edit(
                        system: PromptBuilder.dictationSystemPrompt(for: config.languageProfile), user: user, tier: tier)
                } catch {
                    text = LocalCleanup.clean(tokenized)
                    warning = "AI editing failed (\(error.localizedDescription)). Inserted with basic cleanup."
                }
            } else {
                text = LocalCleanup.clean(tokenized)
            }
            text = Personalization.expandPlaceholders(text, snippetMap).trimmed
            guard !text.isEmpty || !spoken.commands.isEmpty else { throw PipelineError.emptyTranscript }
            return PipelineOutput(
                text: text.isEmpty ? "" : Spacing.join(preceding: context.precedingText, inserted: text),
                aiUsed: model != nil, warning: warning, model: model, commands: spoken.commands)
        }
    }

    /// Tries the models in order: local first if preferred, the tier's Claude model, the
    /// stronger model when the fast one refuses or fails, then local when the cloud is out of reach.
    func edit(system: String, user: String, tier: ModelTier) async throws -> (String, String) {
        var order: [TextRewriter] = []
        if rewriters.preferLocal, let local = rewriters.local { order.append(local) }
        let primary = tier == .advanced ? (rewriters.advanced ?? rewriters.basic) : (rewriters.basic ?? rewriters.advanced)
        if let primary { order.append(primary) }
        if tier == .basic, let advanced = rewriters.advanced, advanced.name != primary?.name { order.append(advanced) }
        if !rewriters.preferLocal, let local = rewriters.local { order.append(local) }

        var lastError: Error = PipelineError.commandNeedsAI
        var index = 0
        while index < order.count {
            let rewriter = order[index]
            do {
                return (try await rewriter.rewrite(system: system, user: user), rewriter.name)
            } catch {
                lastError = error
                // Local failed (not running?): try the cloud. Claude refused or was busy: try the
                // stronger model. Anything else (no network, bad key): only local can help.
                if rewriter is LocalRewriter || ClaudeRewriter.isRetryableOnAnotherModel(error) {
                    index += 1
                } else if let local = order[(index + 1)...].firstIndex(where: { $0 is LocalRewriter }) {
                    index = local
                } else {
                    break
                }
            }
        }
        throw lastError
    }
}
