import Foundation
import ServiceManagement

enum HotkeyChoice: String, CaseIterable, Identifiable {
    case fn
    case rightOption
    case rightCommand

    var id: String { rawValue }
    var label: String {
        switch self {
        case .fn: return "fn (Globe) key"
        case .rightOption: return "Right Option ⌥"
        case .rightCommand: return "Right Command ⌘"
        }
    }
    var shortName: String {
        switch self {
        case .fn: return "fn"
        case .rightOption: return "right ⌥"
        case .rightCommand: return "right ⌘"
        }
    }
}

/// One speech model the user can pick. Whisper models download from argmaxinc/whisperkit-coreml
/// on Hugging Face, Parakeet models from FluidInference on Hugging Face; the Apple option uses the
/// speech model built into macOS 26.
struct ModelOption: Identifiable, Hashable {
    enum Engine { case whisper, apple, parakeet, cohere }

    let id: String
    let name: String
    let sizeLabel: String
    let summary: String
    let engine: Engine
    let requiresM2: Bool
    let englishOnly: Bool

    static let parakeetEnglishID = "parakeet-tdt-0.6b-v2"
    static let parakeetMultilingualID = "parakeet-tdt-0.6b-v3"
    /// Argmax's "turbo" build of Whisper Large v3 Turbo: word-for-word the same text as the 626MB
    /// build it replaced, with an encoder that runs in about half the time.
    static let whisperTurboID = "openai_whisper-large-v3-v20240930_turbo_632MB"
    /// The default Whisper build through 1.0.5. No longer listed; users on it are moved over by
    /// `replacement(for:language:vocabulary:)`.
    static let retiredWhisperTurboID = "openai_whisper-large-v3-v20240930_626MB"
    static let appleID = "apple-speech"
    static let cohereID = "cohere-transcribe-2.0"

    /// Parakeet v2 for English: about ten times faster than Whisper and nearly as accurate.
    /// Whisper for everything else, where it is the most accurate option.
    static func recommendedID(language: String) -> String {
        language == "en" ? parakeetEnglishID : whisperTurboID
    }

    static let all: [ModelOption] = [
        ModelOption(id: parakeetEnglishID,
                    name: "Parakeet v2",
                    sizeLabel: "450 MB",
                    summary: "The fastest accurate model. Text appears a fraction of a second after you let go, and it's nearly as accurate as Whisper.",
                    engine: .parakeet, requiresM2: false, englishOnly: true),
        ModelOption(id: cohereID,
                    name: "Cohere Transcribe 2.0",
                    sizeLabel: "4.3 GB",
                    summary: "Fewer misheard words than Parakeet v2, so more of your dictations need no fixing. Slower: text appears about a second after you let go.",
                    engine: .cohere, requiresM2: false, englishOnly: true),
        ModelOption(id: whisperTurboID,
                    name: "Whisper Large v3 Turbo",
                    sizeLabel: "632 MB",
                    summary: "The most accurate, including names, numbers and punctuation. Many languages, and uses the vocabulary list.",
                    engine: .whisper, requiresM2: false, englishOnly: false),
        ModelOption(id: parakeetMultilingualID,
                    name: "Parakeet v3",
                    sizeLabel: "470 MB",
                    summary: "As fast as Parakeet v2, for English and 24 other European languages. A little less accurate on English than v2.",
                    engine: .parakeet, requiresM2: false, englishOnly: false),
        ModelOption(id: appleID,
                    name: "Apple Speech",
                    sizeLabel: "built into macOS",
                    summary: "Instant: text appears the moment you let go. Makes more mistakes on names, numbers and jargon.",
                    engine: .apple, requiresM2: false, englishOnly: false),
        ModelOption(id: "openai_whisper-large-v3-v20240930",
                    name: "Whisper Large v3 Turbo, full precision",
                    sizeLabel: "1.6 GB",
                    summary: "A little better on rare words than Whisper Large v3 Turbo, uses more memory. Needs an M2 or newer.",
                    engine: .whisper, requiresM2: true, englishOnly: false),
        ModelOption(id: "openai_whisper-large-v3_947MB",
                    name: "Whisper Large v3 (original)",
                    sizeLabel: "948 MB",
                    summary: "Several times slower. Sometimes better for languages other than English.",
                    engine: .whisper, requiresM2: false, englishOnly: false),
    ]

    /// Models no longer offered, still known so their names show while users move off them.
    static let retired: [ModelOption] = [
        ModelOption(id: retiredWhisperTurboID,
                    name: "Whisper Large v3 Turbo (older build)",
                    sizeLabel: "627 MB",
                    summary: "Replaced by a faster build of the same model.",
                    engine: .whisper, requiresM2: false, englishOnly: false),
    ]

    static func named(_ id: String) -> ModelOption? { (all + retired).first { $0.id == id } }

    /// The listed model a retired one shows as in the picker.
    static func listedID(for id: String) -> String {
        id == retiredWhisperTurboID ? whisperTurboID : id
    }

