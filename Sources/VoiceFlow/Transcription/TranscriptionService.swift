import AVFoundation
import VoiceFlowCore
import Foundation

/// One dictation's worth of audio → text. `append` is called on the audio thread.
protocol TranscriptionSession: AnyObject {
    func append(_ buffer: AVAudioPCMBuffer)
    func finish() async throws -> String
    func cancel()
}

enum TranscriptionError: LocalizedError {
    case notReady(String)
    case unsupportedLocale(String)
    case engineUnavailable(String)
    case missingConfiguration(String)
    case processFailed(String)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case let .notReady(message): return message
        case let .unsupportedLocale(id): return "On-device speech doesn't support “\(id)”. Pick another language in Settings."
        case let .engineUnavailable(message): return message
        case let .missingConfiguration(message): return message
        case let .processFailed(message): return message
        case let .http(status, message): return "Transcription API error \(status): \(message)"
        }
    }
}

/// Picks the configured engine and keeps the on-device model ready.
@MainActor
final class TranscriptionService {
    enum AppleState: Equatable {
        case idle, preparing, downloading(Double), ready(String), failed(String)

        var summary: String {
            switch self {
            case .idle: return "Not prepared yet"
            case .preparing: return "Preparing on-device model…"
            case let .downloading(fraction): return "Downloading speech model… \(Int(fraction * 100))%"
            case let .ready(locale): return "On-device model ready (\(locale))"
            case let .failed(message): return "On-device model unavailable: \(message)"
            }
        }
    }

    private let apple = AppleSpeechEngine()
    private var preparedFor: String?
    private var extraPrepared: Set<String> = []
    private(set) var appleState: AppleState = .idle {
        didSet { if appleState != oldValue { onAppleStateChange?(appleState) } }
    }
    var onAppleStateChange: ((AppleState) -> Void)?

    /// Readies the main language, then any per-app languages in the background.
    func prepare(config: VoiceFlowConfig, force: Bool = false) async {
        await prepareMain(config: config, force: force)
        for locale in config.recognitionLocales.dropFirst() where force || !extraPrepared.contains(locale.lowercased()) {
            await prepareExtra(locale)
        }
    }

    private func prepareMain(config: VoiceFlowConfig, force: Bool) async {
        guard config.engine == .appleOnDevice else { return }
        let localeID = config.effectiveLocaleIdentifier
        if !force, preparedFor == localeID, case .ready = appleState { return }
        if case .preparing = appleState, !force { return }
        appleState = .preparing
        do {
            let prepared = try await apple.prepare(localeID: localeID) { [weak self] fraction in
                Task { @MainActor in
                    guard let self else { return }
                    switch self.appleState {
                    case .preparing, .downloading: self.appleState = .downloading(fraction)
                    default: break
                    }
                }
            }
            preparedFor = localeID
            appleState = .ready(prepared.locale.identifier)
        } catch {
            appleState = .failed(error.localizedDescription)
        }
    }

