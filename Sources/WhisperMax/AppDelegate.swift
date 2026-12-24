import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = AppSettings.shared
    private let permissions = Permissions.shared
    private let transcriber = Transcriber()
    private let history = History()
    private let updater = Updater()
    private let overlay = OverlayController()
    private lazy var controller = DictationController(transcriber: transcriber, history: history, overlay: overlay)

    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var settingsClosed: AnyCancellable?
    private var monitorRetry: Timer?
    /// The symbol and tooltip in the menu bar right now.
    private var shownStatus: [String] = []
    private var bag = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let i = CommandLine.arguments.firstIndex(of: "--render-overlays"), i + 1 < CommandLine.arguments.count {
            renderOverlays(to: CommandLine.arguments[i + 1])
            NSApp.terminate(nil)
            return
        }
#if DEBUG
        // Debug builds only: WhisperMax --render-settings /tmp/settings.png [language code] [switching]
        // "switching" shows a user on the old Whisper build while Parakeet v2 downloads.
        if let i = CommandLine.arguments.firstIndex(of: "--render-settings"), i + 1 < CommandLine.arguments.count {
            let a = CommandLine.arguments
            renderSettings(to: a[i + 1], language: i + 2 < a.count ? a[i + 2] : "en", switching: a.contains("switching"))
            NSApp.terminate(nil)
            return
        }
