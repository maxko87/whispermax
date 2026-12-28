import AppKit
import AVFoundation
import ApplicationServices
import Combine
import WhisperMaxCore

/// The App Store build is sandboxed: it hears the hotkey through Input Monitoring (listen only)
/// and leaves text on the clipboard instead of pasting, because App Review rejects synthetic keystrokes.
enum Distribution {
#if APPSTORE
    static let isAppStore = true
#else
    static let isAppStore = false
#endif
}

enum AppInfo {
    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
    /// Like "14.6.1".
    static var systemVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }
    static let website = URL(string: "https://whispermax.app")!
    static let versionURL = URL(string: "https://whispermax.app/version.json")!

    /// The chip this Mac runs on, like "M1 Max" or "M4 Pro", from the CPU name ("Apple M1 Max").
    static let chipName: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var chars = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &chars, &size, nil, 0)
        let brand = String(cString: chars)
        return brand.hasPrefix("Apple ") ? String(brand.dropFirst(6)) : (brand.isEmpty ? "Mac" : brand)
    }()

    /// Apple M1 chips can't run the full-precision Large v3 Turbo model.
    static let isM1: Bool = chipName.hasPrefix("M1")
}

/// Live view of the three things WhisperMax needs from macOS.
final class Permissions: ObservableObject {
    static let shared = Permissions()

    @Published private(set) var microphone: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    /// Accessibility for the website build; Input Monitoring for the App Store build.
    @Published private(set) var accessibility: Bool = Permissions.keyAccess()
    @Published private(set) var globeKeyDoesNothing: Bool = Permissions.readGlobeKey()
    /// Wispr Flow also listens to fn; running both would dictate twice.
    @Published private(set) var wisprFlowRunning: Bool = Permissions.isWisprRunning()

    /// Fires once when Accessibility flips from off to on.
    let accessibilityGranted = PassthroughSubject<Void, Never>()
    private var timer: Timer?

    private init() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 0.5
    }

    var microphoneOK: Bool { microphone == .authorized }

    func refresh() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic != microphone { microphone = mic }
        let ax = Self.keyAccess()
        if ax != accessibility {
            accessibility = ax
            if ax { accessibilityGranted.send() }
        }
        let globe = Self.readGlobeKey()
        if globe != globeKeyDoesNothing { globeKeyDoesNothing = globe }
        let wispr = Self.isWisprRunning()
        if wispr != wisprFlowRunning { wisprFlowRunning = wispr }
    }

    static func keyAccess() -> Bool {
        Distribution.isAppStore ? CGPreflightListenEventAccess() : AXIsProcessTrusted()
    }

    static let wisprBundleID = "com.electron.wispr-flow"

    private static func isWisprRunning() -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: wisprBundleID).isEmpty
    }

    func quitWisprFlow() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.wisprBundleID).forEach { $0.terminate() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.refresh() }
    }

    func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { _ in
                DispatchQueue.main.async { self.refresh() }
            }
        default:
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        }
    }

    func requestAccessibility() {
        if Distribution.isAppStore {
            if !CGRequestListenEventAccess() {
                open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() }
            return
        }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        }
    }

    /// The Globe key normally opens the emoji picker or switches input source, which fights with dictation.
    func setGlobeKeyToDoNothing() {
        CFPreferencesSetAppValue("AppleFnUsageType" as CFString, 0 as CFNumber, "com.apple.HIToolbox" as CFString)
        CFPreferencesAppSynchronize("com.apple.HIToolbox" as CFString)
        refresh()
        open("x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
    }

    private static func readGlobeKey() -> Bool {
        let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (value as? NSNumber)?.intValue == 0
    }

    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}

/// Recent transcripts, kept on this Mac only so a paste that landed in the wrong place can be recovered.
final class History: ObservableObject {
    struct Entry: Codable, Identifiable, Hashable {
        var id = UUID()
        let text: String
        let date: Date
        let audioSeconds: Double
        let latency: Double
        /// Which speech model produced it. Missing in entries from before 1.0.2.
        var model: String? = nil
        /// True for a dictation cancelled with Escape or the X, so it was never typed. False once
        /// that was undone. Missing for all others.
        var cancelled: Bool? = nil
    }

