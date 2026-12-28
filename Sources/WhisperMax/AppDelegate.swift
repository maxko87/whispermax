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
        if let i = CommandLine.arguments.firstIndex(of: "--playback-test") {
            let a = CommandLine.arguments
            var files: [String] = []
            var release = 0.2
            var modes: [Bool]?
            var j = i + 1
            while j < a.count {
                if a[j] == "--release-after", j + 1 < a.count { release = Double(a[j + 1]) ?? release; j += 2; continue }
                if a[j] == "--modes", j + 1 < a.count { modes = a[j + 1].split(separator: ",").map { $0 == "on" }; j += 2; continue }
                if !a[j].hasPrefix("--") { files.append(a[j]) }
                j += 1
            }
            runPlaybackTest(files: files, modes: modes ?? (a.contains("--compare") ? [false, true] : nil), releaseAfter: release)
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
            updater.isBusy = { [weak self] in
                guard let self else { return false }
                return self.controller.isRecording || self.controller.pendingTranscriptions > 0
                    || self.transcriber.isPreparing || Polisher.shared.isPreparing
            }
            updater.start()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        history.finishSaving()
        updater.installNow(relaunch: false)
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

    private var keyPermissionName: String { Distribution.isAppStore ? "Input Monitoring" : "Accessibility" }

    private var statusLine: String {
        if !permissions.microphoneOK { return "Allow microphone access…" }
        if !permissions.accessibility { return "Allow \(keyPermissionName) access…" }
        switch transcriber.state {
        case .noModel: return "Choose a speech model…"
        case .downloading(_, let p): return "Downloading model… \(Int(p * 100))%"
        case .loading: return "Preparing model…"
        case .failed(let message): return message
        case .ready: return controller.monitor.isRunning ? "Ready. Hold \(settings.hotkey.shortName) to dictate" : "Allow \(keyPermissionName) access…"
        }
    }

    /// What clicking the status line does when something needs fixing; nil when all is well.
    private var statusFix: Selector? {
        if !permissions.microphoneOK { return #selector(allowMicrophoneAction) }
        if !permissions.accessibility { return #selector(allowKeyAccessAction) }
        switch transcriber.state {
        case .noModel, .failed: return #selector(showSettingsAction)
        case .ready where !controller.monitor.isRunning: return #selector(allowKeyAccessAction)
        default: return nil
        }
    }

    @objc private func allowMicrophoneAction() { permissions.requestMicrophone() }

    @objc private func allowKeyAccessAction() {
        guard permissions.accessibility else { return permissions.requestAccessibility() }
        // macOS says it's allowed but isn't passing key presses on yet (common right after an
        // update): show the list so the switch can be turned off and on.
        let pane = Distribution.isAppStore ? "Privacy_ListenEvent" : "Privacy_Accessibility"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // When something needs fixing, the top line says what and fixes it when clicked.
        let fix = statusFix
        let header = NSMenuItem(title: statusLine, action: fix, keyEquivalent: "")
        header.target = self
        header.isEnabled = fix != nil
        if fix != nil { header.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) }
        menu.addItem(header)
        if fix == nil {
            let hint = NSMenuItem(title: "Double-tap \(settings.hotkey.shortName) for hands-free", action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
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

        if let ready = updater.ready {
            let update = NSMenuItem(title: "Restart to Update to \(ready.release.version)", action: #selector(updateNowAction), keyEquivalent: "")
            update.target = self
            update.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            menu.addItem(update)
        } else if updater.needsManualUpdate, let available = updater.available {
            let update = NSMenuItem(title: "Get WhisperMax \(available.version)…", action: #selector(openWebsite), keyEquivalent: "")
            update.target = self
            update.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: nil)
            menu.addItem(update)
        }
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        // macOS 26 gives Quit an icon of its own, which pushed Settings in on its own: give the rest of
        // this group icons too so they line up.
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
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
    @objc private func updateNowAction() { updater.installNow() }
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
        // The live text above the pill, short and long.
        let words = LiveTextModel()
        for (name, text) in [("live-short", "Can you send me the deck"),
                             ("live-long", "Can you send me the deck from Tuesday's board meeting before lunch? I want to look at the hiring plan again, especially the part about the two new engineers we talked about, and the budget for the offsite in March.")] {
            OverlayController.layOut(text, in: words)
            model.mode = .listening(handsFree: false)
            let view = VStack(spacing: -4) {
                LiveTextView(model: words).frame(width: OverlayController.liveTextSize.width, height: OverlayController.liveTextSize.height)
                OverlayView(model: model, asPicture: true).frame(width: 220, height: 56)
            }.padding(24)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 3
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("overlay-\(name).png"))
            }
        }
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

    /// Plays recordings into the app in place of the microphone, holding the key down for each one and
    /// letting go `releaseAfter` seconds after its end. Prints one JSON line per dictation: what was
    /// typed, how long after letting go, and the live text as it appeared. `modes` dictates each file
    /// once per entry, live text off (false) or on (true), in reverse order for every other file
    /// (--compare is off,on; --modes off,off measures how much the text varies by itself). No
    /// microphone is used.
    private func runPlaybackTest(files: [String], modes: [Bool]?, releaseAfter: Double) {
        setvbuf(stdout, nil, _IOLBF, 0)
        // Settings are saved, so put back what the user had before exiting.
        let saved = (settings.playSounds, settings.showLiveText)
        func restoreAndExit(_ code: Int32) -> Never {
            (settings.playSounds, settings.showLiveText) = saved
            UserDefaults.standard.synchronize()
            exit(code)
        }
        settings.playSounds = false
        startModel()
        var typed: (text: String, at: Date)?
        var live: [(at: Date, covered: Int, text: String)] = []
        controller.deliverForTesting = { typed = ($0, Date()) }
        controller.onLiveTextForTesting = { live.append((Date(), $1, $0)) }
        Task { @MainActor in
            func pause(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1_000_000_000)) }
            let launched = Date()
            while !transcriber.isReady {
                guard Date().timeIntervalSince(launched) < 1800 else { print("The speech model was not ready after 30 minutes."); restoreAndExit(1) }
                await pause(0.2)
            }
            await pause(1)
            let key = controller.monitor
            for (n, file) in files.enumerated() {
                guard let audio = try? AudioRecorder.loadFile(URL(fileURLWithPath: file)) else {
                    print("{\"file\": \"\((file as NSString).lastPathComponent)\", \"error\": \"unreadable\"}")
                    continue
                }
                let seconds = Double(audio.count) / AudioRecorder.target.sampleRate
                let order = modes.map { n % 2 == 0 ? $0 : $0.reversed() } ?? [settings.showLiveText]
                for (run, liveOn) in order.enumerated() {
                    settings.showLiveText = liveOn
                    controller.playbackForTesting = audio
                    typed = nil
                    live = []
                    await pause(1.5)
                    func cpuSeconds() -> Double {
                        var usage = rusage()
                        getrusage(RUSAGE_SELF, &usage)
                        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
                    }
                    let cpuBefore = cpuSeconds()
                    key.onHotkeyDown?()
                    let started = Date()
                    await pause(seconds + releaseAfter)
                    key.onHotkeyUp?()
                    let released = Date()
                    while typed == nil, controller.isRecording || controller.pendingTranscriptions > 0, Date().timeIntervalSince(released) < 30 {
                        await pause(0.01)
                    }
                    let cpu = cpuSeconds() - cpuBefore
                    // How long after the words were said each live text appeared.
                    let lags = live.map { $0.at.timeIntervalSince(started) - Double($0.covered) / AudioRecorder.target.sampleRate }.sorted()
                    let row: [String: Any] = [
                        "file": (file as NSString).lastPathComponent,
                        "seconds": (seconds * 100).rounded() / 100,
                        "live": liveOn,
                        "run": run,
                        "latency": typed.map { ($0.at.timeIntervalSince(released) * 1000).rounded() / 1000 } ?? -1,
                        "typed": typed?.text ?? "",
                        "updates": live.count,
                        "cpu": (cpu * 1000).rounded() / 1000,
                        "first_update": live.first.map { ($0.at.timeIntervalSince(started) * 100).rounded() / 100 } ?? -1,
                        "median_lag": lags.isEmpty ? -1 : (lags[lags.count / 2] * 1000).rounded() / 1000,
                        "last_live": live.last?.text ?? "",
                    ]
                    if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let line = String(data: data, encoding: .utf8) {
                        print(line)
                    }
                }
            }
            restoreAndExit(0)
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
