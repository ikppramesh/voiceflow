import Foundation

/// An Indian language the user mixes into their English (Hinglish, Tenglish).
public enum MixedLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case hindi, telugu
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .hindi: return "Hindi"
        case .telugu: return "Telugu"
        }
    }

    public var scriptName: String {
        switch self {
        case .hindi: return "Devanagari"
        case .telugu: return "Telugu script"
        }
    }

    /// Common words in the usual chat spelling. Shown to Claude as the target spellings
    /// and given to the speech recognizer as hints, so it stops hearing them as English.
    public var commonWords: [String] {
        switch self {
        case .hindi:
            return ["acha", "theek hai", "haan", "nahi", "kya", "kyun", "kaise", "yaar", "bhai", "arre",
                    "chalo", "matlab", "bas", "abhi", "kal", "aaj", "ji", "na", "hai na", "bilkul",
                    "jaldi", "thoda", "bahut", "sab", "kuch", "pakka", "jugaad", "timepass"]
        case .telugu:
            return ["andi", "garu", "ra", "enti", "emaindi", "baagundi", "chala", "cheppu", "ledu",
                    "undi", "avunu", "sare", "kada", "anna", "akka", "babu", "nenu", "meeru", "repu",
                    "ippudu", "inka", "em ledu", "ela unnaru", "thinnava", "vasthunna", "poyi raa"]
        }
    }

    /// One example sentence each way, in English letters and in the native script.
    var example: (roman: String, native: String) {
        switch self {
        case .hindi: return ("Theek hai yaar, I'll send it kal.", "ठीक है यार, I'll send it कल.")
        case .telugu: return ("Chala baagundi andi, thanks.", "చాలా బాగుంది అండి, thanks.")
        }
    }
}

/// How Hindi and Telugu words are written in the output.
public enum MixedScript: String, Codable, CaseIterable, Sendable, Identifiable {
    case roman, native
    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .roman: return "English letters (acha, baagundi)"
        case .native: return "Their own script (अच्छा, బాగుంది)"
        }
    }
}

/// The user's language setup, derived from `VoiceFlowConfig`.
public struct LanguageProfile: Equatable, Sendable {
    public var indianEnglish: Bool
    public var mixed: [MixedLanguage]
    public var script: MixedScript

    public init(indianEnglish: Bool, mixed: [MixedLanguage], script: MixedScript) {
        self.indianEnglish = indianEnglish
        self.mixed = mixed
        self.script = script
    }

    /// Plain English with nothing extra: the prompts get no language section.
    public var isDefault: Bool { !indianEnglish && mixed.isEmpty }

    /// Hints for the speech recognizer, after the user's own vocabulary.
    public func recognizerHints(vocabulary: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for word in vocabulary + mixed.flatMap(\.commonWords) {
            let w = word.trimmed
            guard !w.isEmpty, seen.insert(w.lowercased()).inserted else { continue }
            out.append(w)
        }
        return out
    }

