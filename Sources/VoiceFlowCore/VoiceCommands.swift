import Foundation

/// Something to do after inserting, said at the end of a dictation.
public enum VoiceCommand: String, Codable, Sendable, Equatable {
    /// "send it", "press enter": press Return after inserting.
    case pressReturn
}

/// A command noticed in the live transcript while hands-free is listening.
public enum LiveCommand: Equatable, Sendable {
    /// "stop listening": finish and insert now.
    case stop
    /// "cancel dictation": throw it away.
    case cancel
}

/// Spoken commands. Only phrases at the very end of what was said count, so the same words
/// in the middle of a sentence ("I'll send it tomorrow") are left alone.
public enum VoiceCommands {
    static let returnPhrases = ["send it", "send message", "send this", "press enter", "press return", "hit enter", "hit send"]
    static let deletePhrases = ["delete that", "delete the last sentence", "remove that", "scratch the last sentence"]
    static let stopPhrases = ["stop listening", "stop dictation", "stop recording", "done listening"]
    static let cancelPhrases = ["cancel dictation", "cancel recording", "cancel that dictation"]

    /// Strips trailing commands from the transcript and returns what to do.
    public static func extract(from transcript: String, enabled: Bool) -> (text: String, commands: [VoiceCommand]) {
        guard enabled else { return (transcript, []) }
        var text = transcript
        var commands: [VoiceCommand] = []
        var changed = true
        while changed {
            changed = false
            if let rest = strip(stopPhrases, from: text) { text = rest; changed = true }
            if let rest = strip(returnPhrases, from: text) {
                text = rest
                if !commands.contains(.pressReturn) { commands.append(.pressReturn) }
                changed = true
            }
            if let rest = strip(deletePhrases, from: text) {
                text = dropLastSentence(rest)
                changed = true
            }
        }
        return (text.trimmed, commands)
    }

    /// Checks the end of the live transcript for "stop listening" / "cancel dictation".
    public static func liveCommand(in partial: String, enabled: Bool) -> LiveCommand? {
        guard enabled else { return nil }
        if strip(cancelPhrases, from: partial) != nil { return .cancel }
        if strip(stopPhrases, from: partial) != nil { return .stop }
        return nil
    }

    /// The text before a trailing phrase, or nil when it doesn't end with one.
    static func strip(_ phrases: [String], from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let lower = trimmed.lowercased()
        for phrase in phrases where lower.hasSuffix(phrase) {
            let cut = trimmed.index(trimmed.endIndex, offsetBy: -phrase.count)
            // Whole words only: "resend it" isn't "send it".
            if cut > trimmed.startIndex, trimmed[trimmed.index(before: cut)].isLetter { continue }
            return String(trimmed[..<cut]).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ",;:-")))
        }
        return nil
    }

    static func dropLastSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // The end of the previous sentence: the last terminator before the final one.
        let body = trimmed.last.map { ".!?".contains($0) } == true ? String(trimmed.dropLast()) : trimmed
        guard let end = body.lastIndex(where: { ".!?\n".contains($0) }) else { return "" }
        return String(body[...end])
    }
}
