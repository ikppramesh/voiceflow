import AVFoundation
import VoiceFlowCore
import Foundation
import Speech

/// Headless modes for testing the pipeline without the microphone or UI:
///   VoiceFlow --selftest                     permissions, engine and config status
///   VoiceFlow --transcribe <audio file>      run a file through transcription + cleanup
///   VoiceFlow --cleanup "<text>" [--app id]  run text through the editing step only
///   VoiceFlow --notes <audio file> [--language te|hi|en] [--no-speakers]
///                                            free on-device transcript with speaker labels, as JSON (OpenClaw Notes)
///   add --no-ai to skip Claude
enum CLI {
    static func handles(_ arguments: [String]) -> Bool {
        arguments.contains { ["--selftest", "--transcribe", "--cleanup", "--notes", "--help"].contains($0) }
    }

    static func run(_ arguments: [String]) -> Never {
        Task { @MainActor in
            let code = await main(arguments)
            exit(code)
        }
        dispatchMain()
    }

    @MainActor
    private static func main(_ arguments: [String]) async -> Int32 {
        var config = ConfigStore.standard().load()
        if arguments.contains("--no-ai") { config.aiCleanupEnabled = false }
        if arguments.contains("--local") { config.localAI = .always }
        if let locale = value(after: "--locale", in: arguments) { config.localeIdentifier = locale }
        let appID = value(after: "--app", in: arguments)

        if arguments.contains("--help") {
            print("usage: VoiceFlow [--selftest] [--transcribe <file>] [--notes <file> [--language te] [--no-speakers]] [--cleanup <text>] [--app <bundle id>] [--no-ai] [--local] [--locale <id>]")
            return 0
        }
        if arguments.contains("--selftest") {
            await selfTest(config: config)
            return 0
        }
        if let path = value(after: "--transcribe", in: arguments) {
            return await transcribe(path: path, config: config, appID: appID)
        }
        if let path = value(after: "--notes", in: arguments) {
            return await notes(path: path, config: config, language: value(after: "--language", in: arguments), diarize: !arguments.contains("--no-speakers"))
        }
        if let text = value(after: "--cleanup", in: arguments) {
            return await cleanup(text: text, raw: text, config: config, appID: appID)
        }
        return 2
    }

    @MainActor
    private static func selfTest(config: VoiceFlowConfig) async {
        print("Config:        \(ConfigStore.standard().fileURL.path)")
        print("Engine:        \(config.engine.label)")
        let localeID = config.effectiveLocaleIdentifier
        print("Language:      \(localeID.isEmpty ? "system (\(Locale.current.identifier))" : localeID)")
        let profile = config.languageProfile
        print("Indian English: \(profile.indianEnglish ? "on" : "off"); mixed in: \(profile.mixed.isEmpty ? "none" : profile.mixed.map(\.label).joined(separator: ", ")) (\(profile.script.rawValue) script)")
        print("Accessibility: \(Permissions.accessibilityTrusted ? "granted" : "NOT granted")")
        print("Microphone:    \(describe(Permissions.microphoneStatus))")
        print("SpeechTranscriber available: \(SpeechTranscriber.isAvailable)")
        let requested = localeID.isEmpty ? Locale.current : Locale(identifier: localeID)
        let supported = await SpeechTranscriber.supportedLocale(equivalentTo: requested)
        print("Supported locale for \(requested.identifier): \(supported?.identifier ?? "none")")
        if let supported {
            let module = SpeechTranscriber(locale: supported, preset: .transcription)
            print("Model assets:  \(await AssetInventory.status(forModules: [module]))")
        }
        let key = config.effectiveAnthropicKey
        let models = config.modelStrategy == .auto ? "\(config.basicModel) → \(config.advancedModel) when complex" : config.claudeModel
        print("AI editing:    \(config.aiCleanupEnabled ? "on" : "off"), \(models), key \(key.isEmpty ? "missing" : "set (keychain)")")
        print("Local AI:      \(config.localAI.rawValue) \(config.localAI == .off ? "" : config.localAIURL)")
        print("Per-app langs: \(config.appLanguages.map { "\($0.appName)=\($0.localeIdentifier)" }.joined(separator: ", "))")
    }

    @MainActor
    private static func transcribe(path: String, config: VoiceFlowConfig, appID: String?) async -> Int32 {
        let service = TranscriptionService()
        service.onAppleStateChange = { state in print("[engine] \(state.summary)") }
        await service.prepare(config: config)
        do {
            let session = try service.makeSession(config: config)
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
            let format = file.processingFormat
            while file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { break }
                try file.read(into: buffer)
                if buffer.frameLength == 0 { break }
                session.append(buffer)
            }
            let started = Date()
            let raw = try await session.finish()
            print("Raw transcript (\(String(format: "%.2f", Date().timeIntervalSince(started)))s after end of audio):")
            print("  \(raw)")
            return await cleanup(text: raw, raw: raw, config: config, appID: appID)
        } catch {
            print("error: \(error.localizedDescription)")
            return 1
        }
    }

    /// Prints only JSON on stdout (errors as {"error": "..."}), so a caller can parse it directly.
    @MainActor
    private static func notes(path: String, config: VoiceFlowConfig, language: String?, diarize: Bool) async -> Int32 {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        do {
            let result = try await NotesEngine.run(path: path, config: config, language: language, diarize: diarize)
            print(String(data: try encoder.encode(result), encoding: .utf8) ?? "{}")
            return 0
        } catch {
            let message = (try? encoder.encode(["error": error.localizedDescription])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
            print(message)
            return 1
        }
    }

    @MainActor
    private static func cleanup(text: String, raw: String, config: VoiceFlowConfig, appID: String?) async -> Int32 {
        let category = AppClassifier.category(bundleID: appID, windowTitle: nil)
        let context = DictationContext(mode: .dictation, appName: appID, bundleID: appID, category: category)
        let started = Date()
        do {
            let output = try await DictationPipeline.makeDefault(config: config).run(transcript: text, context: context)
            let elapsed = String(format: "%.2f", Date().timeIntervalSince(started))
            print("Final text (\(output.model ?? "offline cleanup"), \(elapsed)s, style \(config.style(for: category).label)):")
            print("  \(output.text)")
            if let warning = output.warning { print("warning: \(warning)") }
            return 0
        } catch {
            print("error: \(error.localizedDescription)")
            return 1
        }
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    private static func describe(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not asked yet"
        @unknown default: return "unknown"
        }
    }
}
