import AVFoundation
import Foundation
import Speech

/// Apple's on-device speech model (macOS 26+). It transcribes while you talk, so the text is
/// ready almost as soon as you let go. Less accurate than Whisper on names and punctuation.
@available(macOS 26.0, *)
final class AppleSpeechSession {
    private let transcriber: SpeechTranscriber
    private let analyzer: SpeechAnalyzer
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?
    private var collector: Task<String, Error>?

    /// Locale identifier like "en-US". Returns nil if this Mac doesn't support it.
    static func supportedLocale(for language: String?) async -> Locale? {
        let wanted = Locale(identifier: language.map { $0 == "en" ? "en-US" : $0 } ?? Locale.current.identifier)
        return await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
    }

    /// Downloads Apple's speech assets for the locale if they aren't installed yet.
    static func ensureInstalled(locale: Locale, progress: ((Double) -> Void)? = nil) async throws {
        let module = SpeechTranscriber(locale: locale, preset: .transcription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            let observation = request.progress.observe(\.fractionCompleted) { p, _ in progress?(p.fractionCompleted) }
            defer { observation.invalidate() }
            try await request.downloadAndInstall()
        }
    }

    static func isInstalled(locale: Locale) async -> Bool {
        await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    init(locale: Locale, vocabulary: [String]) async throws {
        transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let context = AnalysisContext()
        if !vocabulary.isEmpty { context.contextualStrings[.general] = vocabulary }
        analyzer = SpeechAnalyzer(modules: [transcriber])
        try await analyzer.setContext(context)
        guard let best = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw AppleSpeechError.noFormat
        }
        format = best
        try await analyzer.prepareToAnalyze(in: best)
        let transcriber = self.transcriber
        collector = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
            return text
        }
        try await analyzer.start(inputSequence: stream)
    }

    /// Feed 16 kHz mono float samples (any length) as they arrive.
    func append(_ samples: [Float]) {
        guard !samples.isEmpty,
              let pcm = AVAudioPCMBuffer(pcmFormat: AudioRecorder.target, frameCapacity: AVAudioFrameCount(samples.count)) else { return }
        pcm.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { pcm.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        guard let converted = convert(pcm) else { return }
        input.yield(AnalyzerInput(buffer: converted))
    }

    /// Ends the audio and waits for the final text.
    func finish() async throws -> String {
        input.finish()
        try await analyzer.finalizeAndFinishThroughEndOfInput()
        return try await collector?.value ?? ""
    }

    func cancel() async {
        input.finish()
        collector?.cancel()
        await analyzer.cancelAndFinishNow()
    }

    private func convert(_ pcm: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if format == AudioRecorder.target { return pcm }
        if converter == nil { converter = AVAudioConverter(from: AudioRecorder.target, to: format) }
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * format.sampleRate / AudioRecorder.target.sampleRate) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true
            status.pointee = .haveData
            return pcm
        }
        return error == nil ? out : nil
    }

    enum AppleSpeechError: LocalizedError {
        case noFormat
        var errorDescription: String? { "Apple's speech model isn't available for this language." }
    }
}
