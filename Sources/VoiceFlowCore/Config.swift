import Foundation

public extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// An extra push-to-talk button, besides ⌥.
public enum ExtraTrigger: String, Codable, CaseIterable, Sendable, Identifiable {
    case none, fn, mouseBack, mouseForward
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .none: return "None"
        case .fn: return "fn / 🌐 Globe key"
        case .mouseBack: return "Mouse side button (back)"
        case .mouseForward: return "Mouse side button (forward)"
        }
    }
    /// CGEvent mouse button number.
    public var mouseButton: Int? {
        switch self {
        case .mouseBack: return 3
        case .mouseForward: return 4
        default: return nil
        }
    }
}

/// Which Option key starts dictation.
public enum HotkeySide: String, Codable, CaseIterable, Sendable, Identifiable {
    case either, left, right
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .either: return "Either Option key (⌥)"
        case .left: return "Left Option key only"
        case .right: return "Right Option key only"
        }
    }
}

public enum TranscriptionEngineKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case appleOnDevice, openAICompatible, whisperCpp
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .appleOnDevice: return "Apple on-device (private, free)"
        case .openAICompatible: return "Whisper API (OpenAI or Groq)"
        case .whisperCpp: return "Local whisper.cpp"
        }
    }
}

/// How the AI editor should shape the text for a kind of app.
public enum WritingStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case formal, casual, veryCasual, technical
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .formal: return "Formal"
        case .casual: return "Casual"
        case .veryCasual: return "Very casual"
        case .technical: return "Technical"
        }
    }
    public var guidance: String {
        switch self {
        case .formal:
            return "Formal: complete sentences, standard capitalization and punctuation, professional tone. Don't add greetings or sign-offs that weren't spoken."
        case .casual:
            return "Casual: natural and conversational, standard capitalization, light punctuation. Keep contractions and the speaker's phrasing."
        case .veryCasual:
            return "Very casual: texting style. Mostly lowercase, minimal punctuation, no period at the very end."
        case .technical:
            return "Technical: keep code identifiers, file names, commands, flags and API names exact; write spoken identifiers in code form (\"user underscore id\" → user_id, \"camel case get user\" → getUser). For a short command or a single identifier, don't add a trailing period."
        }
    }
}

/// The kind of app the user is dictating into; picks the default style.
public enum AppCategory: String, Codable, CodingKeyRepresentable, CaseIterable, Sendable, Identifiable {
    case email, workMessages, personalMessages, code, aiPrompt, other
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .email: return "Email"
        case .workMessages: return "Work messages"
        case .personalMessages: return "Personal messages"
        case .code: return "Code & terminal"
        case .aiPrompt: return "AI chats"
        case .other: return "Everything else"
        }
    }
    public var defaultStyle: WritingStyle {
        switch self {
        case .email: return .formal
        case .workMessages: return .casual
        case .personalMessages: return .casual
        case .code: return .technical
        case .aiPrompt: return .casual
        case .other: return .formal
        }
    }
}

public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var trigger: String
    public var expansion: String
    public init(id: UUID = UUID(), trigger: String, expansion: String) {
        self.id = id
        self.trigger = trigger
        self.expansion = expansion
    }
}

/// A forced spelling: whenever the recognizer produces `heard`, write `written`.
public struct Replacement: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var heard: String
    public var written: String
    public init(id: UUID = UUID(), heard: String, written: String) {
        self.id = id
        self.heard = heard
        self.written = written
    }
}

public struct VoiceFlowConfig: Codable, Equatable, Sendable {
    // General
    public var hotkeySide: HotkeySide = .either
    public var playSounds: Bool = true
    public var muteAudioWhileDictating: Bool = false
    public var restoreClipboard: Bool = true
    public var keepHistory: Bool = true
    /// Keep a small breathing dot at the bottom of the screen while VoiceFlow is ready.
    public var showIdleBar: Bool = true
    /// Open VoiceFlow automatically at login (and so after every restart).
    public var launchAtLogin: Bool = true
    /// Show the words in the pill while you talk (on-device engine).
    public var livePreview: Bool = true
    /// Hands-free stops by itself after this many seconds of silence (0 = never).
    public var handsFreeAutoStopSeconds: Int = 0
    /// Per-app limits: no screen context, no history, no cloud AI, no learning.
    public var privacyRules: [AppPrivacyRule] = AppPrivacyRule.defaults

