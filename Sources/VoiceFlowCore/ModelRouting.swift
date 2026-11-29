import Foundation

/// How VoiceFlow picks a Claude model.
public enum ModelStrategy: String, Codable, CaseIterable, Sendable, Identifiable {
    /// The everyday model for ordinary dictation, the complex model when the job needs it.
    case auto
    /// One model for everything (`claudeModel`).
    case fixed
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .auto: return "Automatic (fast model, stronger model when needed)"
        case .fixed: return "Always the same model"
        }
    }
}

public enum ModelTier: String, Sendable, Equatable {
    case basic, advanced
}

/// Decides when a dictation is complex enough for the stronger model.
public enum ModelRouter {
    /// Above this many words a dictation goes to the stronger model.
    public static let longDictationWords = 60
    static let selfCorrectionMarkers = ["no wait", "scratch that", "i mean", "actually no", "sorry i meant", "correction", "make that"]

    public static func tier(transcript: String, context: DictationContext, config: VoiceFlowConfig) -> ModelTier {
        if context.mode != .dictation { return .advanced }  // Command Mode, translation: writing, not cleanup
        if context.conversation != nil { return .advanced } // replying to a thread: tone and names matter
        let words = transcript.split(whereSeparator: \.isWhitespace).count
        if words >= longDictationWords { return .advanced }
        let lower = transcript.lowercased()
        if selfCorrectionMarkers.filter({ lower.contains($0) }).count >= 2 { return .advanced }
        // Hindi/Telugu script from a Hindi/Telugu recognizer, or Hindi/Telugu words to write in
        // their own script: transliteration is where the small model slips.
        if transcript.unicodeScalars.contains(where: { (0x0900...0x0C7F).contains($0.value) }) { return .advanced }
        if config.mixedScript == .native, !config.languageProfile.mixed.isEmpty, words >= 12 { return .advanced }
        return .basic
    }

    /// Model and effort for a tier.
    public static func model(for tier: ModelTier, config: VoiceFlowConfig) -> (model: String, effort: String) {
        switch config.modelStrategy {
        case .fixed:
            return (config.claudeModel, config.claudeEffort)
        case .auto:
            return tier == .basic ? (config.basicModel, "low") : (config.advancedModel, "medium")
        }
    }
}