    @Published private(set) var entries: [Entry] = []
    private let url = Transcriber.baseFolder.appendingPathComponent("history.json")
    /// Saving happens here, one save after another. The main thread has just sent ⌘V, and that key
    /// press passes through our own keyboard tap, which only runs once the main thread is free.
    private let saving = DispatchQueue(label: "WhisperMax.history", qos: .utility)

    init() {
        if let data = try? Data(contentsOf: url), let decoded = try? JSONDecoder().decode([Entry].self, from: data) {
            entries = decoded
        }
    }

    /// The last dictation that was typed, for pasting it again.
    var last: Entry? { entries.first { $0.cancelled != true } }

    /// Typical time from letting go of the key to the text being ready, over the last 20
    /// dictations with this model, once there are at least 3. Cancelled ones don't count, since
    /// nobody waited for them.
    func typicalLatency(model: String) -> (seconds: Double, count: Int)? {
        let recent = entries.lazy.filter { $0.model == model && $0.cancelled == nil }.prefix(20).map(\.latency).sorted()
        guard recent.count >= 3 else { return nil }
        return (recent[recent.count / 2], recent.count)
    }

    @discardableResult
    func add(_ text: String, audioSeconds: Double, latency: Double, model: String?, cancelled: Bool? = nil) -> Entry.ID {
        let entry = Entry(text: text, date: Date(), audioSeconds: audioSeconds, latency: latency, model: model, cancelled: cancelled)
        entries.insert(entry, at: 0)
        if entries.count > 100 { entries.removeLast(entries.count - 100) }
        save()
        return entry.id
    }

    /// A cancelled dictation was typed after all.
    func undoCancel(_ id: Entry.ID) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].cancelled = false
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        saving.async { [entries, url] in
            if let data = try? JSONEncoder().encode(entries) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Waits for saves still under way. Called when the app quits.
    func finishSaving() { saving.sync {} }
}

/// Checks whispermax.app for a newer build every 6 hours.
final class Updater: ObservableObject {
    struct Release: Decodable {
        let version: String
        let url: String?
        let minimumSystemVersion: String?

        /// Newer than `current`, and this macOS can open it.
        func isUpdate(to current: String) -> Bool {
            VersionCompare.isNewer(version, than: current)
                && VersionCompare.canRun(on: AppInfo.systemVersion, needing: minimumSystemVersion)
        }
    }

    @Published private(set) var available: Release?
    /// A newer version, downloaded and checked, waiting for a quiet moment (`SelfUpdate`).
    @Published private(set) var ready: (release: Release, app: URL)?
    @Published private(set) var downloading: String?
    @Published private(set) var lastChecked: Date?
    /// True while a dictation is being recorded or transcribed, or a model is downloading or
    /// loading: never restart by itself then.
    var isBusy: () -> Bool = { false }
    private var timers: [Timer] = []

    /// A newer version this copy can't install by itself (a folder it can't write to, or the
    /// download failed): the menu and Settings link to the website instead.
    var needsManualUpdate: Bool { available != nil && ready == nil && downloading == nil }

    func start() {
        check()
        timers = [
            Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.check() },
            Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.installIfQuiet() },
        ]
    }

    func check(completion: ((Bool) -> Void)? = nil) {
        var request = URLRequest(url: AppInfo.versionURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let release = data.flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
            DispatchQueue.main.async {
                self.lastChecked = Date()
                // No answer (offline, say): what was found before still stands.
                guard let release else { completion?(false); return }
                // Pulled or replaced since it was downloaded, so don't install it anymore.
                if let ready = self.ready, ready.release.version != release.version {
                    self.ready = nil
                    SelfUpdate.discard(ready.app)
                }
                if release.isUpdate(to: AppInfo.version) {
                    self.available = release
                    self.fetch(release)
                    completion?(true)
                } else {
                    self.available = nil
                    completion?(false)
                }
            }
        }.resume()
    }

    private func fetch(_ release: Release) {
        guard SelfUpdate.canReplace(), ready?.release.version != release.version, downloading == nil else { return }
        downloading = release.version
        Task {
            let app: URL?
            do { app = try await SelfUpdate.download(version: release.version, from: release.url) } catch {
                NSLog("WhisperMax: update download failed: \(error)")
                app = nil
            }
            await MainActor.run {
                self.downloading = nil
                guard let app else { return }
                // Pulled or replaced during the download.
                guard self.available?.version == release.version else { return SelfUpdate.discard(app) }
                self.ready = (release, app)
            }
        }
    }

    /// Installs once the Mac has had no key press or mouse move for 3 minutes and nothing is under
    /// way (`isBusy`), so the restart (a few seconds) never gets in the way.
    private func installIfQuiet() {
        guard ready != nil, !isBusy(), SelfUpdate.idleSeconds >= 180 else { return }
        installNow()
    }

    /// Swaps in the downloaded version, then relaunches (or not, when quitting anyway).
    func installNow(relaunch: Bool = true) {
        guard let ready else { return }
        self.ready = nil
        do {
            try SelfUpdate.install(ready.app)
            if relaunch { SelfUpdate.relaunch() }
        } catch {
            NSLog("WhisperMax: update install failed: \(error)")
        }
    }
}

