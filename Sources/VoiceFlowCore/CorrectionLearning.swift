import Foundation

/// A fix the user made by hand to text VoiceFlow inserted: next time, write `right`.
public struct LearnedCorrection: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var wrong: String
    public var right: String
    /// Applied to the raw transcript before Claude, like a dictionary replacement. Only for
    /// fixes whose wrong side isn't an English word (misheard names, Hindi/Telugu words), so
    /// a real word is never swapped blindly. Other fixes are hints Claude applies in context.
    public var forced: Bool
    public var timesSeen: Int
    public var lastSeen: Date

    public init(id: UUID = UUID(), wrong: String, right: String, forced: Bool, timesSeen: Int = 1, lastSeen: Date = Date()) {
        self.id = id
        self.wrong = wrong
        self.right = right
        self.forced = forced
        self.timesSeen = timesSeen
        self.lastSeen = lastSeen
    }
}

/// Compares what VoiceFlow inserted with what the field holds after the user edited it,
/// and keeps the small word fixes (misheard words), not rewrites.
public enum CorrectionLearner {
    public struct Candidate: Equatable, Sendable {
        public var wrong: String
        public var right: String
        public var forced: Bool
        public init(wrong: String, right: String, forced: Bool) {
            self.wrong = wrong
            self.right = right
            self.forced = forced
        }
    }

    static let maxPhraseWords = 3
    static let maxFixes = 4
    static let maxWords = 400
    public static let maxStored = 200

    /// `isEnglishWord` gets a lowercased word.
    public static func corrections(
        inserted: String, edited: String, isEnglishWord: (String) -> Bool
    ) -> [Candidate] {
        let a = tokens(inserted), b = tokens(edited)
        guard !a.isEmpty, !b.isEmpty, a.count <= maxWords, b.count <= maxWords, a != b else { return [] }

        let hunks = diff(a, b)
        // Most of the text changed: they rewrote it, which says nothing about recognition.
        let deleted = hunks.reduce(0) { $0 + $1.deleted.count }
        guard hunks.count <= maxFixes, deleted <= max(maxPhraseWords, a.count / 2) else { return [] }

        var out: [Candidate] = []
        for hunk in hunks {
            guard !hunk.deleted.isEmpty, !hunk.inserted.isEmpty, hunk.deleted.count <= maxPhraseWords else { continue }
            var added = hunk.inserted
            if added.count > maxPhraseWords {
                // Typing that continued past the fix at the end (or started before it at the start).
                if hunk.atEnd { added = Array(added.prefix(hunk.deleted.count)) }
                else if hunk.atStart { added = Array(added.suffix(hunk.deleted.count)) }
                else { continue }
            }
            let wrong = hunk.deleted.joined(separator: " ")
            let right = added.joined(separator: " ")
            if let candidate = judge(wrong: wrong, right: right, isEnglishWord: isEnglishWord) {
                out.append(candidate)
            }
        }
        return out
    }

    static func judge(wrong: String, right: String, isEnglishWord: (String) -> Bool) -> Candidate? {
        guard wrong != right,
              wrong.contains(where: \.isLetter), right.contains(where: \.isLetter)
        else { return nil }
        let wrongWords = wrong.lowercased().split(separator: " ").map(String.init)
        let rightWords = right.lowercased().split(separator: " ").map(String.init)

        // Only capitalization changed ("ramesh" → "Ramesh"): a hint, never forced.
        if wrongWords == rightWords { return Candidate(wrong: wrong, right: right, forced: false) }

        let wrongIsEnglish = wrongWords.allSatisfy(isEnglishWord)
        let rightIsEnglish = rightWords.allSatisfy(isEnglishWord)
        let spelling = similarity(wrong.lowercased(), right.lowercased())

        if wrongIsEnglish && rightIsEnglish {
            // English for English is usually a change of mind ("Monday" → "Tuesday");
            // keep only near-identical spellings like there/their, affect/effect.
            guard spelling >= 0.6, min(wrong.count, right.count) >= 4 else { return nil }
            return Candidate(wrong: wrong, right: right, forced: false)
        }
        // A name or a Hindi/Telugu word on one side: keep it if it sounds alike.
        let sound = similarity(skeleton(wrong), skeleton(right))
        guard max(spelling, sound) >= 0.5 else { return nil }
        return Candidate(wrong: wrong, right: right, forced: !wrongIsEnglish)
    }

