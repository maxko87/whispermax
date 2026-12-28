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

        /// The same state with a retired model's id shown as the listed model that replaced it.
        var listed: State {
            switch self {
            case .downloading(let id, let p): return .downloading(id: ModelOption.listedID(for: id), progress: p)
            case .loading(let id): return .loading(id: ModelOption.listedID(for: id))
            case .ready(let id): return .ready(id: ModelOption.listedID(for: id))
            default: return self
            }
        }
    }

    /// A model being prepared in the background to replace the one in use (see `switchInBackground`).
    struct PendingSwitch: Equatable {
        let id: String
        /// Download progress, or nil once it is optimizing for this Mac.
        let progress: Double?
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
    @Published private(set) var pendingSwitch: PendingSwitch?
    /// A model is downloading or loading, which quitting would cut short.
    var isPreparing: Bool {
        switch state {
        case .downloading, .loading: return true
        default: return pendingSwitch != nil
        }
    }

    private var kit: WhisperKit?
    private var parakeet: ParakeetEngine?
    private var cohere: CohereEngine?
    private var loadedID: String?
    private var loadTask: Task<Void, Never>?
    private var switchTask: Task<Void, Never>?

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
        if id == ModelOption.cohereID { return CohereEngine.isDownloaded(base: parakeetFolder) }
        return FileManager.default.fileExists(atPath: modelFolder(id).appendingPathComponent(completeMarker).path)
    }

    /// Parakeet models live next to the Whisper ones, under their Hugging Face organization.
    nonisolated static let parakeetFolder = baseFolder.appendingPathComponent("models/FluidInference", isDirectory: true)

    init() {
        refreshDownloaded()
    }

    /// Whether a model is loaded, whichever kind.
    private var hasModel: Bool { kit != nil || parakeet != nil || cohere != nil || appleLocale != nil }

    var isReady: Bool { if case .ready = state { return true } else { return false } }
    /// Engine of the model that is loaded and ready.
    var engine: ModelOption.Engine? {
        guard let id = readyModelID else { return nil }
        return ModelOption.named(id)?.engine ?? .whisper
    }
    var readyModelID: String? { if case .ready(let id) = state { return id } else { return nil } }

    func refreshDownloaded() {
        var ids = Set(ModelOption.all.filter { $0.engine != .apple }.map(\.id).filter(Self.isDownloaded))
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
            cohere = nil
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
        switchTask?.cancel()
        pendingSwitch = nil
        guard !id.isEmpty else { state = .noModel; return }
        if loadedID == id, hasModel { state = .ready(id: id); return }
        loadTask?.cancel()
        if ModelOption.named(id)?.engine == .apple {
            useApple(id)
            return
        }
        loadTask = Task(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            state = Self.isDownloaded(id) ? .loading(id: id) : .downloading(id: id, progress: 0)
            do {
                let model = try await load(id) { [weak self] fraction in
                    guard let self, case .downloading(let current, _) = self.state, current == id else { return }
                    self.state = fraction >= 1 ? .loading(id: id) : .downloading(id: id, progress: fraction)
                }
                try Task.checkCancellation()
                install(model, id: id)
            } catch {
                // Cancelled: a newer request replaced this one.
                guard !(error is CancellationError), !Task.isCancelled else { return }
                NSLog("WhisperMax: model \(id) failed: \(error)")
                state = .failed("Couldn't load the model: \(error.localizedDescription)")
                if let loadedID, hasModel { state = .ready(id: loadedID) }
            }
        }
    }

    /// Moves from `oldID`, the model the user is on, to `newID` without interrupting dictation:
    /// `oldID` keeps working while `newID` downloads and loads, then `newID` takes over. If that
    /// fails, the user stays on `oldID` and the next launch tries again. `stillWanted` is asked
    /// right before the switch, in case the user changed a setting that rules it out meanwhile.
    func switchInBackground(from oldID: String, to newID: String,
                            stillWanted: @escaping () -> Bool, switched: @escaping () -> Void) {
        let alreadyDownloaded = Self.isDownloaded(newID)
        if alreadyDownloaded {
            // It only needs loading, so go straight to it instead of also preparing the old model,
            // which can take minutes the first time after an update.
            loadTask?.cancel()
            state = .loading(id: newID)
        } else {
            use(oldID)
            pendingSwitch = PendingSwitch(id: newID, progress: 0)
        }
        switchTask = Task(priority: alreadyDownloaded ? .userInitiated : .utility) { [weak self] in
            guard let self else { return }
            do {
                let model = try await load(newID) { [weak self] fraction in
                    guard let self, !alreadyDownloaded, self.pendingSwitch?.id == newID else { return }
                    self.pendingSwitch = PendingSwitch(id: newID, progress: fraction >= 1 ? nil : fraction)
                }
                try Task.checkCancellation()
                pendingSwitch = nil
                guard stillWanted() else {
                    if alreadyDownloaded { use(oldID) }
                    return
                }
                loadTask?.cancel()  // the old model may still be loading; it isn't needed now
                install(model, id: newID)
                switched()
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                NSLog("WhisperMax: background switch to \(newID) failed: \(error)")
                pendingSwitch = nil
                if alreadyDownloaded { use(oldID) }
            }
        }
    }

    /// A loaded model, ready to transcribe.
    private enum Loaded {
        case whisper(WhisperKit)
        case parakeet(ParakeetEngine)
        case cohere(CohereEngine)
    }

    /// Downloads `id` if needed and loads it, without touching the model in use. `progress` gets
    /// the download fraction, then 1 when the download is done and loading starts.
    private func load(_ id: String, progress: @escaping @MainActor (Double) -> Void) async throws -> Loaded {
        // Keep macOS from throttling the one-time model optimization, which can take minutes.
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Preparing the speech model")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let report: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in progress(fraction) }
        }
        if let variant = ParakeetEngine.Variant(rawValue: id) {
            let engine = try await ParakeetEngine.load(variant, base: Self.parakeetFolder, progress: report)
            engine.mendMadeUpWords()
            // The small model that checks names from the screen and the vocabulary list (English only),
            // a 100 MB download the first time, so only when there is something for it to check.
            let settings = AppSettings.shared
            if settings.listensForScreenWords || !settings.vocabulary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                loadWordChecker(engine)
            }
            refreshDownloaded()
            return .parakeet(engine)
        }
        if id == ModelOption.cohereID {
            let engine = try await CohereEngine.load(base: Self.parakeetFolder, progress: report)
            refreshDownloaded()
            return .cohere(engine)
        }
        let folder: URL
        if Self.isDownloaded(id) {
            folder = Self.modelFolder(id)
        } else {
            folder = try await WhisperKit.download(variant: id, downloadBase: Self.baseFolder) { p in
                report(p.fractionCompleted)
            }
            try Task.checkCancellation()
            FileManager.default.createFile(atPath: folder.appendingPathComponent(Self.completeMarker).path, contents: Data())
            refreshDownloaded()
            report(1)
        }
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
        return .whisper(newKit)
    }

    private func install(_ model: Loaded, id: String) {
        switch model {
        case .whisper(let newKit): kit = newKit; parakeet = nil; cohere = nil
        case .parakeet(let engine): parakeet = engine; kit = nil; cohere = nil
        case .cohere(let engine): cohere = engine; kit = nil; parakeet = nil
        }
        appleLocale = nil
        loadedID = id
        state = .ready(id: id)
    }