    // Transcription
    public var engine: TranscriptionEngineKind = .appleOnDevice
    /// Empty means the system language.
    public var localeIdentifier: String = ""
    public var whisperAPIBaseURL: String = "https://api.openai.com/v1"
    public var whisperAPIKey: String = ""
    public var whisperAPIModel: String = "gpt-4o-transcribe"
    public var whisperCppBinary: String = "/opt/homebrew/bin/whisper-cli"
    public var whisperCppModel: String = ""

    // Language
    /// Indian English: en-IN recognition, British-style spelling, lakh/crore, ₹, Indian usage kept.
    public var indianEnglish: Bool = true
    /// Understand Hindi words mixed into English (Hinglish).
    public var mixHindi: Bool = true
    /// Understand Telugu words mixed into English (Tenglish).
    public var mixTelugu: Bool = true
    /// How Hindi/Telugu words are written.
    public var mixedScript: MixedScript = .roman

    // AI editing (Claude)
    public var aiCleanupEnabled: Bool = true
    public var anthropicAPIKey: String = ""
    /// Automatic: `basicModel` for everyday dictation, `advancedModel` for complex jobs.
    public var modelStrategy: ModelStrategy = .auto
    public var basicModel: String = "claude-haiku-5-5"
    public var advancedModel: String = "claude-sonnet-5-5"
    /// The model when the strategy is `fixed`.
    public var claudeModel: String = "claude-opus-5-5"
    public var claudeEffort: String = "low"
    public var useScreenContext: Bool = true
    public var customInstructions: String = ""
    public var styles: [AppCategory: WritingStyle] = VoiceFlowConfig.defaultStyles

    // Personalization
    public var vocabulary: [String] = []
    public var replacements: [Replacement] = []
    public var snippets: [Snippet] = []
    /// Watch the field after inserting and learn from words the user fixes by hand.
    public var learnFromEdits: Bool = true
    public var learnedCorrections: [LearnedCorrection] = []

    // Voice profile and style (built from History and your edits)
    /// Rebuild the voice profile from History about once a day.
    public var autoVoiceProfile: Bool = true
    public var profileVocabulary: [String] = []
    public var profileUpdatedAt: Date?
    public var profileEntryCount: Int = 0
    /// Match how you write in each kind of app (style notes + examples of your rewrites).
    public var learnStyle: Bool = true
    public var styleNotes: [AppCategory: String] = [:]
    public var styleExampleStore: [StyleExample] = []

    // Hands-free and shortcuts
    /// "send it", "delete that", "stop listening".
    public var voiceCommands: Bool = true
    /// Language that hold ⌥ + ⇧ translates into.
    public var translateTarget: String = "English"
    /// Another way to start push-to-talk, besides ⌥.
    public var extraTrigger: ExtraTrigger = .none

    // Languages per app, conversation context, local AI, meetings
    public var appLanguages: [AppLanguageRule] = []
    /// When replying in mail or chat, read the visible conversation for tone and names.
    public var useConversationContext: Bool = true
    public var localAI: LocalAIMode = .off
    public var localAIURL: String = "http://127.0.0.1:11434/v1"
    /// Empty: the first model the server lists.
    public var localAIModel: String = ""
    /// Where meeting notes are saved; empty = ~/Documents/VoiceFlow Meetings.
    public var meetingFolder: String = ""

    public init() {}

    public static let defaultStyles: [AppCategory: WritingStyle] =
        Dictionary(uniqueKeysWithValues: AppCategory.allCases.map { ($0, $0.defaultStyle) })

