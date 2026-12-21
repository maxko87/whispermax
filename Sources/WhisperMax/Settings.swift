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
    enum Engine { case whisper, apple, parakeet }

    let id: String
    let name: String
    let sizeLabel: String
    let summary: String
    let engine: Engine
    let requiresM2: Bool
    let englishOnly: Bool

    static let recommendedID = "openai_whisper-large-v3-v20240930_626MB"
    static let appleID = "apple-speech"

    static let all: [ModelOption] = [
        ModelOption(id: recommendedID,
                    name: "Whisper Large v3 Turbo",
                    sizeLabel: "627 MB",
                    summary: "Best accuracy, including names, numbers and punctuation.",
                    engine: .whisper, requiresM2: false, englishOnly: false),
        ModelOption(id: appleID,
                    name: "Apple Speech",
                    sizeLabel: "built into macOS",
                    summary: "Instant: text appears the moment you let go. Makes more mistakes on names, numbers and jargon.",
                    engine: .apple, requiresM2: false, englishOnly: false),
        ModelOption(id: "openai_whisper-large-v3-v20240930",
                    name: "Whisper Large v3 Turbo, full precision",
                    sizeLabel: "1.6 GB",
                    summary: "A little better on rare words than the recommended model, uses more memory. Needs an M2 or newer.",
                    engine: .whisper, requiresM2: true, englishOnly: false),
        ModelOption(id: "openai_whisper-large-v3_947MB",
                    name: "Whisper Large v3 (original)",
                    sizeLabel: "948 MB",
                    summary: "Several times slower. Sometimes better for languages other than English.",
                    engine: .whisper, requiresM2: false, englishOnly: false),
    ]

    /// Parakeet works end to end (CLI and dictation) but is not listed in Settings yet. To try it:
    /// `defaults write com.maxkolysh.whispermax modelID parakeet-tdt-0.6b-v2`, then relaunch.
    static let unlisted: [ModelOption] = [
        ModelOption(id: "parakeet-tdt-0.6b-v2",
                    name: "Parakeet v2 (English)",
                    sizeLabel: "450 MB",
                    summary: "About ten times faster than Whisper: text appears a fraction of a second after you let go. English only. Ignores the vocabulary list.",
                    engine: .parakeet, requiresM2: false, englishOnly: true),
        ModelOption(id: "parakeet-tdt-0.6b-v3",
                    name: "Parakeet v3 (25 languages)",
                    sizeLabel: "480 MB",
                    summary: "As fast as Parakeet v2, for English and 24 other European languages, detected automatically. Ignores the vocabulary list.",
                    engine: .parakeet, requiresM2: false, englishOnly: false),
    ]

    static func named(_ id: String) -> ModelOption? { (all + unlisted).first { $0.id == id } }

    var isAvailableOnThisMac: Bool {
        if requiresM2 && AppInfo.isM1 { return false }
        if engine == .apple, #unavailable(macOS 26.0) { return false }
        return true
    }

    /// How fast this model is on this Mac. Uses the user's own recent dictations when there are a
    /// few; before that, what was measured on an M1 Max (the same Neural Engine as every M1).
    func speedText(measured: (seconds: Double, count: Int)?) -> String? {
        let chip = AppInfo.chipName
        if let measured {
            let seconds = String(format: "%.1f", measured.seconds)
            return "On your \(chip): text has been ready about \(seconds) seconds after you let go (typical of your last \(measured.count) dictations)."
        }
        switch id {
        case Self.recommendedID:
            return AppInfo.isM1
                ? "On your \(chip): text appears about 1.2 to 1.6 seconds after you let go."
                : "On your \(chip): should be faster than the 1.2 to 1.6 seconds measured on an M1. Your real speed shows here after a few dictations."
        case Self.appleID:
            return nil
        case _ where engine == .parakeet:
            return "On an M1 Max: text appears about 0.1 to 0.3 seconds after you let go."
        default:
            return "Your speed on this \(chip) shows here after a few dictations."
        }
    }

    var unavailableReason: String {
        engine == .apple ? "Needs macOS 26 or newer." : "Needs an M2 or newer Mac."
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
    /// Empty until the user picks a model in onboarding.
    @Published var modelID: String { didSet { d.set(modelID, forKey: "modelID") } }
    @Published var language: String { didSet { d.set(language, forKey: "language") } }
    @Published var vocabulary: String { didSet { d.set(vocabulary, forKey: "vocabulary") } }
    @Published var addTrailingSpace: Bool { didSet { d.set(addTrailingSpace, forKey: "addTrailingSpace") } }
    @Published var playSounds: Bool { didSet { d.set(playSounds, forKey: "playSounds") } }
    /// "" = automatic (default mic, but the built-in mic when the default is Bluetooth).
    @Published var inputDeviceUID: String { didSet { d.set(inputDeviceUID, forKey: "inputDeviceUID") } }
    @Published var pasteLastShortcut: Bool { didSet { d.set(pasteLastShortcut, forKey: "pasteLastShortcut") } }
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
            "playSounds": true,
            "inputDeviceUID": "",
            "pasteLastShortcut": true,
            "launchAtLogin": true,
        ])
        hotkey = HotkeyChoice(rawValue: d.string(forKey: "hotkey") ?? "") ?? .fn
        modelID = d.string(forKey: "modelID") ?? ""
        language = d.string(forKey: "language") ?? "en"
        vocabulary = d.string(forKey: "vocabulary") ?? ""
        addTrailingSpace = d.bool(forKey: "addTrailingSpace")
        playSounds = d.bool(forKey: "playSounds")
        inputDeviceUID = d.string(forKey: "inputDeviceUID") ?? ""
        pasteLastShortcut = d.bool(forKey: "pasteLastShortcut")
        launchAtLogin = d.bool(forKey: "launchAtLogin")
    }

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
