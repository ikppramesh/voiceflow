import AVFoundation
import Foundation
import Speech

/// Apple's on-device SpeechAnalyzer (macOS 26+). Streams audio while you talk, so
/// by the time the key is released most of the transcript is already done. Several
/// languages can be kept ready at once (per-app recognition languages).
final class AppleSpeechEngine {
    struct Prepared {
        let locale: Locale
        let useSpeechTranscriber: Bool
        let format: AVAudioFormat
    }

    /// Keyed by the locale identifier that was asked for ("" = system).
    private var preparedByID: [String: Prepared] = [:]

    func prepared(for localeID: String) -> Prepared? { preparedByID[localeID.trimmed.lowercased()] }

    func prepare(localeID: String, onProgress: @escaping (Double) -> Void) async throws -> Prepared {
        let result = try await prepareModule(localeID: localeID, onProgress: onProgress)
        preparedByID[localeID.trimmed.lowercased()] = result
        return result
    }

    private func prepareModule(localeID: String, onProgress: @escaping (Double) -> Void) async throws -> Prepared {
        let requested = localeID.trimmingCharacters(in: .whitespaces).isEmpty
            ? Locale.current : Locale(identifier: localeID)

        // Preferred: the newer SpeechTranscriber model (better accuracy, built-in punctuation).
        if SpeechTranscriber.isAvailable {
            var locale = await SpeechTranscriber.supportedLocale(equivalentTo: requested)
            if locale == nil, localeID.trimmed.isEmpty {
                locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US"))
            }
            if let locale {
                let module = SpeechTranscriber(locale: locale, preset: .transcription)
                return try await finishPreparing(module: module, locale: locale, transcriber: true, onProgress: onProgress)
            }
        }
        // Fallback: the dictation model, which covers more locales and older hardware.
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let module = DictationTranscriber(locale: locale, preset: .longDictation)
            return try await finishPreparing(module: module, locale: locale, transcriber: false, onProgress: onProgress)
        }
        throw TranscriptionError.unsupportedLocale(requested.identifier)
    }

    /// `onPartial` gets the running transcript (final + in-progress words) for the live preview.
    func makeSession(localeID: String, vocabulary: [String], onPartial: ((String) -> Void)?) throws -> TranscriptionSession {
        guard let prepared = prepared(for: localeID) else { throw TranscriptionError.notReady("The speech model isn't ready yet.") }
        return AppleSpeechSession(prepared: prepared, vocabulary: vocabulary, onPartial: onPartial)
    }

    private func finishPreparing(
        module: any SpeechModule, locale: Locale, transcriber: Bool, onProgress: @escaping (Double) -> Void
    ) async throws -> Prepared {
        try await Self.ensureAssets(for: [module], locale: locale, onProgress: onProgress)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]) else {
            throw TranscriptionError.engineUnavailable("No audio format is compatible with the speech model.")
        }
        await Self.warmUp(module: module, format: format)
        return Prepared(locale: locale, useSpeechTranscriber: transcriber, format: format)
    }

    private static func ensureAssets(
        for modules: [any SpeechModule], locale: Locale, onProgress: @escaping (Double) -> Void
    ) async throws {
        switch await AssetInventory.status(forModules: modules) {
        case .installed: return
        case .unsupported: throw TranscriptionError.unsupportedLocale(locale.identifier)
        default: break
        }
        _ = try? await AssetInventory.reserve(locale: locale)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: modules) else { return }
        let progress = request.progress
        let poller = Task {
            while !Task.isCancelled {
                onProgress(progress.fractionCompleted)
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        defer { poller.cancel() }
        try await request.downloadAndInstall()
        onProgress(1)
    }

    /// Loads the model once so the first real dictation doesn't pay for it.
    private static func warmUp(module: any SpeechModule, format: AVAudioFormat) async {
        let analyzer = SpeechAnalyzer(
            modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        try? await analyzer.prepareToAnalyze(in: format)
        await analyzer.cancelAndFinishNow()
    }
}

final class AppleSpeechSession: TranscriptionSession {
    private let continuation: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let resultsTask: Task<String, Error>
    private let startTask: Task<Void, Error>
    private let targetFormat: AVAudioFormat
    private var converter: PCMConverter?  // audio thread only

    init(prepared: AppleSpeechEngine.Prepared, vocabulary: [String], onPartial: ((String) -> Void)? = nil) {
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .unbounded)
        self.continuation = continuation
        self.targetFormat = prepared.format

        let module: any SpeechModule
        // Progressive presets also report in-progress ("volatile") words, for the live preview.
        let live = onPartial != nil
        func collect<S: AsyncSequence>(_ results: S, text: @escaping (S.Element) -> String, isFinal: @escaping (S.Element) -> Bool) -> Task<String, Error> {
            Task {
                var parts: [String] = []
                for try await result in results {
                    if isFinal(result) {
                        parts.append(text(result))
                        onPartial?(AppleSpeechSession.join(parts))
                    } else {
                        onPartial?(AppleSpeechSession.join(parts + [text(result)]))
                    }
                }
                return AppleSpeechSession.join(parts)
            }
        }
        if prepared.useSpeechTranscriber {
            let transcriber = SpeechTranscriber(locale: prepared.locale, preset: live ? .progressiveTranscription : .transcription)
            module = transcriber
            resultsTask = collect(transcriber.results, text: { String($0.text.characters) }, isFinal: { $0.isFinal })
        } else {
            let transcriber = DictationTranscriber(locale: prepared.locale, preset: live ? .progressiveLongDictation : .longDictation)
            module = transcriber
            resultsTask = collect(transcriber.results, text: { String($0.text.characters) }, isFinal: { $0.isFinal })
        }

        let analyzer = SpeechAnalyzer(
            modules: [module], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        self.analyzer = analyzer
        startTask = Task {
            if !vocabulary.isEmpty {
                let context = AnalysisContext()
                context.contextualStrings[.general] = vocabulary
                try? await analyzer.setContext(context)
            }
            try await analyzer.start(inputSequence: stream)
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        if converter == nil { converter = PCMConverter(from: buffer.format, to: targetFormat) }
        guard let converted = converter?.convert(buffer) else { return }
        continuation.yield(AnalyzerInput(buffer: converted))
    }

    func finish() async throws -> String {
        continuation.finish()
        try await startTask.value
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await resultsTask.value
    }

    func cancel() {
        continuation.finish()
        resultsTask.cancel()
        let analyzer = self.analyzer
        Task { await analyzer.cancelAndFinishNow() }
    }

    static func join(_ parts: [String]) -> String {
        parts.map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
    }
}
