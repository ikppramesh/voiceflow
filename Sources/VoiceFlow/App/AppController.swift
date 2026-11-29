import AVFoundation
import VoiceFlowCore
import AppKit

enum AppStatus: Equatable {
    case ready
    case listening(handsFree: Bool, mode: DictationMode)
    case processing
    case needsAccessibility
    case preparing(String)
    case meeting

    var menuTitle: String {
        switch self {
        case .ready: return "VoiceFlow is ready"
        case let .listening(handsFree, mode):
            switch mode {
            case .command: return "Listening for a command…"
            case .translate: return "Listening to translate…"
            case .meeting: return "Recording a meeting…"
            case .dictation: return handsFree ? "Listening (hands-free)…" : "Listening…"
            }
        case .processing: return "Transcribing…"
        case .needsAccessibility: return "Needs Accessibility permission"
        case let .preparing(detail): return detail
        case .meeting: return "Recording a meeting…"
        }
    }

    var symbol: String {
        switch self {
        case .ready: return "wind"
        case .listening: return "waveform"
        case .processing: return "ellipsis.circle"
        case .needsAccessibility: return "exclamationmark.triangle"
        case .preparing: return "arrow.down.circle"
        case .meeting: return "record.circle"
        }
    }
}

/// Orchestrates one dictation: key → mic → transcript → AI edit → paste, plus what happens
/// after (learning from edits, undo) and the long-running jobs (meetings, voice profile).
@MainActor
final class AppController {
    let settings: SettingsStore
    let history: HistoryStore
    let transcription = TranscriptionService()
    let pill = FlowPillController()
    let editWatcher = EditWatcher()
    let meeting = MeetingRecorder()

    private let recorder = AudioRecorder()
    private let hotkeys = HotkeyMonitor()
    private var machine = HotkeyStateMachine()

    private var session: TranscriptionSession?
    private var capture: CaptureContext?
    private var captureError: Error?
    private var processingCount = 0
    private var mutedOutput = false
    private var muteWork: DispatchWorkItem?
    private var accessibilityPoll: Timer?
    private var reprepareWork: DispatchWorkItem?
    private var silenceTimer: Timer?
    private var profileTask: Task<Void, Never>?
    private(set) var lastInsertedText: String?
    private var lastInsertion: Insertion?
    private var watchedCategory: AppCategory = .other

    var onStatusChange: ((AppStatus) -> Void)?
    var hotkeysActive: Bool { hotkeys.isRunning }
    var isHandsFree: Bool { machine.isHandsFree }
    var canUndo: Bool { lastInsertion.map { Date().timeIntervalSince($0.at) < Insertion.lifetime } ?? false }
    var isProfileBuilding: Bool { profileTask != nil }

    private struct CaptureContext {
        let id = UUID()
        var mode: DictationMode
        var handsFree = false
        var activated = false
        var bundleID: String?
        var appName: String?
        var pid: pid_t?
        var windowTitle: String?
        var precedingText: String?
        var selectedText: String?
        var selectionKnown = false
        var isSecureField = false
        var permissions = AppPermissions.all
        var conversationTask: Task<String?, Never>?
        var lastVoiceAt: TimeInterval?
    }

    /// The last paste, for ⌃⌘Z (undo) and ⌃⌘R (raw transcript).
    private struct Insertion {
        static let lifetime: TimeInterval = 300
        var pasted: String
        var raw: String
        var at = Date()
        var keysSince = 0
    }

    init(settings: SettingsStore, history: HistoryStore) {
        self.settings = settings
        self.history = history
    }

    // MARK: - Lifecycle