    /// The Whisper `prompt`: Whisper copies the style of its prompt, so a code-mixed
    /// example sentence makes it keep Hindi/Telugu words instead of translating them.
    public func whisperPrompt(vocabulary: [String]) -> String? {
        var parts: [String] = []
        let words = vocabulary.map(\.trimmed).filter { !$0.isEmpty }
        if !words.isEmpty { parts.append(words.joined(separator: ", ") + ".") }
        for language in mixed {
            parts.append(script == .native ? language.example.native : language.example.roman)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    var mixedNames: String {
        ListFormatter.localizedString(byJoining: mixed.map(\.label))
    }

    // MARK: Prompt sections

    /// Added to the dictation system prompt.
    public var dictationGuidance: String? {
        guard !isDefault else { return nil }
        var lines = ["", "Language:"]
        if indianEnglish {
            lines += Self.indianEnglishRules
        }
        if !mixed.isEmpty {
            lines.append("""
            - The speaker mixes \(mixedNames) words, phrases and sometimes whole clauses into their English \
            (\(mixed.map { $0 == .hindi ? "Hinglish" : "Tenglish" }.joined(separator: ", "))). \
            The speech recognizer often mishears those words as English soundalikes or nonsense \
            ("tick hai" for "theek hai", "a mind he" for "emaindi", "call" for "kal"), spells them loosely \
            ("thik", "bagandi") or writes them in Devanagari or Telugu script. Recover the word actually said \
            from its sound, the words around it and the context. Do this only where the English \
            doesn't make sense; a sentence that is real English stays English.
            - Never translate in either direction. Keep each word in the language it was spoken in, in the speaker's order.
            - \(scriptRule)
            - Honorifics stay attached to the name ("Ramesh garu", "Sharma ji"), and sentence-ending particles \
            stay ("Come fast ra.", "Send it na.", "Done kada?").
            - \(mixedNames) fillers used only as hesitation ("matlab", "ante", "aa", "hai na") can go like "um"; \
            keep them when they carry meaning.
            """)
        }
        return lines.joined(separator: "\n")
    }

    /// Added to the Command Mode system prompt.
    public var commandGuidance: String? {
        guard !isDefault else { return nil }
        var lines = ["", "Language:"]
        if indianEnglish {
            lines.append("- Write Indian English: British-style spelling (colour, organise), ₹ for rupees, lakh and crore with Indian digit grouping (1,50,000), and day-first dates.")
        }
        if !mixed.isEmpty {
            lines.append("- The user speaks and writes a mix of English and \(mixedNames). Keep \(mixedNames) words in the text as they are unless the instruction asks to translate them.")
            let script = self.script == .native
                ? mixed.map { "\($0.label) in \($0.scriptName)" }.joined(separator: " and ")
                : "\(mixedNames) in English letters"
            lines.append("- When you write \(mixedNames), follow the instruction if it names a script; otherwise write \(script).")
        }
        return lines.joined(separator: "\n")
    }

    private var scriptRule: String {
        switch script {
        case .roman:
            let spellings = mixed.map { "\($0.label): \($0.commonWords.prefix(14).joined(separator: ", "))" }
                .joined(separator: "; ")
            return "Write \(mixedNames) words in English letters, in the spelling people use in chats (\(spellings)). If the transcript has any Devanagari or Telugu script, transliterate it to English letters."
        case .native:
            let examples = mixed.map { "\"\($0.example.native)\"" }.joined(separator: ", ")
            let scripts = mixed.map { "\($0.label) words in \($0.scriptName)" }.joined(separator: " and ")
            return "Write \(scripts), and English words in English letters: \(examples)."
        }
    }

    static let indianEnglishRules = [
        "- The speaker writes Indian English. Use British-style spelling (colour, organise, centre, travelled, cheque), keeping established tech spellings (program, disk).",
        "- Indian number system: keep lakh and crore and don't convert them to millions. \"five lakh\" → \"5 lakh\", \"two point five crore rupees\" → \"₹2.5 crore\". Group long numbers the Indian way: 1,50,000 and 12,00,000.",
        "- Rupees use ₹ (\"five hundred rupees\" → \"₹500\", \"two thousand rupees\" → \"₹2,000\"). Dates are day-first (\"28 November\", \"28/11/2026\"). Indian mobile numbers are written \"+91 98765 43210\".",
        "- Indian English usage and slang are correct as spoken, not errors to fix or Americanise: prepone, do the needful, revert (meaning reply), kindly, out of station, cousin brother, \"today itself\", \"only\" for emphasis, tag questions (\"no?\", \"na?\"), timepass, jugaad, pakka, scene, funda, bindaas, full on.",
    ]
}

/// The speech-recognition language for one app ("WhatsApp → Telugu").
public struct AppLanguageRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var bundleID: String
    public var appName: String
    public var localeIdentifier: String
    public init(id: UUID = UUID(), bundleID: String, appName: String, localeIdentifier: String) {
        self.id = id
        self.bundleID = bundleID
        self.appName = appName
        self.localeIdentifier = localeIdentifier
    }
}

/// Recognition languages offered in Settings (all on-device with Apple's engine).
public enum RecognitionLanguage {
    public static let choices: [(id: String, label: String)] = [
        ("en-IN", "English (India) — Hinglish/Tenglish repaired by Claude"),
        ("mul-IN", "Indian multilingual — mixed Indian languages"),
        ("hi-IN", "Hindi"),
        ("te-IN", "Telugu"),
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
    ]
    public static func label(_ id: String) -> String {
        choices.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }?.label ?? id
    }
}

public extension VoiceFlowConfig {
    /// The recognition locale for the app being dictated into.
    func recognitionLocale(for bundleID: String?) -> String {
        if let bundleID, let rule = appLanguages.first(where: { $0.bundleID.caseInsensitiveCompare(bundleID) == .orderedSame }),
           !rule.localeIdentifier.trimmed.isEmpty {
            return rule.localeIdentifier
        }
        return effectiveLocaleIdentifier
    }

    /// Every locale the on-device engine should keep ready.
    var recognitionLocales: [String] {
        var seen = Set<String>()
        return ([effectiveLocaleIdentifier] + appLanguages.map(\.localeIdentifier)).filter { seen.insert($0.lowercased()).inserted }
    }

    var languageProfile: LanguageProfile {
        LanguageProfile(
            indianEnglish: indianEnglish,
            mixed: MixedLanguage.allCases.filter { $0 == .hindi ? mixHindi : mixTelugu },
            script: mixedScript)
    }

    /// The locale the recognizer uses: the one picked in Settings; else, with Indian English
    /// on, Apple's Indian multilingual model while Hindi/Telugu mixing is on (it hears "yaar",
    /// "theek hai", "kal" far better than English (India) does) or English (India) otherwise;
    /// else empty (the system language).
    var effectiveLocaleIdentifier: String {
        let picked = localeIdentifier.trimmed
        if !picked.isEmpty { return picked }
        guard indianEnglish else { return "" }
        return languageProfile.mixed.isEmpty ? "en-IN" : "mul-IN"
    }

    /// Whisper's `language` field. Left unset while mixing languages so Whisper doesn't
    /// translate the Hindi/Telugu parts into English.
    var whisperLanguage: String? {
        let picked = localeIdentifier.trimmed
        if !picked.isEmpty { return Locale(identifier: picked).language.languageCode?.identifier }
        if !languageProfile.mixed.isEmpty { return nil }
        return indianEnglish ? "en" : nil
    }
}