#endif
        if let i = CommandLine.arguments.firstIndex(of: "--preview-overlay"), i + 1 < CommandLine.arguments.count {
            previewOverlay(CommandLine.arguments[i + 1])
            return
        }
        if let i = CommandLine.arguments.firstIndex(of: "--dictation-test") {
            let a = CommandLine.arguments
            runDictationTest(seconds: i + 1 < a.count ? Double(a[i + 1]) ?? 5 : 5, handsFree: !a.contains("hold"),
                             stalledStarts: a.contains("--dead") ? 100 : (a.contains("--stall") ? 1 : 0))
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        controller.onStateChange = { [weak self] in self?.updateIcon() }
        controller.applyHotkeySetting()
        startMonitor()

        startModel()
        if settings.cleansUpSmarter { Polisher.shared.enable() }

        transcriber.$state.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }.store(in: &bag)
        settings.$hotkey.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.controller.applyHotkeySetting() }
        }.store(in: &bag)
        // Both publish right away as well, which does it at launch.
        settings.$inputDeviceUID.combineLatest(permissions.$microphone).sink { [weak self] _ in
            DispatchQueue.main.async { self?.controller.keepMicrophoneReady() }
        }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).sink { [weak self] _ in
            self?.controller.macDidWake()
        }.store(in: &bag)
        permissions.accessibilityGranted.sink { [weak self] in self?.startMonitor() }.store(in: &bag)
        permissions.$microphone.combineLatest(permissions.$accessibility).sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }.store(in: &bag)

        let firstLaunch = !UserDefaults.standard.bool(forKey: "hasLaunched")
        Telemetry.shared.launched(newInstall: firstLaunch)
        if firstLaunch {
            UserDefaults.standard.set(true, forKey: "hasLaunched")
            LoginItem.set(settings.launchAtLogin)
        }
        if firstLaunch || !setupComplete {
            showSettings()
        }
        if !Distribution.isAppStore {
            offerMoveToApplications()
            updater.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        history.finishSaving()
#if !APPSTORE
        AppleDictationShortcut.restore()
#endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    /// Loads the chosen model. A new install starts downloading the recommended one right away, and
    /// a user on a model we no longer list moves to its replacement once that is ready.
    private func startModel() {
        if settings.modelID.isEmpty {
            settings.modelID = ModelOption.recommendedID(language: settings.language)
        }
        let current = settings.modelID
        guard let target = ModelOption.replacement(for: current, language: settings.language, vocabulary: settings.vocabulary) else {
            transcriber.use(current)
            // Free the disk space of a retired model the user has moved off.
            for retired in ModelOption.retired.map(\.id) where retired != current && Transcriber.isDownloaded(retired) {
                transcriber.delete(retired)
            }
            return
        }
        guard Transcriber.isDownloaded(current) else {
            // Nothing to keep working meanwhile, so don't download the old model again.
            settings.modelID = target
            transcriber.use(target)
            return
        }
        NSLog("WhisperMax: moving from \(current) to \(target) in the background")
        transcriber.switchInBackground(
            from: current, to: target,
            stillWanted: { [settings] in
                settings.modelID == current
                    && ModelOption.replacement(for: current, language: settings.language, vocabulary: settings.vocabulary) == target
            },
            switched: { [weak self] in
                guard let self else { return }
                settings.modelID = target
                // Nothing lists the old model anymore, so free its disk space.
                transcriber.delete(current)
            })
    }

    private var setupComplete: Bool {
        permissions.microphoneOK && permissions.accessibility && !settings.modelID.isEmpty
    }

    /// The event tap can only be created once Accessibility is granted, so keep trying until it is.
    private func startMonitor() {
        if controller.monitor.start() {
            monitorRetry?.invalidate()
            monitorRetry = nil
            updateIcon()
            return
        }
        guard monitorRetry == nil else { return }
        monitorRetry = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.controller.monitor.start() else { return }
                self.monitorRetry?.invalidate()
                self.monitorRetry = nil
                self.updateIcon()
            }
        }
    }

    // MARK: Menu bar

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let symbol: String
        if controller.isRecording {
            symbol = "waveform.circle.fill"
        } else if controller.pendingTranscriptions > 0 {
            symbol = "ellipsis.circle"
        } else if !setupComplete || !controller.monitor.isRunning {
            symbol = "exclamationmark.triangle"
        } else if case .ready = transcriber.state {
            symbol = "waveform"
        } else {
            symbol = "arrow.down.circle"
        }
        // This runs on every key press in any app. Setting even the same image again makes macOS
        // redraw the menu bar item, about 10 ms of work, so only do it when something changed.
        let status = [symbol, statusLine]
        guard status != shownStatus else { return }
        shownStatus = status
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "WhisperMax")
        image?.isTemplate = true
        button.image = image
        button.toolTip = status[1]
    }

    private var statusLine: String {
        if !permissions.microphoneOK || !permissions.accessibility { return "WhisperMax needs permissions" }
        switch transcriber.state {
        case .noModel: return "Choose a speech model"
        case .downloading(_, let p): return "Downloading model… \(Int(p * 100))%"
        case .loading: return "Preparing model…"
        case .failed(let message): return message
        case .ready: return controller.monitor.isRunning ? "Ready. Hold \(settings.hotkey.shortName) to dictate" : (Distribution.isAppStore ? "Waiting for Input Monitoring access" : "Waiting for Accessibility access")
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        let hint = NSMenuItem(title: "Double-tap \(settings.hotkey.shortName) for hands-free", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())

        let pasteLast = NSMenuItem(title: Distribution.isAppStore ? "Copy Last Dictation" : "Paste Last Dictation",
                                   action: #selector(pasteLastAction), keyEquivalent: "")
        pasteLast.target = self
        pasteLast.isEnabled = history.last != nil
        if settings.pasteLastShortcut, !Distribution.isAppStore { pasteLast.title = "Paste Last Dictation  ⌃⌘V" }
        menu.addItem(pasteLast)

        let recent = NSMenuItem(title: "Copy Recent", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for entry in history.entries.prefix(10) {
            let title = entry.text.count > 60 ? String(entry.text.prefix(60)) + "…" : entry.text
            let item = NSMenuItem(title: entry.cancelled == true ? title + " (cancelled)" : title, action: #selector(copyEntry(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.text
            submenu.addItem(item)
        }
        recent.submenu = submenu
        recent.isEnabled = !history.entries.isEmpty
        menu.addItem(recent)
        menu.addItem(.separator())

        if let available = updater.available {
            let update = NSMenuItem(title: "Get WhisperMax \(available.version)…", action: #selector(openWebsite), keyEquivalent: "")
            update.target = self
            menu.addItem(update)
        }
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let quit = NSMenuItem(title: "Quit WhisperMax", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
    }

    @objc private func pasteLastAction() {
        // Let the menu close and focus return to the previous app first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.controller.pasteLast() }
    }

    @objc private func copyEntry(_ sender: NSMenuItem) {
        if let text = sender.representedObject as? String { TextInserter.copy(text) }
    }

    @objc private func openWebsite() { NSWorkspace.shared.open(AppInfo.website) }
    @objc private func showSettingsAction() { showSettings() }

    /// Writes a PNG of each pill state, for checking the design without a live recording.
    private func renderOverlays(to folder: String) {
        let model = OverlayModel()
        model.waveform.levels = [0.1, 0.25, 0.5, 0.8, 0.6, 0.9, 1.0, 0.7, 0.85, 0.55, 0.4, 0.6, 0.3, 0.15]
        let states: [(String, OverlayModel.Mode)] = [
            ("listening", .listening(handsFree: false)),
            ("handsfree", .listening(handsFree: true)),
            ("transcribing", .transcribing),
            ("cancelled", .cancelled),
            ("message", .message("Copied. Press ⌘V to paste")),
            ("message-microphone", .message(DictationController.microphoneFailedMessage)),
            ("message-nothing", .message("Didn't hear anything")),
            ("message-longest", .message("Pick a speech model in WhisperMax settings")),
        ]
        for (name, mode) in states {
            model.mode = mode
            // Transparent background, so the pills can be placed on App Store screenshots.
            let size = OverlayController.size(for: mode)
            let view = OverlayView(model: model, asPicture: true).frame(width: size.width, height: size.height).padding(24)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("overlay-\(name).png"))
            }
        }
    }

#if DEBUG
    /// Draws the Settings window (model and preference sections only) into a PNG.
    private func renderSettings(to path: String, language: String, switching: Bool) {
        let previous = (settings.language, settings.modelID)
        settings.language = language
        defer { (settings.language, settings.modelID) = previous }
        if switching {
            settings.modelID = ModelOption.retiredWhisperTurboID
            transcriber.previewSwitch(from: ModelOption.retiredWhisperTurboID, to: ModelOption.parakeetEnglishID, progress: 0.42)
        } else if let id = settings.modelID.isEmpty ? nil : settings.modelID, transcriber.downloadedIDs.contains(id) {
            transcriber.previewSwitch(from: id, to: nil, progress: nil)
        }
        let size = NSSize(width: 580, height: 1080)
        let host = NSHostingView(rootView: SettingsView(transcriber: transcriber, history: history, updater: updater, screenshot: true)
            .frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
#endif

    /// WhisperMax --dictation-test <seconds> [hold] [--stall | --dead]
    /// Runs one real dictation through the microphone, as a double tap (or a hold) of the key
    /// would, without listening to the keyboard, and prints what would have been typed instead of
    /// pasting it, plus anything the pill said. Speak, or play a recording, once it prints
    /// LISTENING. --stall makes the microphone send nothing at first; --dead, nothing at all.
    private func runDictationTest(seconds: Double, handsFree: Bool, stalledStarts: Int) {
        setvbuf(stdout, nil, _IOLBF, 0)
        startModel()
        var typed: String?
        var said: [String] = []
        controller.deliverForTesting = { typed = $0 }
        overlay.model.$mode.sink { if case .message(let text) = $0 { said.append(text) } }.store(in: &bag)
        Task { @MainActor in
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            let launched = Date()
            while !transcriber.isReady {
                guard Date().timeIntervalSince(launched) < 1800 else { print("The speech model was not ready after 30 minutes."); exit(1) }
                await pause(0.2)
            }
            print(String(format: "Speech model ready after %.0fs.", Date().timeIntervalSince(launched)))
            controller.keepMicrophoneReady()
            await pause(0.5)
            controller.stalledMicrophoneStartsForTesting = stalledStarts
            let key = controller.monitor
            if handsFree {
                // A double tap only counts when both taps are short and close together, and on a
                // busy Mac these pauses overrun. So check that the recording stayed on, and tap
                // again if it did not.
                var locked = false
                for attempt in 1...5 where !locked {
                    key.onHotkeyDown?()
                    await pause(0.08); key.onHotkeyUp?()
                    await pause(0.12); key.onHotkeyDown?()
                    await pause(0.08); key.onHotkeyUp?()
                    await pause(0.7)
                    locked = controller.isRecording
                    if !locked {
                        print("Double tap \(attempt) did not register; trying again.")
                        await pause(0.5)
                    }
                }
                guard locked else { print("The simulated double tap never registered."); exit(1) }
            } else {
                key.onHotkeyDown?()
            }
            print("LISTENING")
            await pause(seconds)
            let wasRecording = controller.isRecording
            if handsFree {
                key.onHotkeyDown?()
                await pause(0.08)
            }
            key.onHotkeyUp?()
            let released = Date()
            await pause(0.3)
            while controller.isRecording || controller.pendingTranscriptions > 0, Date().timeIntervalSince(released) < 60 { await pause(0.1) }
            await pause(0.3)
            print("Still recording at the end: \(wasRecording ? "yes" : "no")")
            print("Typed: \(typed ?? "nothing")")
            print("Pill said: \(said.isEmpty ? "nothing" : said.joined(separator: " | "))")
            exit(0)
        }
    }

    /// Shows the recording pill in one state with a fake waveform, for screenshots.
    private func previewOverlay(_ state: String) {
        switch state {
        case "handsfree": overlay.show(.listening(handsFree: true))
        case "transcribing": overlay.show(.transcribing)
        case "cancelled": overlay.show(.cancelled)
        case "message": overlay.show(.message("Copied. Press ⌘V to paste"))
        default: overlay.show(.listening(handsFree: false))
        }
        var t = 0.0
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            t += 0.05
            let level = Float(0.35 + 0.3 * sin(t * 7) + 0.25 * sin(t * 13.3))
            MainActor.assumeIsolated { self?.overlay.model.push(level: max(0.05, level)) }
        }
    }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(transcriber: transcriber, history: history, updater: updater)
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "WhisperMax"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 580, height: 760))
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
            // A closed window would keep redrawing itself after every dictation.
            settingsClosed = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
                .sink { [weak self] _ in DispatchQueue.main.async { self?.settingsWindow = nil } }
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// Permissions and "Open at login" only stick when the app lives in /Applications.
    private func offerMoveToApplications() {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app"), !path.hasPrefix("/Applications/") else { return }
        let alert = NSAlert()
        alert.messageText = "Move WhisperMax to Applications?"
        if path.contains("/AppTranslocation/") {
            alert.informativeText = "macOS is running WhisperMax from a temporary location. Quit it, drag WhisperMax.app into your Applications folder, and open it from there."
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        alert.informativeText = "WhisperMax works best from your Applications folder: permissions and Open at Login stay put there."
        alert.addButton(withTitle: "Move and Relaunch")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let destination = "/Applications/WhisperMax.app"
        do {
            if FileManager.default.fileExists(atPath: destination) {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: destination), resultingItemURL: nil)
            }
            try FileManager.default.moveItem(atPath: path, toPath: destination)
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", "sleep 1; open \"\(destination)\""]
            try task.run()
            NSApp.terminate(nil)
        } catch {
            let failed = NSAlert(error: error)
            failed.runModal()
        }
    }
}
