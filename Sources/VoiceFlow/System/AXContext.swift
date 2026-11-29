import AppKit
import ApplicationServices

/// Reads the focused text field through the Accessibility API: text before the cursor
/// (context for the AI editor), the selection (Command Mode), and the window title.
enum AXContext {
    private static let timeout: Float = 0.25

    static func focusedElement() -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        return element(system, kAXFocusedUIElementAttribute)
    }

    static func isSecure(_ element: AXUIElement) -> Bool {
        string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String)
            || string(element, kAXRoleAttribute) == "AXSecureTextField"
    }

    /// `known` is false when the app doesn't expose a selection at all.
    static func selectedText(_ element: AXUIElement) -> (known: Bool, text: String?) {
        guard let value = attribute(element, kAXSelectedTextAttribute) else { return (false, nil) }
        guard let text = value as? String, !text.isEmpty else { return (true, nil) }
        return (true, text)
    }

    static func precedingText(_ element: AXUIElement, maxCharacters: Int) -> String? {
        guard let range = selectedRange(element) else { return nil }
        let end = range.location
        guard end > 0 else { return "" }
        let start = max(0, end - maxCharacters)

        // Cheap path: ask for just the slice we need.
        var slice = CFRange(location: start, length: end - start)
        if let axRange = AXValueCreate(.cfRange, &slice) {
            var out: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element, kAXStringForRangeParameterizedAttribute as CFString, axRange, &out) == .success,
               let text = out as? String {
                return text
            }
        }
        // Fallback: the whole value, unless the document is huge.
        if let count = attribute(element, kAXNumberOfCharactersAttribute) as? Int, count > 50_000 { return nil }
        guard let value = string(element, kAXValueAttribute) else { return nil }
        let ns = value as NSString
        guard end <= ns.length else { return nil }
        return ns.substring(with: NSRange(location: start, length: end - start))
    }

    /// The whole text of a field, unless it's a large document.
    static func fullValue(_ element: AXUIElement, maxCharacters: Int) -> String? {
        if let count = attribute(element, kAXNumberOfCharactersAttribute) as? Int, count > maxCharacters { return nil }
        guard let value = string(element, kAXValueAttribute), (value as NSString).length <= maxCharacters else { return nil }
        return value
    }

    /// Cursor position (UTF-16 offset), if the app reports one.
    static func cursorLocation(_ element: AXUIElement) -> Int? {
        selectedRange(element)?.location
    }

    /// Selects a range in a text field. False when the app doesn't allow it.
    static func select(_ range: NSRange, in element: AXUIElement) -> Bool {
        var cf = CFRange(location: range.location, length: range.length)
        guard let value = AXValueCreate(.cfRange, &cf) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    /// Replaces the selection with `text` ("" deletes it). False when the app doesn't allow it.
    static func replaceSelection(with text: String, in element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }

    /// The text visible in the focused window (an email thread, a chat), for reply context.
    /// Walks the Accessibility tree in reading order within a time and size budget and keeps
    /// the end, where the newest messages usually are. Skips the field being typed into.
    /// Safe to call off the main thread.
    static func visibleConversation(pid: pid_t, excluding focused: AXUIElement?, maxCharacters: Int = 3000) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        let deadline = Date().addingTimeInterval(0.35)
        var pieces: [String] = []
        var visited = 0
        var lastPiece = ""

        func walk(_ node: AXUIElement, depth: Int) {
            guard depth < 40, visited < 4000, Date() < deadline else { return }
            visited += 1
            if let focused, CFEqual(node, focused) { return }
            let role = string(node, kAXRoleAttribute) ?? ""
            if role == "AXSecureTextField" { return }
            if ["AXStaticText", "AXTextArea", "AXHeading", "AXLink"].contains(role) {
                let text = (string(node, kAXValueAttribute) ?? string(node, kAXTitleAttribute) ?? string(node, kAXDescriptionAttribute) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if text.count > 1, text != lastPiece {
                    pieces.append(text)
                    lastPiece = text
                }
                if role == "AXStaticText" { return }
            }
            guard let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
            for child in children { walk(child, depth: depth + 1) }
        }
        walk(window, depth: 0)
        let joined = pieces.joined(separator: "\n")
        guard joined.count > 20 else { return nil }
        return String(joined.suffix(maxCharacters))
    }

    static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let window = element(app, kAXFocusedWindowAttribute) else { return nil }
        return string(window, kAXTitleAttribute)
    }

    // MARK: - Helpers

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func element(_ parent: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(parent, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? {
        attribute(element, name) as? String
    }

    private static func selectedRange(_ element: AXUIElement) -> CFRange? {
        guard let value = attribute(element, kAXSelectedTextRangeAttribute),
              CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }
}