    /// Adds new fixes, bumps repeats, and drops a fix the user has now undone.
    public static func merge(
        _ candidates: [Candidate], into list: [LearnedCorrection], now: Date = Date()
    ) -> (list: [LearnedCorrection], learned: [Candidate]) {
        var list = list
        var learned: [Candidate] = []
        for c in candidates {
            let key = c.wrong.lowercased()
            // The user changed it back: the earlier lesson was wrong.
            if let undone = list.firstIndex(where: { $0.right.lowercased() == key && $0.wrong.lowercased() == c.right.lowercased() }) {
                list.remove(at: undone)
                continue
            }
            if let i = list.firstIndex(where: { $0.wrong.lowercased() == key }) {
                list[i].right = c.right
                list[i].forced = c.forced
                list[i].timesSeen += 1
                list[i].lastSeen = now
            } else {
                list.append(LearnedCorrection(wrong: c.wrong, right: c.right, forced: c.forced, lastSeen: now))
            }
            learned.append(c)
        }
        if list.count > maxStored {
            list = Array(list.sorted { $0.lastSeen > $1.lastSeen }.prefix(maxStored))
        }
        return (list, learned)
    }

    // MARK: - Diff

    struct Hunk: Equatable {
        var deleted: [String]
        var inserted: [String]
        var atStart: Bool
        var atEnd: Bool
    }

    /// Words with surrounding punctuation removed ("Aditi," → "Aditi").
    static func tokens(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }
            .filter { !$0.isEmpty }
    }

    /// Word-level LCS diff, grouped into runs of changes between unchanged words.
    static func diff(_ a: [String], _ b: [String]) -> [Hunk] {
        let n = a.count, m = b.count
        var lcs = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var hunks: [Hunk] = []
        var i = 0, j = 0
        var current = Hunk(deleted: [], inserted: [], atStart: true, atEnd: false)
        func close(atEnd: Bool) {
            guard !current.deleted.isEmpty || !current.inserted.isEmpty else { return }
            current.atEnd = atEnd
            hunks.append(current)
        }
        while i < n || j < m {
            if i < n, j < m, a[i] == b[j] {
                close(atEnd: false)
                current = Hunk(deleted: [], inserted: [], atStart: false, atEnd: false)
                i += 1; j += 1
            } else if j < m, i == n || lcs[i][j + 1] >= lcs[i + 1][j] {
                current.inserted.append(b[j]); j += 1
            } else {
                current.deleted.append(a[i]); i += 1
            }
        }
        close(atEnd: true)
        return hunks
    }

    // MARK: - Similarity

    /// 1 − edit distance / longer length.
    static func similarity(_ x: String, _ y: String) -> Double {
        let a = Array(x), b = Array(y)
        guard !a.isEmpty, !b.isEmpty else { return a.isEmpty && b.isEmpty ? 1 : 0 }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in 1...b.count {
                let saved = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
                previous = saved
            }
        }
        return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
    }

    /// A rough sound key: consonants only, similar sounds merged, repeats collapsed,
    /// so "tick hai" ≈ "theek hai" and "a mind he" ≈ "emaindi".
    static func skeleton(_ text: String) -> String {
        var s = text.lowercased().filter(\.isLetter)
        for (from, to) in [("ph", "f"), ("th", "t"), ("dh", "d"), ("kh", "k"), ("gh", "g"), ("bh", "b"), ("ch", "c"), ("sh", "s")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        let merged: [Character: Character] = ["k": "c", "q": "c", "z": "s", "w": "v"]
        var out = ""
        for ch in s where !"aeiouhy".contains(ch) {
            let c = merged[ch] ?? ch
            if out.last != c { out.append(c) }
        }
        return out
    }
}

public extension VoiceFlowConfig {
    /// User replacements first, then forced learned fixes.
    var effectiveReplacements: [Replacement] {
        replacements + learnedCorrections.filter(\.forced).map { Replacement(heard: $0.wrong, written: $0.right) }
    }

    /// The user's vocabulary plus the right side of learned fixes, for the recognizer.
    var recognitionVocabulary: [String] {
        var seen = Set<String>()
        return (vocabulary + profileVocabulary + learnedCorrections.map(\.right)).map(\.trimmed).filter {
            !$0.isEmpty && seen.insert($0.lowercased()).inserted
        }
    }

    /// The most recent fixes, for Claude.
    var recentCorrections: [LearnedCorrection] {
        Array(learnedCorrections.sorted { $0.lastSeen > $1.lastSeen }.prefix(40))
    }
}