enum Sounds {
    static func start() { play(NSSound(named: "Tink")?.copy() as? NSSound, volume: 0.22) }
    /// The same tick a little lower ("Tink" is at about 700 Hz), so that off never sounds like on.
    static func stop() { play(NSSound(data: lowerTick), volume: 0.22) }
    /// The microphone gave up while the user may be looking elsewhere.
    static func error() { play(NSSound(named: "Basso")?.copy() as? NSSound, volume: 0.2) }

    private static let lowerTick = Tone.tick(pitch: 560, stretch: 1.25, peak: 0.34)

    private static func play(_ sound: NSSound?, volume: Float) {
        guard AppSettings.shared.playSounds, let sound else { return }
        sound.volume = volume
        sound.play()
    }
}

#if !APPSTORE
/// macOS's own Dictation can be set to start when fn is pressed twice ("Press 🌐 Twice"), which
/// fires on top of WhisperMax's double tap. That shortcut is handled by the window server before
/// any app sees the key, so while WhisperMax listens to fn it switches that one shortcut off, and
/// switches it back on when WhisperMax quits or the hotkey changes. Only the live state changes:
/// the saved setting is untouched, so a crash leaves it off at most until the next login.
/// Uses the private window-server call AltTab uses for ⌘Tab, so it is left out of the App Store build.
enum AppleDictationShortcut {
    /// Symbolic hotkey 164 is Dictation's "press a modifier twice" shortcut.
    private static let hotKeyID: Int32 = 164
    private static let fnFlag: UInt64 = 0x800000 // NSEvent.ModifierFlags.function
    private(set) static var pausedByWhisperMax = false

    /// True when the saved Dictation shortcut is "Press 🌐 Twice".
    static var usesFn: Bool {
        guard let all = CFPreferencesCopyValue("AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString,
                                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any],
              let entry = all[String(hotKeyID)] as? [String: Any],
              let value = entry["value"] as? [String: Any],
              value["type"] as? String == "modifier",
              let first = (value["parameters"] as? [NSNumber])?.first else { return false }
        return first.uint64Value & fnFlag != 0
    }

    static func pauseIfItUsesFn() {
        guard !pausedByWhisperMax, usesFn, CGSIsSymbolicHotKeyEnabled(hotKeyID) else { return }
        if CGSSetSymbolicHotKeyEnabled(hotKeyID, false) == .success {
            pausedByWhisperMax = true
            NSLog("WhisperMax: paused Apple Dictation's press-fn-twice shortcut")
        }
    }

    static func restore() {
        guard pausedByWhisperMax else { return }
        CGSSetSymbolicHotKeyEnabled(hotKeyID, true)
        pausedByWhisperMax = false
        NSLog("WhisperMax: restored Apple Dictation's press-fn-twice shortcut")
    }
}

@_silgen_name("CGSSetSymbolicHotKeyEnabled") @discardableResult
private func CGSSetSymbolicHotKeyEnabled(_ hotKey: Int32, _ enabled: Bool) -> CGError
@_silgen_name("CGSIsSymbolicHotKeyEnabled")
private func CGSIsSymbolicHotKeyEnabled(_ hotKey: Int32) -> Bool
#endif
