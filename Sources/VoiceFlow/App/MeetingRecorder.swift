import AppKit
import VoiceFlowCore

/// Records a meeting or long voice note on-device, then turns the transcript into notes
/// (summary, decisions, action items) with Claude, saves them as Markdown and adds them to History.
@MainActor
final class MeetingRecorder {
    private let recorder = AudioRecorder()
    private var session: TranscriptionSession?
    private var startedAt: Date?
    private(set) var isSummarizing = false

    var isRecording: Bool { session != nil }
    var onChange: (() -> Void)?

    func start(config: VoiceFlowConfig, transcription: TranscriptionService, pill: FlowPillController) throws {
        guard session == nil else { return }
        let newSession = try transcription.makeMeetingSession(config: config) { [weak pill] text in
            DispatchQueue.main.async { pill?.model.setLive(String(text.suffix(160))) }
        }
        recorder.onLevel = { [weak pill] level in pill?.model.push(level: level) }
        try recorder.start { buffer in newSession.append(buffer) }
        session = newSession
        startedAt = Date()
        pill.model.meetingStartedAt = startedAt
        pill.show(.listening(mode: .meeting, handsFree: true))
        Log.app.notice("Meeting recording started")
        onChange?()
    }

    func cancel(pill: FlowPillController) {
        recorder.stop()
        session?.cancel()
        session = nil
        pill.model.meetingStartedAt = nil
        pill.rest()
        onChange?()
    }

    /// Stops, transcribes, summarizes, saves. Returns the notes file, if one was written.
    func stop(config: VoiceFlowConfig, history: HistoryStore, pill: FlowPillController) async {
        guard let active = session, let started = startedAt else { return }
        let seconds = recorder.stop()
        session = nil
        pill.model.meetingStartedAt = nil
        pill.show(.processing(mode: .meeting))
        isSummarizing = true
        onChange?()
        defer {
            isSummarizing = false
            onChange?()
        }

        let transcript: String
        do {
            transcript = try await active.finish().trimmed
        } catch {
            pill.flash("Couldn't transcribe the meeting: \(error.localizedDescription)", isError: true, seconds: 4)
            return
        }
        guard !transcript.isEmpty else {
            pill.flash("No speech recorded", isError: false, seconds: 2)
            return
        }
        let minutes = max(1, Int((seconds / 60).rounded()))

        var notes = MeetingNotes(title: "Meeting transcript", summary: "", keyPoints: [], decisions: [], actionItems: [])
        var warning: String?
        let key = config.effectiveAnthropicKey
        if config.aiCleanupEnabled, !key.isEmpty, config.localAI != .always {
            let model = ModelRouter.model(for: .advanced, config: config).model
            let claude = ClaudeRewriter(apiKey: key, model: model, effort: "medium", timeout: 120, maxTokens: 16000)
            do {
                let object = try await claude.completeJSON(
                    system: MeetingNotes.systemPrompt,
                    user: MeetingNotes.userMessage(transcript: transcript, minutes: minutes),
                    schema: MeetingNotes.schema)
                notes = MeetingNotes.parse(object)
            } catch {
                warning = "Notes couldn't be written (\(error.localizedDescription)); the transcript is saved."
            }
        } else {
            warning = "Add an Anthropic key for meeting notes; the transcript is saved."
        }

        let folder = Self.folder(config)
        let file = folder.appendingPathComponent(notes.fileName(date: started))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try notes.markdown(date: started, minutes: minutes, transcript: transcript)
                .write(to: file, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(file)
        } catch {
            warning = "Couldn't save the notes file: \(error.localizedDescription)"
        }
        if config.keepHistory {
            history.add(HistoryEntry(
                date: started, appName: "Meeting", mode: .meeting, rawText: transcript,
                finalText: notes.historyText.isEmpty ? transcript : notes.historyText,
                audioSeconds: seconds, aiUsed: warning == nil))
        }
        Log.app.notice("Meeting saved: \(minutes) min")
        if let warning {
            pill.flash(warning, isError: true, seconds: 5)
        } else {
            pill.flash("Meeting notes saved: \(notes.title)", isError: false, seconds: 3)
        }
    }

    static func folder(_ config: VoiceFlowConfig) -> URL {
        let custom = (config.meetingFolder.trimmed as NSString).expandingTildeInPath
        if !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoiceFlow Meetings", isDirectory: true)
    }
}