    public static let claudeModels = ["claude-opus-5-5", "claude-sonnet-5-5", "claude-haiku-5-5"]
    public static let basicModels = ["claude-haiku-5-5", "claude-sonnet-5-5"]
    public static let advancedModels = ["claude-sonnet-5-5", "claude-opus-5-5"]
    public static let effortLevels = ["low", "medium", "high"]

    public func style(for category: AppCategory) -> WritingStyle {
        styles[category] ?? category.defaultStyle
    }

    /// The key from Settings, or `ANTHROPIC_API_KEY` when launched from a shell.
    public var effectiveAnthropicKey: String {
        let configured = anthropicAPIKey.trimmed
        if !configured.isEmpty { return configured }
        return ProcessInfo.processInfo.environment["ANTHROPIC_API_KEY"]?.trimmed ?? ""
    }

    enum CodingKeys: String, CodingKey {
        case hotkeySide, playSounds, muteAudioWhileDictating, restoreClipboard, keepHistory, showIdleBar, launchAtLogin
        case livePreview, handsFreeAutoStopSeconds, privacyRules, modelStrategy, basicModel, advancedModel
        case engine, localeIdentifier, whisperAPIBaseURL, whisperAPIKey, whisperAPIModel
        case whisperCppBinary, whisperCppModel
        case indianEnglish, mixHindi, mixTelugu, mixedScript
        case aiCleanupEnabled, anthropicAPIKey, claudeModel, claudeEffort, useScreenContext
        case customInstructions, styles
        case vocabulary, replacements, snippets, learnFromEdits, learnedCorrections
        case autoVoiceProfile, profileVocabulary, profileUpdatedAt, profileEntryCount, learnStyle, styleNotes, styleExampleStore
        case voiceCommands, translateTarget, extraTrigger
        case appLanguages, useConversationContext, localAI, localAIURL, localAIModel, meetingFolder
    }

    /// Lenient decoding: missing or unknown values fall back to defaults, so old
    /// config files keep working as settings are added.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        let d = VoiceFlowConfig()
        hotkeySide = value(.hotkeySide, d.hotkeySide)
        playSounds = value(.playSounds, d.playSounds)
        muteAudioWhileDictating = value(.muteAudioWhileDictating, d.muteAudioWhileDictating)
        restoreClipboard = value(.restoreClipboard, d.restoreClipboard)
        keepHistory = value(.keepHistory, d.keepHistory)
        showIdleBar = value(.showIdleBar, d.showIdleBar)
        launchAtLogin = value(.launchAtLogin, d.launchAtLogin)
        livePreview = value(.livePreview, d.livePreview)
        handsFreeAutoStopSeconds = value(.handsFreeAutoStopSeconds, d.handsFreeAutoStopSeconds)
        privacyRules = value(.privacyRules, d.privacyRules)
        modelStrategy = value(.modelStrategy, d.modelStrategy)
        basicModel = value(.basicModel, d.basicModel)
        advancedModel = value(.advancedModel, d.advancedModel)
        engine = value(.engine, d.engine)
        localeIdentifier = value(.localeIdentifier, d.localeIdentifier)
        whisperAPIBaseURL = value(.whisperAPIBaseURL, d.whisperAPIBaseURL)
        whisperAPIKey = value(.whisperAPIKey, d.whisperAPIKey)
        whisperAPIModel = value(.whisperAPIModel, d.whisperAPIModel)
        whisperCppBinary = value(.whisperCppBinary, d.whisperCppBinary)
        whisperCppModel = value(.whisperCppModel, d.whisperCppModel)
        indianEnglish = value(.indianEnglish, d.indianEnglish)
        mixHindi = value(.mixHindi, d.mixHindi)
        mixTelugu = value(.mixTelugu, d.mixTelugu)
        mixedScript = value(.mixedScript, d.mixedScript)
        aiCleanupEnabled = value(.aiCleanupEnabled, d.aiCleanupEnabled)
        anthropicAPIKey = value(.anthropicAPIKey, d.anthropicAPIKey)
        claudeModel = value(.claudeModel, d.claudeModel)
        claudeEffort = value(.claudeEffort, d.claudeEffort)
        useScreenContext = value(.useScreenContext, d.useScreenContext)
        customInstructions = value(.customInstructions, d.customInstructions)
        styles = value(.styles, d.styles)
        vocabulary = value(.vocabulary, d.vocabulary)
        replacements = value(.replacements, d.replacements)
        snippets = value(.snippets, d.snippets)
        learnFromEdits = value(.learnFromEdits, d.learnFromEdits)
        learnedCorrections = value(.learnedCorrections, d.learnedCorrections)
        autoVoiceProfile = value(.autoVoiceProfile, d.autoVoiceProfile)
        profileVocabulary = value(.profileVocabulary, d.profileVocabulary)
        profileUpdatedAt = value(.profileUpdatedAt, d.profileUpdatedAt)
        profileEntryCount = value(.profileEntryCount, d.profileEntryCount)
        learnStyle = value(.learnStyle, d.learnStyle)
        styleNotes = value(.styleNotes, d.styleNotes)
        styleExampleStore = value(.styleExampleStore, d.styleExampleStore)
        voiceCommands = value(.voiceCommands, d.voiceCommands)
        translateTarget = value(.translateTarget, d.translateTarget)
        extraTrigger = value(.extraTrigger, d.extraTrigger)
        appLanguages = value(.appLanguages, d.appLanguages)
        useConversationContext = value(.useConversationContext, d.useConversationContext)
        localAI = value(.localAI, d.localAI)
        localAIURL = value(.localAIURL, d.localAIURL)
        localAIModel = value(.localAIModel, d.localAIModel)
        meetingFolder = value(.meetingFolder, d.meetingFolder)
    }
}

