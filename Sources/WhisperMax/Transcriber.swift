import Foundation
import WhisperKit
import WhisperMaxCore
import WhisperMaxParakeet

/// Owns the speech model (Whisper, Parakeet or Apple's): downloading it, loading it, and running it.
@MainActor
final class Transcriber: ObservableObject {
    enum State: Equatable {
        case noModel
        case downloading(id: String, progress: Double)
        case loading(id: String)
        case ready(id: String)
        case failed(String)
    }

    @Published private(set) var state: State = .noModel {
        didSet {
            switch state {
            case .ready(let id): NSLog("WhisperMax: model ready: \(id)")
            case .failed(let message): NSLog("WhisperMax: model failed: \(message)")
            case .loading(let id): NSLog("WhisperMax: loading model \(id)")
            default: break
            }
        }
    }
    @Published private(set) var downloadedIDs: Set<String> = []

    private var kit: WhisperKit?
    private var parakeet: ParakeetEngine?
    private var loadedID: String?
    private var loadTask: Task<Void, Never>?

    nonisolated static let baseFolder: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("WhisperMax", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    nonisolated static func modelFolder(_ id: String) -> URL {
        baseFolder.appendingPathComponent("models/argmaxinc/whisperkit-coreml/\(id)", isDirectory: true)
    }

    nonisolated private static let completeMarker = ".whispermax-complete"

    nonisolated static func isDownloaded(_ id: String) -> Bool {
        if let variant = ParakeetEngine.Variant(rawValue: id) {
            return ParakeetEngine.isDownloaded(variant, base: parakeetFolder)
        }
        return FileManager.default.fileExists(atPath: modelFolder(id).appendingPathComponent(completeMarker).path)
    }

    /// Parakeet models live next to the Whisper ones, under their Hugging Face organization.
    nonisolated static let parakeetFolder = baseFolder.appendingPathComponent("models/FluidInference", isDirectory: true)

    init() {
        refreshDownloaded()
    }

    var isReady: Bool { if case .ready = state { return true } else { return false } }
    /// Engine of the model that is loaded and ready.
    var engine: ModelOption.Engine? {
        guard let id = readyModelID else { return nil }
        return ModelOption.named(id)?.engine ?? .whisper
    }
    var readyModelID: String? { if case .ready(let id) = state { return id } else { return nil } }

    func refreshDownloaded() {
        var ids = Set((ModelOption.all + ModelOption.unlisted).filter { $0.engine != .apple }.map(\.id).filter(Self.isDownloaded))
        downloadedIDs = ids
        if #available(macOS 26.0, *) {
            let language = AppSettings.shared.languageCode
            Task {
                if let locale = await AppleSpeechSession.supportedLocale(for: language),
                   await AppleSpeechSession.isInstalled(locale: locale) {
                    ids.insert(ModelOption.appleID)
                    self.downloadedIDs = ids
                }
            }
        }
    }