    /// A per-app language: prepared quietly; dictation falls back to the main language meanwhile.
    private func prepareExtra(_ localeID: String) async {
        do {
            _ = try await apple.prepare(localeID: localeID) { _ in }
            extraPrepared.insert(localeID.lowercased())
            Log.app.notice("Per-app recognition language ready: \(localeID, privacy: .public)")
        } catch {
            Log.app.error("Per-app language \(localeID, privacy: .public) unavailable: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// `bundleID` picks a per-app recognition language; `onPartial` feeds the live preview.
    func makeSession(config: VoiceFlowConfig, bundleID: String? = nil, onPartial: ((String) -> Void)? = nil) throws -> TranscriptionSession {
        let localeID = config.recognitionLocale(for: bundleID)
        let perApp = localeID.lowercased() != config.effectiveLocaleIdentifier.lowercased()
        let language = perApp ? Locale(identifier: localeID).language.languageCode?.identifier : config.whisperLanguage
        let profile = config.languageProfile
        let vocabulary = config.recognitionVocabulary
        let prompt = profile.whisperPrompt(vocabulary: vocabulary)

        switch config.engine {
        case .appleOnDevice:
            switch appleState {
            case .ready:
                let hints = profile.recognizerHints(vocabulary: vocabulary)
                if perApp, apple.prepared(for: localeID) != nil {
                    return try apple.makeSession(localeID: localeID, vocabulary: hints, onPartial: onPartial)
                }
                if perApp { Task { await prepareExtra(localeID) } }
                return try apple.makeSession(localeID: config.effectiveLocaleIdentifier, vocabulary: hints, onPartial: onPartial)
            case let .downloading(fraction):
                throw TranscriptionError.notReady("Downloading the speech model (\(Int(fraction * 100))%)…")
            case let .failed(message):
                Task { await prepare(config: config, force: true) }
                throw TranscriptionError.notReady(message)
            case .idle, .preparing:
                Task { await prepare(config: config) }
                throw TranscriptionError.notReady("Preparing the speech model…")
            }

        case .openAICompatible:
            let key = config.whisperAPIKey.trimmed
            guard !key.isEmpty else {
                throw TranscriptionError.missingConfiguration("Add a Whisper API key in Settings → Transcription.")
            }
            let client = WhisperAPIClient(
                baseURL: config.whisperAPIBaseURL, apiKey: key, model: config.whisperAPIModel,
                language: language, prompt: prompt)
            return BufferedSession { wav in try await client.transcribe(wav: wav) }

        case .whisperCpp:
            let binary = config.whisperCppBinary.trimmed
            let model = (config.whisperCppModel.trimmed as NSString).expandingTildeInPath
            guard FileManager.default.isExecutableFile(atPath: binary) else {
                throw TranscriptionError.missingConfiguration(
                    "whisper.cpp not found at \(binary). Install it with `brew install whisper-cpp`.")
            }
            guard FileManager.default.fileExists(atPath: model) else {
                throw TranscriptionError.missingConfiguration("Choose a whisper.cpp model file in Settings → Transcription.")
            }
            return BufferedSession { wav in
                try await WhisperCpp.transcribe(wav: wav, binary: binary, model: model, language: language, prompt: prompt)
            }
        }
    }

    /// A long on-device session for meeting recording, whatever the dictation engine is.
    func makeMeetingSession(config: VoiceFlowConfig, onPartial: @escaping (String) -> Void) throws -> TranscriptionSession {
        let localeID = config.effectiveLocaleIdentifier
        guard apple.prepared(for: localeID) != nil else {
            Task { [apple] in _ = try? await apple.prepare(localeID: localeID) { _ in } }
            throw TranscriptionError.notReady("Meetings use the on-device speech model; it's getting ready — try again in a moment.")
        }
        return try apple.makeSession(
            localeID: config.effectiveLocaleIdentifier,
            vocabulary: config.languageProfile.recognizerHints(vocabulary: config.recognitionVocabulary),
            onPartial: onPartial)
    }
}

/// Collects 16 kHz mono audio, then hands a WAV to a batch transcriber when the key is released.
final class BufferedSession: TranscriptionSession {
    private static let format = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: PCMConverter?
    private let transcribe: (Data) async throws -> String

    init(transcribe: @escaping (Data) async throws -> String) {
        self.transcribe = transcribe
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if converter == nil { converter = PCMConverter(from: buffer.format, to: Self.format) }
        guard let converted = converter?.convert(buffer), let channel = converted.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: channel, count: Int(converted.frameLength))
        lock.lock()
        samples.append(contentsOf: chunk)
        lock.unlock()
    }

    func finish() async throws -> String {
        let captured = lock.withLock { samples }
        guard captured.count > 16_000 / 4 else { return "" }  // < 0.25 s
        return try await transcribe(WAVEncoder.encode(samples: captured, sampleRate: 16_000))
    }

    func cancel() {
        lock.lock()
        samples.removeAll()
        lock.unlock()
    }
}