    /// Where a user on a retired model moves to, or nil to stay. The old default Whisper build
    /// moves to Parakeet v2 for English dictation without a vocabulary list (Parakeet ignores it),
    /// otherwise to the faster build of the same Whisper model.
    static func replacement(for id: String, language: String, vocabulary: String) -> String? {
        guard id == retiredWhisperTurboID else { return nil }
        let usesVocabulary = !vocabulary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return language == "en" && !usesVocabulary ? parakeetEnglishID : whisperTurboID
    }

    /// A limit worth stating plainly next to the model's name.
    var caveat: String? {
        if engine == .cohere { return "English only. Ignores the vocabulary list and names on screen. Needs 16 GB of memory." }
        guard engine == .parakeet else { return nil }
        return englishOnly ? "English only. Ignores the vocabulary list." : "Ignores the vocabulary list."
    }

    /// Languages Parakeet v3 knows, among the ones in the Language picker ("" is auto-detect,
    /// which v3 does among its own 25 languages).
    private static let parakeetV3Languages: Set<String> = ["", "en", "es", "fr", "de", "it", "pt", "ru", "uk"]

    /// Whether this model can transcribe the Language setting. Apple Speech checks for itself.
    func supports(language: String) -> Bool {
        if englishOnly { return language == "en" }
        if id == Self.parakeetMultilingualID { return Self.parakeetV3Languages.contains(language) }
        return true
    }

    var isAvailableOnThisMac: Bool {
        if requiresM2 && AppInfo.isM1 { return false }
        if engine == .cohere && !Self.hasMemoryForCohere { return false }
        if engine == .apple, #unavailable(macOS 26.0) { return false }
        return true
    }

    /// How fast this model is on this Mac. Uses the user's own recent dictations when there are a
    /// few; before that, what was measured on an M1 Max (the same Neural Engine as every M1).
    /// Cohere's model takes about 4.3 GB of memory while the app runs.
    static var hasMemoryForCohere: Bool { ProcessInfo.processInfo.physicalMemory >= 16 * 1024 * 1024 * 1024 }

    func speedText(measured: (seconds: Double, count: Int)?) -> String? {
        let chip = AppInfo.chipName
        if let measured {
            let seconds = String(format: "%.1f", measured.seconds)
            return "On your \(chip): text has been ready about \(seconds) seconds after you let go (typical of your last \(measured.count) dictations)."
        }
        switch id {
        case Self.whisperTurboID:
            return AppInfo.isM1
                ? "On your \(chip): text appears about 0.8 to 1.2 seconds after you let go."
                : "On your \(chip): should be faster than the 0.8 to 1.2 seconds measured on an M1. Your real speed shows here after a few dictations."
        case Self.appleID:
            return nil
        case _ where engine == .cohere:
            return AppInfo.isM1
                ? "On your \(chip): text appears about 1 second after you let go, up to 4 seconds for dictations over 30 seconds."
                : "On your \(chip): about the 1 second measured on an M1 and an M4, up to 4 seconds for dictations over 30 seconds. Your real speed shows here after a few dictations."
        case _ where engine == .parakeet:
            return AppInfo.isM1
                ? "On your \(chip): text appears about 0.2 to 0.3 seconds after you let go."
                : "On your \(chip): should be at least as fast as the 0.2 to 0.3 seconds measured on an M1. Your real speed shows here after a few dictations."
        default:
            return "Your speed on this \(chip) shows here after a few dictations."
        }
    }

    var unavailableReason: String {
        switch engine {
        case .apple: return "Needs macOS 26 or newer."
        case .cohere: return "Needs a Mac with 16 GB of memory or more."
        default: return "Needs an M2 or newer Mac."
        }
    }

    /// Why this model can't be used with the Language setting `language`.
    func languageReason(_ language: String) -> String {
        let name = LanguageOption.all.first { $0.code == language }?.name ?? language
        if englishOnly {
            return language.isEmpty
                ? "English only. To detect the language, pick Whisper Large v3 Turbo or Parakeet v3."
                : "English only. For \(name), pick Whisper Large v3 Turbo\(Self.parakeetV3Languages.contains(language) ? " or Parakeet v3" : "")."
        }
        return "Doesn't cover \(name). Pick Whisper Large v3 Turbo."
    }
}

struct LanguageOption: Identifiable, Hashable {
    let code: String   // "" means auto-detect
    let name: String
    var id: String { code }

    static let all: [LanguageOption] = [
        LanguageOption(code: "en", name: "English"),
        LanguageOption(code: "", name: "Auto-detect (slightly slower)"),
        LanguageOption(code: "es", name: "Spanish"),
        LanguageOption(code: "fr", name: "French"),
        LanguageOption(code: "de", name: "German"),
        LanguageOption(code: "it", name: "Italian"),
        LanguageOption(code: "pt", name: "Portuguese"),
        LanguageOption(code: "ru", name: "Russian"),
        LanguageOption(code: "uk", name: "Ukrainian"),
        LanguageOption(code: "zh", name: "Chinese"),
        LanguageOption(code: "ja", name: "Japanese"),
        LanguageOption(code: "ko", name: "Korean"),
        LanguageOption(code: "hi", name: "Hindi"),
    ]
}