    /// Apple's model has no weights for us to manage; macOS installs its speech assets on request.
    private func useApple(_ id: String) {
        guard #available(macOS 26.0, *) else {
            state = .failed("Apple Speech needs macOS 26 or newer.")
            return
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            let language = AppSettings.shared.languageCode
            guard let locale = await AppleSpeechSession.supportedLocale(for: language) else {
                state = .failed("Apple Speech doesn't support this language. Pick a Whisper model.")
                return
            }
            if !(await AppleSpeechSession.isInstalled(locale: locale)) {
                state = .downloading(id: id, progress: 0)
                do {
                    try await AppleSpeechSession.ensureInstalled(locale: locale) { fraction in
                        Task { @MainActor [weak self] in
                            guard let self, case .downloading(let current, _) = self.state, current == id else { return }
                            self.state = .downloading(id: id, progress: fraction)
                        }
                    }
                } catch {
                    state = .failed("Couldn't install Apple's speech model: \(error.localizedDescription)")
                    return
                }
            }
            guard !Task.isCancelled else { return }
            // Free the other models' memory while Apple's is in use.
            kit = nil
            parakeet = nil
            loadedID = id
            appleLocale = locale
            refreshDownloaded()
            state = .ready(id: id)
        }
    }

    /// Locale for Apple Speech sessions, set when that engine is selected.
    private(set) var appleLocale: Locale?

    /// Starts a streaming Apple Speech session (nil for Whisper models).
    func makeLiveSession(vocabulary: String) async -> AnyObject? {
        guard engine == .apple, #available(macOS 26.0, *), let appleLocale else { return nil }
        let words = vocabulary.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        do {
            return try await AppleSpeechSession(locale: appleLocale, vocabulary: words)
        } catch {
            NSLog("WhisperMax: Apple Speech session failed: \(error)")
            return nil
        }
    }

    /// Downloads (if needed) and loads `id`. The previous model keeps working until the new one is ready.
    func use(_ id: String) {
        guard !id.isEmpty else { state = .noModel; return }
        if loadedID == id, kit != nil || parakeet != nil || appleLocale != nil { state = .ready(id: id); return }
        loadTask?.cancel()
        if ModelOption.named(id)?.engine == .apple {
            useApple(id)
            return
        }
        if let variant = ParakeetEngine.Variant(rawValue: id) {
            useParakeet(variant)
            return
        }
        loadTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            // Keep macOS from throttling the one-time model optimization, which can take minutes.
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Preparing the speech model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let folder: URL
                if Self.isDownloaded(id) {
                    folder = Self.modelFolder(id)
                } else {
                    state = .downloading(id: id, progress: 0)
                    folder = try await WhisperKit.download(variant: id, downloadBase: Self.baseFolder) { progress in
                        let fraction = progress.fractionCompleted
                        Task { @MainActor [weak self] in
                            guard let self, case .downloading(let current, _) = self.state, current == id else { return }
                            self.state = .downloading(id: id, progress: fraction)
                        }
                    }
                    try Task.checkCancellation()
                    FileManager.default.createFile(atPath: folder.appendingPathComponent(Self.completeMarker).path, contents: Data())
                    refreshDownloaded()
                }
                state = .loading(id: id)
                let config = WhisperKitConfig(
                    model: id,
                    downloadBase: Self.baseFolder,
                    modelFolder: folder.path,
                    tokenizerFolder: Self.baseFolder,
                    verbose: false,
                    logLevel: .error,
                    prewarm: false,
                    load: true,
                    download: false
                )
                let newKit = try await WhisperKit(config)
                try Task.checkCancellation()
                // First inference is slow; do it now instead of on the user's first dictation.
                _ = try? await newKit.transcribe(audioArray: Self.warmupAudio(), decodeOptions: Self.options(language: "en", englishOnly: false, prompt: nil))
                try Task.checkCancellation()
                kit = newKit
                parakeet = nil
                loadedID = id
                appleLocale = nil
                state = .ready(id: id)
            } catch is CancellationError {
                // A newer request replaced this one.
            } catch {
                NSLog("WhisperMax: model \(id) failed: \(error)")
                state = .failed("Couldn't load the model: \(error.localizedDescription)")
                if let loadedID, kit != nil || parakeet != nil || appleLocale != nil { state = .ready(id: loadedID) }
            }
        }
    }

    private func useParakeet(_ variant: ParakeetEngine.Variant) {
        let id = variant.rawValue
        loadTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Preparing the speech model")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            state = Self.isDownloaded(id) ? .loading(id: id) : .downloading(id: id, progress: 0)
            do {
                let engine = try await ParakeetEngine.load(variant, base: Self.parakeetFolder) { fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading(let current, _) = self.state, current == id else { return }
                        self.state = fraction >= 1 ? .loading(id: id) : .downloading(id: id, progress: fraction)
                    }
                }
                try Task.checkCancellation()
                parakeet = engine
                kit = nil
                appleLocale = nil
                loadedID = id
                refreshDownloaded()
                state = .ready(id: id)
            } catch is CancellationError {
                // A newer request replaced this one.
            } catch {
                NSLog("WhisperMax: model \(id) failed: \(error)")
                state = .failed("Couldn't load the model: \(error.localizedDescription)")
                if let loadedID, kit != nil || parakeet != nil || appleLocale != nil { state = .ready(id: loadedID) }
            }
        }
    }

    func delete(_ id: String) {
        guard id != loadedID, ModelOption.named(id)?.engine != .apple else { return }
        if let variant = ParakeetEngine.Variant(rawValue: id) {
            ParakeetEngine.delete(variant, base: Self.parakeetFolder)
        } else {
            try? FileManager.default.removeItem(at: Self.modelFolder(id))
        }
        refreshDownloaded()
    }

    private var warming = false

    /// Keeps the Neural Engine awake while the user talks, so the final pass at release runs at
    /// full speed. Only for Parakeet, where a pass is cheap; a Whisper pass takes a second and
    /// would hold up the real transcription.
    func warmUp() {
        guard let parakeet, !warming else { return }
        warming = true
        Task {
            await parakeet.warmUp()
            self.warming = false
        }
    }

    func transcribe(_ samples: [Float], language: String?, vocabulary: String) async throws -> String {
        if let parakeet {
            // Parakeet picks the language itself and has no prompt, so the vocabulary list doesn't apply.
            return try await parakeet.transcribe(samples)
        }
        guard let kit, let loadedID else { throw TranscriberError.notReady }
        let englishOnly = ModelOption.named(loadedID)?.englishOnly ?? loadedID.hasSuffix(".en")
        var prompt: [Int]?
        let vocab = vocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vocab.isEmpty, let tokenizer = kit.tokenizer {
            prompt = tokenizer.encode(text: " " + vocab).filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        }
        let options = Self.options(language: language, englishOnly: englishOnly, prompt: prompt)
        let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
        return TextCleanup.join(results.map(\.text))
    }

    nonisolated static func options(language: String?, englishOnly: Bool, prompt: [Int]?) -> DecodingOptions {
        let lang = englishOnly ? "en" : language
        return DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: lang,
            temperature: 0,
            temperatureFallbackCount: 3,
            usePrefillPrompt: true,
            detectLanguage: lang == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            promptTokens: prompt,
            suppressBlank: true,
            chunkingStrategy: .vad
        )
    }

    private static func warmupAudio() -> [Float] {
        (0..<16_000).map { i in Float(sin(Double(i) * 0.05)) * 0.05 }
    }

    enum TranscriberError: LocalizedError {
        case notReady
        var errorDescription: String? { "The speech model isn't loaded yet." }
    }
}