/// Reads and writes `~/Library/Application Support/VoiceFlow/config.json` (mode 0600 — it holds API keys).
public final class ConfigStore {
    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("config.json") }
    /// API keys go here instead of `config.json` (nil keeps them in the file, for tests).
    public let secrets: SecretStore?
    private var written: [String: String] = [:]

    static let anthropicAccount = "anthropic-api-key"
    static let whisperAccount = "whisper-api-key"

    public init(directory: URL = ConfigStore.defaultDirectory, secrets: SecretStore? = nil) {
        self.directory = directory
        self.secrets = secrets
    }

    /// The app's store: settings in Application Support, API keys in the login keychain.
    public static func standard() -> ConfigStore {
        ConfigStore(secrets: KeychainSecretStore())
    }

    public static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceFlow", isDirectory: true)
    }

    public func load() -> VoiceFlowConfig {
        var config = VoiceFlowConfig()
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(VoiceFlowConfig.self, from: data) {
            config = decoded
        }
        guard let secrets else { return config }
        // Keys left in config.json by older versions move to the keychain.
        let legacy = !config.anthropicAPIKey.isEmpty || !config.whisperAPIKey.isEmpty
        if config.anthropicAPIKey.isEmpty { config.anthropicAPIKey = secrets.read(Self.anthropicAccount) ?? "" }
        if config.whisperAPIKey.isEmpty { config.whisperAPIKey = secrets.read(Self.whisperAccount) ?? "" }
        written = [Self.anthropicAccount: secrets.read(Self.anthropicAccount) ?? "",
                   Self.whisperAccount: secrets.read(Self.whisperAccount) ?? ""]
        if legacy { try? save(config) }
        return config
    }

    public func save(_ config: VoiceFlowConfig) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var onDisk = config
        if let secrets {
            for (account, value) in [(Self.anthropicAccount, config.anthropicAPIKey), (Self.whisperAccount, config.whisperAPIKey)]
            where written[account] != value {
                secrets.write(value, for: account)
                written[account] = value
            }
            onDisk.anthropicAPIKey = ""
            onDisk.whisperAPIKey = ""
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(onDisk).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
