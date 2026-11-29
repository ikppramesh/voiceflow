import Foundation

public enum DictationMode: String, Codable, Equatable, Sendable {
    /// Speak → cleaned-up text is typed at the cursor.
    case dictation
    /// Speak an instruction → selected text is rewritten (or new text is written).
    case command
    /// Speak in any language → the translation is typed (hold ⌥ + ⇧).
    case translate
    /// A long recording turned into notes.
    case meeting
}

/// Keyboard facts the event tap reports, already filtered to the ones that matter.
public enum HotkeyEvent: Equatable, Sendable {
    /// The configured Option key went down.
    case triggerDown(time: TimeInterval, controlHeld: Bool, otherModifiersHeld: Bool, shiftHeld: Bool = false)
    case triggerUp(time: TimeInterval)
    /// Control was pressed while the trigger is held → Command Mode.
    case controlDown
    /// Shift was pressed while the trigger is held → Translate.
    case shiftDown
    /// ⌘ went down. `otherModifiersHeld`: ⌥, ⌃, ⇧ or fn was already down.
    case commandDown(time: TimeInterval, otherModifiersHeld: Bool)
    case commandUp(time: TimeInterval)
    /// ⇧, fn or the other Option key went down — the user is doing a shortcut.
    case otherModifierDown
    /// A regular key or mouse button — the user is doing a shortcut or Option-click.
    case otherKeyDown
    case escapeDown
    /// Timer fired after `activationDelay`.
    case tick(time: TimeInterval)
    /// Menu item: start/stop hands-free dictation.
    case toggleHandsFree
}

public enum HotkeyAction: Equatable, Sendable {
    /// Start the microphone silently. Starting at key-down means the first word isn't clipped.
    case startCapture(DictationMode)
    case scheduleTick(after: TimeInterval)
    /// The hold is real (not a tap or shortcut): show the pill and play the start sound.
    case activate(DictationMode, handsFree: Bool)
    case modeChanged(DictationMode)
    /// Stop recording, transcribe, clean up and insert.
    case finish
    /// Discard the recording. `silent` = it was never shown to the user.
    case cancel(silent: Bool)
}

public struct HotkeyResult: Equatable, Sendable {
    public var actions: [HotkeyAction]
    /// Whether the event tap should swallow the key event (e.g. Esc that cancelled dictation).
    public var swallow: Bool
    public init(_ actions: [HotkeyAction] = [], swallow: Bool = false) {
        self.actions = actions
        self.swallow = swallow
    }
    public static let none = HotkeyResult()
}

/// Push-to-talk on a modifier key:
/// - hold ⌥ → talk, release → insert
/// - tap ⌘ twice → hands-free; tap ⌘ once more to stop and insert, Esc to cancel
///   (⌘ shortcuts like ⌘C or ⌘Tab while listening don't stop it: only a clean ⌘ tap does)
/// - hold ⌥ and add ⌃ → Command Mode; add ⇧ → Translate
/// - ⌥ used as part of a shortcut (⌥+key, ⌘⌥…, ⌥-click) → silently ignored
public struct HotkeyStateMachine: Sendable {
    public enum State: Equatable, Sendable {
        case idle
        /// Key is down, mic is running, but we don't know yet if this is a hold or a shortcut.
        case pending(downAt: TimeInterval, mode: DictationMode)
        case holding(mode: DictationMode)
        case handsFree(mode: DictationMode)
    }

    public private(set) var state: State = .idle
    public var activationDelay: TimeInterval
    /// Longest gap between the two ⌘ taps.
    public var doubleTapWindow: TimeInterval
    /// Longest ⌘ press that still counts as a tap.
    public var maxTapDuration: TimeInterval
    /// When the current ⌘ press started, while no other key has joined it.
    private var commandPressAt: TimeInterval?
    private var lastCommandTapUpAt: TimeInterval?

    public init(activationDelay: TimeInterval = 0.18, doubleTapWindow: TimeInterval = 0.4, maxTapDuration: TimeInterval = 0.35) {
        self.activationDelay = activationDelay
        self.doubleTapWindow = doubleTapWindow
        self.maxTapDuration = maxTapDuration
    }

    public var isBusy: Bool { state != .idle }

    public var isHandsFree: Bool {
        if case .handsFree = state { return true }
        return false
    }

    /// Back to idle without emitting actions (used when capture failed to start).
    public mutating func reset() {
        state = .idle
        commandPressAt = nil
        lastCommandTapUpAt = nil
    }

