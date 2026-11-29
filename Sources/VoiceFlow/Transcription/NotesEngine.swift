import FluidAudio
import Foundation
import VoiceFlowCore

/// Free, fully on-device transcription of a whole recording with speaker labels:
/// ffmpeg (any format → 16 kHz mono WAV) → whisper.cpp (words, Telugu/Hindi/English) →
/// FluidAudio (who spoke when, on the Neural Engine) → each Whisper segment gets the speaker it overlaps most.
/// Used by `VoiceFlow --notes <file>`, which the OpenClaw Notes tab calls. Nothing leaves the Mac.
enum NotesEngine {
    struct Segment: Codable {
        var speaker: String
        var start: Double
        var end: Double
        var text: String
    }

    struct Result: Codable {
        var engine: String
        var language: String
        var text: String
        var speakers: Int
        var segments: [Segment]
    }

    static let defaultModel = "~/Library/Application Support/VoiceFlow/models/ggml-large-v3-turbo-q5_0.bin"

    static func run(path: String, config: VoiceFlowConfig, language: String?, diarize: Bool) async throws -> Result {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("voiceflow-notes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. Any phone format (webm/opus, m4a, mp3…) → 16 kHz mono WAV.
        let wav = tmp.appendingPathComponent("audio.wav")
        let ffmpeg = try firstExisting(["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"], "ffmpeg not found. Install it with `brew install ffmpeg`.")
        try runProcess(ffmpeg, ["-nostdin", "-loglevel", "error", "-y", "-i", path, "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", wav.path])

        // 2. Words with timestamps from whisper.cpp.
        let binary = config.whisperCppBinary.trimmed.isEmpty ? "/opt/homebrew/bin/whisper-cli" : config.whisperCppBinary.trimmed
        let configured = (config.whisperCppModel.trimmed as NSString).expandingTildeInPath
        let model = FileManager.default.fileExists(atPath: configured) ? configured : (defaultModel as NSString).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: model) else {
            throw TranscriptionError.missingConfiguration("No Whisper model at \(model). Download ggml-large-v3-turbo-q5_0.bin from huggingface.co/ggerganov/whisper.cpp.")
        }
        let prompt = config.languageProfile.whisperPrompt(vocabulary: config.recognitionVocabulary)
        /// One whisper.cpp pass over [offset, offset+duration) seconds (whole file when nil), language detected per pass.
        func whisper(_ offset: Double?, _ duration: Double?, _ tag: String) throws -> (language: String, segments: [Segment]) {
            let base = tmp.appendingPathComponent("out-\(tag)").path
            var input = wav.path
            if let offset, let duration {
                // whisper.cpp's own -ot/-d run past the window, so cut the turn into its own clip
                input = base + ".wav"
                try runProcess(ffmpeg, ["-nostdin", "-loglevel", "error", "-y", "-ss", String(format: "%.3f", offset), "-t", String(format: "%.3f", duration), "-i", wav.path, "-c:a", "pcm_s16le", input])
            }
            var args = ["-m", model, "-f", input, "-l", language ?? "auto", "-oj", "-of", base, "-np", "-t", "8"]
            if let prompt, !prompt.isEmpty { args += ["--prompt", prompt] }
            try runProcess(binary, args)
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: base + ".json"))) as? [String: Any] ?? [:]
            let lang = ((json["result"] as? [String: Any])?["language"] as? String) ?? (language ?? "")
            let segs: [Segment] = ((json["transcription"] as? [[String: Any]]) ?? []).compactMap { item in
                let text = ((item["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let offsets = item["offsets"] as? [String: Any]
                guard !text.isEmpty, !isNoise(text) else { return nil }
                return Segment(speaker: "speaker_0", start: ms(offsets?["from"]), end: ms(offsets?["to"]), text: text)
            }
            return (lang, segs)
        }

        var segments: [Segment] = []
        var seconds: [String: Double] = [:]  // speech time per detected language
        var speakerCount = 0

        if diarize {
            // 3. Who spoke when (FluidAudio on the Neural Engine), then each speaker turn is transcribed on its own,
            //    so a Telugu turn stays Telugu and a Hindi turn stays Hindi inside one conversation.
            let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
            try await manager.prepareModels()
            var turns: [(id: String, start: Double, end: Double)] = []
            for t in try await manager.process(wav).segments.sorted(by: { $0.startTimeSeconds < $1.startTimeSeconds }) {
                let turn = (id: "\(t.speakerId)", start: Double(t.startTimeSeconds), end: Double(t.endTimeSeconds))
                if let last = turns.last, last.id == turn.id, turn.start - last.end < 1.0 {
                    turns[turns.count - 1].end = max(last.end, turn.end)
                } else {
                    turns.append(turn)
                }
            }
            var order: [String: String] = [:]  // diarizer ids → speaker_0, speaker_1… in order of first appearance
            for (i, t) in turns.enumerated() where t.end - t.start >= 0.4 {
                let start = max(0, t.start - 0.15), length = t.end - start + 0.15
                let pass = try whisper(start, length, String(i))
                let text = pass.segments.map(\.text).joined(separator: " ")
                guard !text.isEmpty else { continue }
                if order[t.id] == nil { order[t.id] = "speaker_\(order.count)" }
                segments.append(Segment(speaker: order[t.id]!, start: t.start, end: t.end, text: text))
                seconds[pass.language, default: 0] += t.end - t.start
            }
            speakerCount = order.count
        }
        if segments.isEmpty {
            // No speakers asked for, or the diarizer heard none: one pass over the whole file.
            let pass = try whisper(nil, nil, "all")
            segments = pass.segments
            seconds[pass.language] = 1
            speakerCount = segments.isEmpty ? 0 : 1
        }
        let lang = seconds.max(by: { $0.value < $1.value })?.key ?? ""

        // 4. Join consecutive segments from the same speaker into one turn.
        var turns: [Segment] = []
        for s in segments {
            if let last = turns.last, last.speaker == s.speaker {
                turns[turns.count - 1].text += " " + s.text
                turns[turns.count - 1].end = s.end
            } else {
                turns.append(s)
            }
        }
        return Result(engine: "whisper.cpp \((model as NSString).lastPathComponent)\(diarize ? " + FluidAudio" : "")",
                      language: lang, text: turns.map(\.text).joined(separator: " "), speakers: speakerCount, segments: turns)
    }

    private static func ms(_ v: Any?) -> Double { ((v as? NSNumber)?.doubleValue ?? 0) / 1000 }

    /// Whisper's stock hallucinations on silence or music.
    private static func isNoise(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.hasPrefix("[") && t.hasSuffix("]") || t.hasPrefix("(") && t.hasSuffix(")") || t == "♪" || t.contains("subtitles by")
    }

    private static func firstExisting(_ paths: [String], _ message: String) throws -> String {
        guard let p = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw TranscriptionError.missingConfiguration(message)
        }
        return p
    }

    private static func runProcess(_ binary: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        let errPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe
        try process.run()
        let err = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let tail = String(data: err.suffix(400), encoding: .utf8) ?? ""
            throw TranscriptionError.processFailed("\((binary as NSString).lastPathComponent) failed (\(process.terminationStatus)): \(tail)")
        }
    }
}