#if DEBUG
    /// For Settings screenshots: shows `id` as in use and, optionally, a background switch.
    func previewSwitch(from id: String, to newID: String?, progress: Double?) {
        state = .ready(id: id)
        pendingSwitch = newID.map { PendingSwitch(id: $0, progress: progress) }
    }
#endif

    func delete(_ id: String) {
        guard id != loadedID, ModelOption.named(id)?.engine != .apple else { return }
        if let variant = ParakeetEngine.Variant(rawValue: id) {
            ParakeetEngine.delete(variant, base: Self.parakeetFolder)
        } else if id == ModelOption.cohereID {
            CohereEngine.delete(base: Self.parakeetFolder)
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

    /// Parakeet: listen for these names and terms in the dictation `memory` belongs to.
    func listen(for words: [String], in memory: ParakeetEngine.Memory) {
        guard let parakeet else { return }
        // Words added to the vocabulary since launch: get the checker ready for next time.
        loadWordChecker(parakeet)
        parakeet.listen(for: words, in: memory)
    }

    private var wordCheckerAsked = false
    private func loadWordChecker(_ engine: ParakeetEngine) {
        guard !wordCheckerAsked else { return }
        wordCheckerAsked = true
        Task.detached(priority: .utility) {
            do { try await engine.loadWordChecker(base: Self.parakeetFolder) } catch { NSLog("WhisperMax: word checker did not load: \(error.localizedDescription)") }
        }
    }

    /// `memory` makes transcribing a growing recording again cheaper (Parakeet only).
    func transcribe(_ samples: [Float], language: String?, vocabulary: String, memory: ParakeetEngine.Memory? = nil) async throws -> String {
        if let parakeet {
            // Parakeet picks the language itself and has no prompt, so the vocabulary list doesn't apply.
            return try await parakeet.transcribe(samples, memory: memory)
        }
        if let cohere {
            // English only (see ModelOption), and it has no prompt for the vocabulary list.
            return try await cohere.transcribe(samples)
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

extension ParakeetEngine {
    /// From now on, turn words that do not exist into the closest real ones.
    func mendMadeUpWords() {
        // Read the word list now, not on the first dictation that needs it.
        Task.detached(priority: .utility) { _ = MadeUpWords.bundled }
        mend = { text, doubted in MadeUpWords.bundled?.repair(text, doubted: doubted) ?? text }
    }
}