/// UserDefaults-backed settings, observable by SwiftUI.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var hotkey: HotkeyChoice { didSet { d.set(hotkey.rawValue, forKey: "hotkey") } }
    /// Empty until the first launch picks the recommended model.
    @Published var modelID: String { didSet { d.set(modelID, forKey: "modelID") } }
    @Published var language: String { didSet { d.set(language, forKey: "language") } }
    @Published var vocabulary: String { didSet { d.set(vocabulary, forKey: "vocabulary") } }
    @Published var addTrailingSpace: Bool { didSet { d.set(addTrailingSpace, forKey: "addTrailingSpace") } }
    /// Drop fillers and settle simple self-corrections (English, see `SpokenCleanup`).
    @Published var cleanUpSpeech: Bool { didSet { d.set(cleanUpSpeech, forKey: "cleanUpSpeech") } }
    /// After the rules, a language model on this Mac takes one more look (see `Polisher`). Off by default:
    /// it is a 7 GB download and adds about a second.
    @Published var smarterCleanUp: Bool { didSet { d.set(smarterCleanUp, forKey: "smarterCleanUp") } }
    /// Listen for the names and terms around the cursor in the app being dictated into (see `ScreenContext`).
    @Published var useScreenWords: Bool { didSet { d.set(useScreenWords, forKey: "useScreenWords") } }
    @Published var playSounds: Bool { didSet { d.set(playSounds, forKey: "playSounds") } }
    /// Show the words above the pill while the user is still talking (Parakeet only).
    @Published var showLiveText: Bool { didSet { d.set(showLiveText, forKey: "showLiveText") } }
    /// "" = automatic (default mic, but the built-in mic when the default is Bluetooth).
    @Published var inputDeviceUID: String { didSet { d.set(inputDeviceUID, forKey: "inputDeviceUID") } }
    @Published var pasteLastShortcut: Bool { didSet { d.set(pasteLastShortcut, forKey: "pasteLastShortcut") } }
    /// Anonymous install and daily-use counts (see `Telemetry`).
    @Published var shareUsageStats: Bool { didSet { d.set(shareUsageStats, forKey: "shareUsageStats") } }
    @Published var launchAtLogin: Bool {
        didSet {
            d.set(launchAtLogin, forKey: "launchAtLogin")
            LoginItem.set(launchAtLogin)
        }
    }

    private init() {
        d.register(defaults: [
            "hotkey": HotkeyChoice.fn.rawValue,
            "modelID": "",
            "language": "en",
            "vocabulary": "",
            "addTrailingSpace": true,
            "cleanUpSpeech": true,
            "smarterCleanUp": false,
            "useScreenWords": true,
            "playSounds": true,
            "showLiveText": true,
            "inputDeviceUID": "",
            "pasteLastShortcut": true,
            "shareUsageStats": true,
            "launchAtLogin": true,
        ])
        hotkey = HotkeyChoice(rawValue: d.string(forKey: "hotkey") ?? "") ?? .fn
        modelID = d.string(forKey: "modelID") ?? ""
        language = d.string(forKey: "language") ?? "en"
        vocabulary = d.string(forKey: "vocabulary") ?? ""
        addTrailingSpace = d.bool(forKey: "addTrailingSpace")
        cleanUpSpeech = d.bool(forKey: "cleanUpSpeech")
        smarterCleanUp = d.bool(forKey: "smarterCleanUp")
        useScreenWords = d.bool(forKey: "useScreenWords")
        playSounds = d.bool(forKey: "playSounds")
        showLiveText = d.bool(forKey: "showLiveText")
        inputDeviceUID = d.string(forKey: "inputDeviceUID") ?? ""
        pasteLastShortcut = d.bool(forKey: "pasteLastShortcut")
        shareUsageStats = d.bool(forKey: "shareUsageStats")
        launchAtLogin = d.bool(forKey: "launchAtLogin")
    }

    /// The clean-up rules are English, so other languages are left alone.
    var cleansUpSpeech: Bool { cleanUpSpeech && language == "en" }

    /// Smarter clean-up builds on the rules, so it needs them on.
    var cleansUpSmarter: Bool { smarterCleanUp && cleansUpSpeech }

    /// The word checker is English only, and the App Store version may not read other apps.
    var listensForScreenWords: Bool { useScreenWords && language == "en" && !Distribution.isAppStore }

    var languageCode: String? { language.isEmpty ? nil : language }
}

enum LoginItem {
    static func set(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on, service.status != .enabled { try service.register() }
            if !on, service.status == .enabled { try service.unregister() }
        } catch {
            NSLog("WhisperMax: launch at login change failed: \(error.localizedDescription)")
        }
    }
}