    func start() {
        recorder.onLevel = { [weak self] level in self?.audioLevel(level) }
        hotkeys.side = settings.config.hotkeySide
        hotkeys.extraTrigger = settings.config.extraTrigger
        hotkeys.onEvent = { [weak self] event in self?.handle(event) ?? false }
        hotkeys.onPasteLast = { [weak self] in self?.pasteLast() }
        hotkeys.onUndoLast = { [weak self] in self?.undoLast(replacingWithRaw: false) }
        hotkeys.onUseRaw = { [weak self] in self?.undoLast(replacingWithRaw: true) }
        hotkeys.onKeyDown = { [weak self] keyCode in
            guard let self else { return }
            self.lastInsertion?.keysSince += 1
            // Return / Enter: read the field before the app sends and clears it.
            if keyCode == 36 || keyCode == 76 { self.editWatcher.checkpoint() }
        }
        editWatcher.onEdited = { [weak self] inserted, edited in self?.learn(inserted: inserted, edited: edited) }
        meeting.onChange = { [weak self] in self?.publishStatus() }
        pill.model.translateTarget = settings.config.translateTarget
        transcription.onAppleStateChange = { [weak self] _ in self?.publishStatus() }
        installHotkeys()
        Task { await transcription.prepare(config: settings.config) }
        publishStatus()
        // Refresh the voice profile a little after launch, when it's due.
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.refreshVoiceProfile(force: false) }
    }

    func shutdown() {
        cancelCapture(silent: true)
        if meeting.isRecording { meeting.cancel(pill: pill) }
        restoreOutputMute()
        hotkeys.stop()
    }

    func settingsChanged(old: VoiceFlowConfig, new: VoiceFlowConfig) {
        hotkeys.side = new.hotkeySide
        hotkeys.extraTrigger = new.extraTrigger
        pill.model.translateTarget = new.translateTarget
        if old.showIdleBar != new.showIdleBar { publishStatus() }
        if old.engine != new.engine || old.recognitionLocales != new.recognitionLocales {
            // Debounced: the language field changes on every keystroke.
            reprepareWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                Task { await self.transcription.prepare(config: self.settings.config, force: true) }
            }
            reprepareWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
        }
    }

    func reprepareEngine() {
        Task { await transcription.prepare(config: settings.config, force: true) }
    }

    private func installHotkeys() {
        if hotkeys.start() {
            Log.app.notice("Hotkey listener active (accessibility trusted: \(Permissions.accessibilityTrusted))")
            accessibilityPoll?.invalidate()
            accessibilityPoll = nil
            publishStatus()
            return
        }
        // Not trusted yet — keep checking until the user flips the switch in System Settings.
        guard accessibilityPoll == nil else { return }
        Log.app.notice("Hotkey listener not active: waiting for Accessibility permission")
        accessibilityPoll = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Permissions.accessibilityTrusted else { return }
                self.installHotkeys()
            }
        }
    }

    // MARK: - Hotkey state machine

    @discardableResult
    private func handle(_ event: HotkeyEvent) -> Bool {
        let result = machine.handle(event)
        for action in result.actions { perform(action) }
        return result.swallow
    }

    func toggleHandsFree() {
        handle(.toggleHandsFree)
    }

    private func perform(_ action: HotkeyAction) {
        switch action {
        case let .startCapture(mode):
            beginCapture(mode: mode)
        case let .scheduleTick(delay):
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.handle(.tick(time: ProcessInfo.processInfo.systemUptime))
            }
        case let .activate(mode, handsFree):
            activate(mode: mode, handsFree: handsFree)
        case let .modeChanged(mode):
            guard capture != nil else { return }
            capture?.mode = mode
            if capture?.activated == true {
                pill.show(.listening(mode: mode, handsFree: capture?.handsFree ?? false))
                readScreenContext()
                publishStatus()
            }
        case .finish:
            finish()
        case let .cancel(silent):
            cancelCapture(silent: silent)
        }
    }

    // MARK: - Capture

    private func beginCapture(mode: DictationMode) {
        captureError = nil
        if meeting.isRecording || meeting.isSummarizing {
            captureError = TranscriptionError.notReady("A meeting is being recorded — stop it from the menu bar first.")
            capture = CaptureContext(mode: mode)
            return
        }
        switch Permissions.microphoneStatus {
        case .authorized:
            break
        case .notDetermined:
            machine.reset()
            Task { _ = await Permissions.requestMicrophone() }
            return
        default:
            // Report it only if the user actually holds the key (not on every ⌥ shortcut).
            captureError = TranscriptionError.missingConfiguration(
                "Microphone access is off. Turn it on in System Settings → Privacy → Microphone.")
            capture = CaptureContext(mode: mode)
            return
        }

        let front = NSWorkspace.shared.frontmostApplication
        let config = settings.config
        var context = CaptureContext(
            mode: mode, bundleID: front?.bundleIdentifier, appName: front?.localizedName,
            pid: front?.processIdentifier)
        context.permissions = config.permissions(for: front?.bundleIdentifier)
        capture = context
        let captureID = context.id
        let onPartial: ((String) -> Void)? = config.livePreview || config.voiceCommands
            ? { [weak self] text in DispatchQueue.main.async { self?.livePartial(text, captureID: captureID) } }
            : nil
        do {
            let newSession = try transcription.makeSession(config: config, bundleID: front?.bundleIdentifier, onPartial: onPartial)
            try recorder.start { buffer in newSession.append(buffer) }
            session = newSession
        } catch {
            Log.app.error("Capture failed to start: \(error.localizedDescription, privacy: .public)")
            captureError = error
        }
    }

    private func activate(mode: DictationMode, handsFree: Bool) {
        if let error = captureError {
            captureError = nil
            machine.reset()
            capture = nil
            recorder.stop()
            pill.flash(error.localizedDescription, isError: true)
            Sounds.error()
            return
        }
        guard session != nil, var current = capture else { return }
        editWatcher.finish()  // learn from the last dictation before starting a new one
        current.activated = true
        current.handsFree = handsFree
        current.mode = mode
        capture = current

        pill.show(.listening(mode: mode, handsFree: handsFree))
        if settings.config.playSounds { Sounds.start() }
        if settings.config.muteAudioWhileDictating { scheduleMute() }
        readScreenContext()
        startConversationCapture()
        if handsFree { startSilenceTimer() }
        publishStatus()
    }

    /// Live transcript: the preview in the pill, and "stop listening" / "cancel dictation".
    private func livePartial(_ text: String, captureID: UUID) {
        guard let current = capture, current.id == captureID, current.activated else { return }
        if settings.config.livePreview { pill.model.setLive(String(text.suffix(220))) }
        guard current.handsFree else { return }
        switch VoiceCommands.liveCommand(in: text, enabled: settings.config.voiceCommands) {
        case .stop: handle(.toggleHandsFree)
        case .cancel: handle(.escapeDown)
        case nil: break
        }
    }

    private func audioLevel(_ level: Float) {
        pill.model.push(level: level)
        if level > 0.22, capture?.activated == true {
            capture?.lastVoiceAt = ProcessInfo.processInfo.systemUptime
        }
    }

    /// Hands-free: finish by itself after a stretch of silence, once something was said.
    private func startSilenceTimer() {
        silenceTimer?.invalidate()
        let limit = TimeInterval(settings.config.handsFreeAutoStopSeconds)
        guard limit > 0 else { return }
        silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, let current = self.capture, current.handsFree else {
                    timer.invalidate()
                    return
                }
                if let last = current.lastVoiceAt, ProcessInfo.processInfo.systemUptime - last > limit {
                    timer.invalidate()
                    self.handle(.toggleHandsFree)
                }
            }
        }
    }

    /// Context from the focused field: text before the cursor, selection, window title.
    private func readScreenContext() {
        guard var current = capture else { return }
        let allowed = current.permissions.screenContext
        if allowed, let pid = current.pid, current.windowTitle == nil {
            current.windowTitle = AXContext.focusedWindowTitle(pid: pid)
        }
        if let element = AXContext.focusedElement() {
            current.isSecureField = AXContext.isSecure(element)
            if !current.isSecureField {
                if allowed, current.precedingText == nil {
                    current.precedingText = AXContext.precedingText(element, maxCharacters: 600)
                }
                if current.mode == .command {
                    let selection = AXContext.selectedText(element)
                    current.selectionKnown = selection.known
                    current.selectedText = selection.text
                }
            }
        }
        capture = current
    }

    /// Reply mode: in mail and chat apps, read the visible conversation while the user talks.
    private func startConversationCapture() {
        guard var current = capture, current.conversationTask == nil, settings.config.useConversationContext,
              current.permissions.screenContext, !current.isSecureField, current.mode != .meeting,
              let pid = current.pid
        else { return }
        let category = AppClassifier.category(bundleID: current.bundleID, windowTitle: current.windowTitle)
        guard [.email, .workMessages, .personalMessages].contains(category) else { return }
        nonisolated(unsafe) let focused = AXContext.focusedElement()
        current.conversationTask = Task.detached(priority: .userInitiated) {
            AXContext.visibleConversation(pid: pid, excluding: focused)
        }
        capture = current
    }

    private func finish() {
        silenceTimer?.invalidate()
        guard let activeSession = session, var current = capture else {
            cancelCapture(silent: true)
            return
        }
        let seconds = recorder.stop()
        session = nil
        capture = nil
        restoreOutputMute()

        guard seconds >= 0.3 else {
            activeSession.cancel()
            pill.rest()
            publishStatus()
            return
        }
        if settings.config.playSounds { Sounds.stop() }
        pill.show(.processing(mode: current.mode))
        processingCount += 1
        publishStatus()

        let config = settings.config
        let permissions = current.permissions
        Task { @MainActor in
            defer {
                processingCount -= 1
                publishStatus()
            }
            var transcript: String?
            do {
                let raw = try await activeSession.finish()
                transcript = raw
                if current.mode == .command, current.selectedText == nil, !current.selectionKnown {
                    current.selectedText = await TextInserter.copySelectionViaClipboard()
                }
                let conversation = await current.conversationTask?.value
                let category = AppClassifier.category(bundleID: current.bundleID, windowTitle: current.windowTitle)
                let context = DictationContext(
                    mode: current.mode, appName: current.appName, bundleID: current.bundleID,
                    windowTitle: permissions.screenContext ? current.windowTitle : nil, category: category,
                    precedingText: permissions.screenContext ? current.precedingText : nil,
                    selectedText: current.selectedText, conversation: conversation)
                let output = try await DictationPipeline.makeDefault(config: config, cloudAllowed: permissions.cloudAI)
                    .run(transcript: raw, context: context)

                var outcome = TextInserter.Outcome.pasted
                if !output.text.isEmpty {
                    outcome = await TextInserter.insert(output.text, restoreClipboard: config.restoreClipboard)
                    lastInsertedText = output.text.trimmed
                    lastInsertion = Insertion(pasted: output.text, raw: raw.trimmed)
                }
                await run(output.commands)
                Log.app.notice("Dictation inserted: \(seconds, format: .fixed(precision: 1))s audio, \(raw.count) → \(output.text.count) chars, model \(output.model ?? "none", privacy: .public)")
                if permissions.history, !current.isSecureField, !output.text.isEmpty {
                    history.add(HistoryEntry(
                        appName: current.appName, bundleID: current.bundleID, mode: current.mode, rawText: raw,
                        finalText: output.text.trimmed, audioSeconds: seconds, aiUsed: output.aiUsed, model: output.model))
                    refreshVoiceProfile(force: false)
                }
                if permissions.learning, current.mode == .dictation, !current.isSecureField, outcome == .pasted,
                   !output.text.isEmpty, output.commands.isEmpty {
                    watchedCategory = category
                    editWatcher.start(inserted: output.text)
                }
                if let warning = output.warning {
                    pill.flash(warning, isError: true, seconds: 4)
                } else if outcome == .pastedAndKeptOnClipboard {
                    pill.flash("Also copied to the clipboard", isError: false, seconds: 1.6)
                } else {
                    pill.rest()
                }
            } catch PipelineError.emptyTranscript {
                pill.flash("No speech detected", isError: false, seconds: 1.4)
            } catch {
                Log.app.error("Dictation failed: \(error.localizedDescription, privacy: .public)")
                // Never lose what was said: keep the raw transcript in History and for ⌃⌘V.
                if let raw = transcript?.trimmed, !raw.isEmpty {
                    lastInsertedText = raw
                    if permissions.history, !current.isSecureField {
                        history.add(HistoryEntry(
                            appName: current.appName, bundleID: current.bundleID, mode: current.mode, rawText: raw,
                            finalText: raw, audioSeconds: seconds, aiUsed: false))
                    }
                    pill.flash("\(error.localizedDescription) Your words are saved in History.", isError: true, seconds: 4)
                } else {
                    pill.flash(error.localizedDescription, isError: true, seconds: 4)
                }
                Sounds.error()
            }
        }
    }

    /// Spoken commands that act after inserting ("send it").
    private func run(_ commands: [VoiceCommand]) async {
        for command in commands {
            switch command {
            case .pressReturn:
                try? await Task.sleep(for: .milliseconds(180))
                TextInserter.postKeystroke(keyCode: 36, flags: [])
            }
        }
    }

    // MARK: - Undo / raw transcript

    /// ⌃⌘Z removes the last dictation; ⌃⌘R puts the unedited transcript in its place.
    func undoLast(replacingWithRaw: Bool) {
        guard let last = lastInsertion, Date().timeIntervalSince(last.at) < Insertion.lifetime else {
            pill.flash("Nothing to undo", isError: false, seconds: 1.4)
            return
        }
        editWatcher.cancel()
        let leading = last.pasted.first?.isWhitespace == true ? " " : ""
        let replacement = replacingWithRaw ? leading + last.raw : nil
        let restore = settings.config.restoreClipboard

        // Preferred: select exactly the inserted text through Accessibility.
        if let element = AXContext.focusedElement(), !AXContext.isSecure(element),
           let value = AXContext.fullValue(element, maxCharacters: 200_000),
           let range = EditWatcher.locate(last.pasted, in: value, cursor: AXContext.cursorLocation(element)),
           AXContext.select(range, in: element) {
            Task { @MainActor in
                if let replacement {
                    _ = await TextInserter.insert(replacement, restoreClipboard: restore)
                } else if !AXContext.replaceSelection(with: "", in: element) {
                    TextInserter.postKeystroke(keyCode: 51, flags: [])  // Delete
                }
            }
            finishUndo(replacement: replacement, raw: last.raw)
            return
        }
        // Fallback: the app's own undo, safe only if nothing was typed since the paste.
        guard last.keysSince == 0 else {
            pill.flash("Can't undo here after typing — use ⌘Z in the app", isError: true, seconds: 2.4)
            return
        }
        TextInserter.postKeystroke(keyCode: 6, flags: .maskCommand)  // ⌘Z
        if let replacement {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                _ = await TextInserter.insert(replacement, restoreClipboard: restore)
            }
        }
        finishUndo(replacement: replacement, raw: last.raw)
    }

    private func finishUndo(replacement: String?, raw: String) {
        if let replacement {
            lastInsertion = Insertion(pasted: replacement, raw: raw)
            lastInsertedText = replacement.trimmed
            pill.flash("Replaced with what you said", isError: false, seconds: 1.4)
        } else {
            lastInsertion = nil
            pill.flash("Removed the last dictation", isError: false, seconds: 1.4)
        }
    }

    // MARK: - Learning

    /// Keeps the words the user fixed by hand, and how they reword things, for next time.
    private func learn(inserted: String, edited: String) {
        let config = settings.config
        guard config.learnFromEdits else { return }
        if config.learnStyle, StyleLearner.isStyleExample(inserted: inserted, edited: edited) {
            settings.config.styleExampleStore = StyleLearner.add(
                StyleExample(category: watchedCategory, before: inserted.trimmed, after: edited.trimmed),
                to: config.styleExampleStore)
            Log.app.notice("Kept a style example for \(self.watchedCategory.rawValue, privacy: .public)")
        }
        let candidates = CorrectionLearner.corrections(
            inserted: inserted, edited: edited, isEnglishWord: EnglishWords.contains)
        guard !candidates.isEmpty else { return }
        let merged = CorrectionLearner.merge(candidates, into: settings.config.learnedCorrections)
        settings.config.learnedCorrections = merged.list
        guard !merged.learned.isEmpty else { return }
        let summary = merged.learned.map { "\($0.wrong) → \($0.right)" }.joined(separator: ", ")
        Log.app.notice("Learned \(merged.learned.count) correction(s) from edits")
        pill.flash("Learned: \(summary)", isError: false, seconds: 2.4)
    }

    /// Rebuilds the voice profile (names, terms, Hindi/Telugu words, style per app) from
    /// History with the stronger model: when due, or right now from the menu.
    func refreshVoiceProfile(force: Bool) {
        let config = settings.config
        guard profileTask == nil else { return }
        guard force || config.profileIsDue(entryCount: history.entries.count) else { return }
        let key = config.effectiveAnthropicKey
        guard config.aiCleanupEnabled, !key.isEmpty, config.localAI != .always else {
            if force { pill.flash("The voice profile needs an Anthropic key (and local-only AI off)", isError: true, seconds: 3) }
            return
        }
        let entries = history.entries.filter { config.permissions(for: $0.bundleID).cloudAI && $0.mode == .dictation }
        guard entries.count >= (force ? 3 : VoiceProfileBuilder.minimumEntries) else {
            if force { pill.flash("Dictate a little more first — the profile learns from History", isError: false, seconds: 3) }
            return
        }
        let model = ModelRouter.model(for: .advanced, config: config).model
        let user = VoiceProfileBuilder.userMessage(entries: entries) {
            AppClassifier.category(bundleID: $0.bundleID, windowTitle: nil)
        }
        if force { pill.flash("Building your voice profile…", isError: false, seconds: 2) }
        profileTask = Task { @MainActor in
            defer { profileTask = nil }
            do {
                let claude = ClaudeRewriter(apiKey: key, model: model, effort: "medium", timeout: 90, maxTokens: 8000)
                let object = try await claude.completeJSON(
                    system: VoiceProfileBuilder.systemPrompt, user: user, schema: VoiceProfileBuilder.schema)
                let result = VoiceProfileBuilder.parse(object)
                settings.config.profileVocabulary = result.vocabulary
                settings.config.styleNotes = result.styleNotes
                settings.config.profileUpdatedAt = Date()
                settings.config.profileEntryCount = history.entries.count
                Log.app.notice("Voice profile updated: \(result.vocabulary.count) words, \(result.styleNotes.count) style notes")
                if force { pill.flash("Voice profile updated: \(result.vocabulary.count) words learned", isError: false, seconds: 2.4) }
            } catch {
                Log.app.error("Voice profile failed: \(error.localizedDescription, privacy: .public)")
                if force { pill.flash("Voice profile failed: \(error.localizedDescription)", isError: true, seconds: 3) }
            }
        }
    }

    // MARK: - Meetings

    func toggleMeeting() {
        if meeting.isRecording {
            Task { await meeting.stop(config: settings.config, history: history, pill: pill) }
            return
        }
        guard capture == nil, !meeting.isSummarizing else { return }
        do {
            try meeting.start(config: settings.config, transcription: transcription, pill: pill)
        } catch {
            pill.flash(error.localizedDescription, isError: true, seconds: 3)
        }
        publishStatus()
    }

    // MARK: - Clipboard helpers

    /// Copies a past dictation so it can be pasted anywhere with ⌘V.
    func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        pill.flash("Copied — press ⌘V to paste anywhere", isError: false, seconds: 1.6)
    }

    private func cancelCapture(silent: Bool) {
        silenceTimer?.invalidate()
        recorder.stop()
        session?.cancel()
        capture?.conversationTask?.cancel()
        session = nil
        capture = nil
        captureError = nil
        restoreOutputMute()
        if !silent { pill.rest() }
        publishStatus()
    }

    func pasteLastFromMenu() { pasteLast() }

    private func pasteLast() {
        guard let text = lastInsertedText, !text.isEmpty else {
            pill.flash("Nothing dictated yet", isError: false, seconds: 1.4)
            return
        }
        Task { _ = await TextInserter.insert(text, restoreClipboard: settings.config.restoreClipboard) }
    }

    // MARK: - Mute other audio

    private func scheduleMute() {
        muteWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.session != nil else { return }
            if SystemAudio.isMuted() == false, SystemAudio.setMuted(true) {
                self.mutedOutput = true
            }
        }
        muteWork = work
        // After the start sound has played.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func restoreOutputMute() {
        muteWork?.cancel()
        muteWork = nil
        if mutedOutput {
            SystemAudio.setMuted(false)
            mutedOutput = false
        }
    }

    // MARK: - Status

    private func publishStatus() {
        let status = currentStatus
        onStatusChange?(status)
        guard !meeting.isRecording else { return }  // the pill shows the meeting
        pill.setIdle(idleStatus(for: status), visible: settings.config.showIdleBar)
    }

    private func idleStatus(for status: AppStatus) -> IdleStatus {
        if case .needsAccessibility = status {
            return .needsPermission("Allow Accessibility so ⌥ works — see VoiceFlow's menu")
        }
        if Permissions.microphoneStatus == .denied || Permissions.microphoneStatus == .restricted {
            return .needsPermission("Microphone access is off")
        }
        if case let .preparing(detail) = status { return .preparing(detail) }
        return .ready
    }

    var currentStatus: AppStatus {
        if !hotkeys.isRunning { return .needsAccessibility }
        if meeting.isRecording { return .meeting }
        if let capture, capture.activated {
            return .listening(handsFree: capture.handsFree, mode: capture.mode)
        }
        if processingCount > 0 || meeting.isSummarizing { return .processing }
        if settings.config.engine == .appleOnDevice {
            switch transcription.appleState {
            case .preparing, .downloading: return .preparing(transcription.appleState.summary)
            default: break
            }
        }
        return .ready
    }
}
