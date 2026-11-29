import AppKit
import ApplicationServices

/// After VoiceFlow pastes text, keeps an eye on that field for a minute and reports what the
/// user changed inside the inserted text, so misheard words can be learned.
///
/// It remembers the field's text before and after the insertion. While the user edits, the
/// part between those two stays "the dictation as it is now". The watch ends when the field
/// changes outside that part (message sent, field cleared), focus moves, a new dictation
/// starts, or after `duration`.
@MainActor
final class EditWatcher {
    /// (inserted text, the same text after the user's edits)
    var onEdited: ((String, String) -> Void)?

    private struct Watch {
        let element: AXUIElement
        let inserted: String
        let prefix: String
        let suffix: String
        var latest: String
        let deadline: Date
    }

    private static let maxCharacters = 20_000
    private static let duration: TimeInterval = 60
    private static let pollInterval: TimeInterval = 0.5

    private var watch: Watch?
    private var timer: Timer?

    var isWatching: Bool { watch != nil }

    /// Call right after the paste.
    func start(inserted: String) {
        finish()
        let text = inserted
        Task { @MainActor [weak self] in
            // Give the app a moment to apply the paste.
            try? await Task.sleep(for: .milliseconds(350))
            guard let self, let element = AXContext.focusedElement(), !AXContext.isSecure(element),
                  let value = AXContext.fullValue(element, maxCharacters: Self.maxCharacters),
                  let range = Self.locate(text, in: value, cursor: AXContext.cursorLocation(element))
            else { return }
            AXUIElementSetMessagingTimeout(element, 0.2)
            let ns = value as NSString
            watch = Watch(
                element: element, inserted: ns.substring(with: range),
                prefix: ns.substring(to: range.location), suffix: ns.substring(from: NSMaxRange(range)),
                latest: ns.substring(with: range), deadline: Date().addingTimeInterval(Self.duration))
            timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
    }

    /// Read the field now, e.g. when Return is pressed (before the app sends and clears it).
    func checkpoint() {
        guard watch != nil else { return }
        _ = read()
    }

    /// End the watch without learning (the dictation was undone).
    func cancel() {
        timer?.invalidate()
        timer = nil
        watch = nil
    }

    /// End the watch and report the edits, if any.
    func finish() {
        timer?.invalidate()
        timer = nil
        guard let done = watch else { return }
        watch = nil
        if done.latest != done.inserted {
            onEdited?(done.inserted, done.latest)
        }
    }

    private func poll() {
        guard let current = watch else { return }
        if Date() >= current.deadline || !read() { finish() }
    }

    /// Updates `latest`; false when the watch should end.
    private func read() -> Bool {
        guard var current = watch else { return false }
        guard let focused = AXContext.focusedElement(), CFEqual(focused, current.element) else { return false }
        guard let value = AXContext.fullValue(current.element, maxCharacters: Self.maxCharacters) else { return false }
        let ns = value as NSString
        let prefixLength = (current.prefix as NSString).length
        let suffixLength = (current.suffix as NSString).length
        guard value.hasPrefix(current.prefix), value.hasSuffix(current.suffix),
              ns.length >= prefixLength + suffixLength
        else { return false }
        current.latest = ns.substring(with: NSRange(location: prefixLength, length: ns.length - prefixLength - suffixLength))
        watch = current
        return true
    }

    /// Where the pasted text sits: ending at the cursor if possible, else its last occurrence.
    static func locate(_ inserted: String, in value: String, cursor: Int?) -> NSRange? {
        let ns = value as NSString
        for candidate in [inserted, inserted.trimmingCharacters(in: .whitespacesAndNewlines)] {
            let length = (candidate as NSString).length
            guard length > 0 else { continue }
            if let cursor, cursor >= length, cursor <= ns.length,
               ns.substring(with: NSRange(location: cursor - length, length: length)) == candidate {
                return NSRange(location: cursor - length, length: length)
            }
            let found = ns.range(of: candidate, options: .backwards)
            if found.location != NSNotFound { return found }
        }
        return nil
    }
}

/// The system spell checker as an "is this an English word" test.
enum EnglishWords {
    static func contains(_ word: String) -> Bool {
        let range = NSSpellChecker.shared.checkSpelling(
            of: word, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return range.location == NSNotFound
    }
}