    /// Tracks ⌘ taps. Returns true when this ⌘ release completes a clean tap.
    private mutating func trackCommand(_ event: HotkeyEvent) -> Bool {
        switch event {
        case let .commandDown(time, others):
            commandPressAt = others ? nil : time
            if others { lastCommandTapUpAt = nil }
        case let .commandUp(time):
            defer { commandPressAt = nil }
            if let down = commandPressAt, time - down <= maxTapDuration { return true }
            lastCommandTapUpAt = nil
        case .otherKeyDown, .otherModifierDown, .triggerDown, .controlDown, .shiftDown, .escapeDown:
            // ⌘ was part of a shortcut (⌘C, ⌘-click, ⌘⌥…): not a tap.
            commandPressAt = nil
            lastCommandTapUpAt = nil
        default:
            break
        }
        return false
    }

    public mutating func handle(_ event: HotkeyEvent) -> HotkeyResult {
        switch state {
        case .idle:
            return handleIdle(event)

        case let .pending(downAt, mode):
            switch event {
            case let .tick(time):
                guard time - downAt >= activationDelay - 0.001 else { return .none }
                state = .holding(mode: mode)
                return HotkeyResult([.activate(mode, handsFree: false)])
            case .triggerUp:
                // A quick tap of ⌥: nothing to dictate.
                state = .idle
                return HotkeyResult([.cancel(silent: true)])
            case .controlDown:
                state = .pending(downAt: downAt, mode: .command)
                return HotkeyResult([.modeChanged(.command)])
            case .shiftDown:
                state = .pending(downAt: downAt, mode: .translate)
                return HotkeyResult([.modeChanged(.translate)])
            case .otherKeyDown, .otherModifierDown, .escapeDown, .commandDown:
                state = .idle
                return HotkeyResult([.cancel(silent: true)])
            default:
                return .none
            }

        case let .holding(mode):
            switch event {
            case .triggerUp:
                state = .idle
                return HotkeyResult([.finish])
            case .controlDown:
                guard mode != .command else { return .none }
                state = .holding(mode: .command)
                return HotkeyResult([.modeChanged(.command)])
            case .shiftDown:
                guard mode == .dictation else { return .none }
                state = .holding(mode: .translate)
                return HotkeyResult([.modeChanged(.translate)])
            case .otherKeyDown, .otherModifierDown, .commandDown:
                state = .idle
                return HotkeyResult([.cancel(silent: false)])
            case .escapeDown:
                state = .idle
                return HotkeyResult([.cancel(silent: false)], swallow: true)
            default:
                return .none
            }

        case .handsFree:
            if trackCommand(event) {
                // A clean ⌘ tap: stop. It fires on release, so ⌘ isn't held during the paste.
                state = .idle
                lastCommandTapUpAt = nil
                return HotkeyResult([.finish])
            }
            switch event {
            case .toggleHandsFree:
                state = .idle
                return HotkeyResult([.finish])
            case .escapeDown:
                state = .idle
                return HotkeyResult([.cancel(silent: false)], swallow: true)
            default:
                // Typing, clicking, ⌥, ⌘ shortcuts: hands-free keeps listening.
                return .none
            }
        }
    }

    private mutating func handleIdle(_ event: HotkeyEvent) -> HotkeyResult {
        let pressAt = commandPressAt
        if trackCommand(event), case let .commandUp(time) = event {
            if let last = lastCommandTapUpAt, let pressAt, pressAt - last <= doubleTapWindow {
                // Second clean ⌘ tap: start listening hands-free.
                lastCommandTapUpAt = nil
                state = .handsFree(mode: .dictation)
                return HotkeyResult([.startCapture(.dictation), .activate(.dictation, handsFree: true)])
            }
            lastCommandTapUpAt = time
            return .none
        }
        switch event {
        case let .triggerDown(time, controlHeld, otherModifiersHeld, shiftHeld):
            guard !otherModifiersHeld else { return .none }
            let mode: DictationMode = controlHeld ? .command : (shiftHeld ? .translate : .dictation)
            state = .pending(downAt: time, mode: mode)
            return HotkeyResult([.startCapture(mode), .scheduleTick(after: activationDelay)])
        case .toggleHandsFree:
            state = .handsFree(mode: .dictation)
            return HotkeyResult([.startCapture(.dictation), .activate(.dictation, handsFree: true)])
        default:
            return .none
        }
    }
}
