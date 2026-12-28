import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var permissions = Permissions.shared
    @ObservedObject var transcriber: Transcriber
    @ObservedObject var history: History
    @ObservedObject var updater: Updater
    @ObservedObject var polisher = Polisher.shared
    @State private var devices: [InputDevice] = AudioDevices.inputDevices()
    @State private var updateMessage: String?
    /// For rendering screenshots in debug builds: only the model and preference sections, so no
    /// permissions state or dictation history ends up in the picture.
    var screenshot = false

    var body: some View {
        Form {
            header
            if !screenshot { setupSection }
            modelSection
            if !screenshot { howToSection }
            preferencesSection
            if !screenshot {
                historySection
                footer
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 560, idealWidth: 580, minHeight: 640, idealHeight: 760)
        .onAppear { devices = AudioDevices.inputDevices() }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("WhisperMax").font(.title2.weight(.semibold))
                Text("Hold \(settings.hotkey.shortName) to dictate into any app. Runs entirely on this Mac.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }

    private var setupSection: some View {
        Section("Setup") {
            SetupRow(done: permissions.microphoneOK,
                     title: "Microphone access",
                     detail: "So WhisperMax can hear you while the key is down.",
                     action: permissions.microphoneOK ? nil : ("Allow", { permissions.requestMicrophone() }))
            SetupRow(done: permissions.accessibility,
                     title: Distribution.isAppStore ? "Input Monitoring access" : "Accessibility access",
                     detail: Distribution.isAppStore
                        ? "Lets WhisperMax notice when you hold \(settings.hotkey.shortName). Turn on WhisperMax in the list that opens. WhisperMax only looks for that key."
                        : "Lets WhisperMax notice the \(settings.hotkey.shortName) key and paste into the app you're using. Turn on WhisperMax in the list that opens.",
                     action: permissions.accessibility ? nil : ("Open Settings", { permissions.requestAccessibility() }))
            if settings.hotkey == .fn, !Distribution.isAppStore {
                SetupRow(done: permissions.globeKeyDoesNothing,
                         title: "Globe key set to “Do Nothing”",
                         detail: "Otherwise pressing fn also opens the emoji picker. In Keyboard settings, set “Press 🌐 key to” Do Nothing.",
                         action: permissions.globeKeyDoesNothing ? nil : ("Fix", { permissions.setGlobeKeyToDoNothing() }))
            }
            if permissions.wisprFlowRunning {
                SetupRow(done: false,
                         title: "Quit Wispr Flow",
                         detail: "It also listens to fn, so both apps would type the same thing. Also remove it from Login Items in System Settings.",
                         action: Distribution.isAppStore ? nil : ("Quit Wispr Flow", { permissions.quitWisprFlow() }))
            }
            SetupRow(done: transcriber.isReady && activeModelSupportsLanguage,
                     title: "Speech model",
                     detail: modelStatusText,
                     action: nil)
        }
    }

    /// False when the model in use can't understand the Language setting (Parakeet v2 with Spanish).
    private var activeModelSupportsLanguage: Bool {
        guard let id = transcriber.readyModelID, let option = ModelOption.named(id) else { return true }
        return option.supports(language: settings.language)
    }

    private var modelStatusText: String {
        guard let pending = transcriber.pendingSwitch else { return currentModelStatus }
        let name = ModelOption.named(pending.id)?.name ?? pending.id
        let step = pending.progress.map { "downloading, \(Int($0 * 100))%" } ?? "optimizing it for this Mac"
        return "\(currentModelStatus) Switching to \(name) in the background (\(step)). Dictation keeps working meanwhile."
    }

    private var currentModelStatus: String {
        switch transcriber.state {
        case .noModel: return "Choose one below. Models download once from Hugging Face, then work offline."
        case .downloading(let id, let p): return "Downloading \(ModelOption.named(id)?.name ?? id)… \(Int(p * 100))%"
        case .loading(let id): return "Optimizing \(ModelOption.named(id)?.name ?? id) for this Mac. The first time can take a few minutes."
        case .ready(let id):
            if let option = ModelOption.named(id), !option.supports(language: settings.language) {
                return "\(option.name): \(option.languageReason(settings.language))"
            }
            return "\(ModelOption.named(id)?.name ?? id) is ready."
        case .failed(let message): return message
        }
    }

    private var modelSection: some View {
        Section {
            ForEach(ModelOption.all) { option in
                ModelRow(option: option,
                         selected: ModelOption.listedID(for: settings.modelID) == option.id,
                         recommended: option.id != ModelOption.recommendedID(language: settings.language) ? nil
                            : settings.language == "en" ? "Recommended for English" : "Recommended",
                         state: transcriber.state.listed,
                         pending: transcriber.pendingSwitch?.id == option.id ? transcriber.pendingSwitch : nil,
                         downloaded: transcriber.downloadedIDs.contains(option.id),
                         unsupportedReason: !option.isAvailableOnThisMac ? option.unavailableReason
                            : option.supports(language: settings.language) ? nil : option.languageReason(settings.language),
                         speed: option.speedText(measured: history.typicalLatency(model: option.id)),
                         select: {
                             settings.modelID = option.id
                             transcriber.use(option.id)
                         },
                         delete: { transcriber.delete(option.id) })
            }
        } header: {
            Text("Speech model")
        } footer: {
            Text("Every option runs on this Mac. Nothing you say leaves your computer.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var howToSection: some View {
        Section("How to use") {
            HowToRow(keys: "Hold \(settings.hotkey.shortName)", text: Distribution.isAppStore
                     ? "Talk, then let go. The text is copied, so press ⌘V to paste it."
                     : "Talk, then let go. The text is pasted where your cursor is.")
            HowToRow(keys: "Double-tap \(settings.hotkey.shortName)", text: "Hands-free: keeps listening until you press \(settings.hotkey.shortName) again.")
            HowToRow(keys: "esc", text: "Cancel. You can undo for 10 seconds, and the text stays in Recent dictations.")
            if settings.hotkey == .fn, Distribution.isAppStore {
                HowToRow(keys: "Tip", text: "In System Settings, Keyboard, set “Press 🌐 key to” Do Nothing, and under Dictation set Shortcut to anything but “Press 🌐 Twice”. Otherwise fn also opens the emoji picker or Apple's own dictation.")
            }
            if settings.pasteLastShortcut, !Distribution.isAppStore {
                HowToRow(keys: "⌃⌘V", text: "Paste your last dictation again.")
            }
        }
    }

    private var preferencesSection: some View {
        Section("Preferences") {
            Picker("Shortcut", selection: $settings.hotkey) {
                ForEach(HotkeyChoice.allCases) { Text($0.label).tag($0) }
            }
            Picker("Microphone", selection: $settings.inputDeviceUID) {
                Text("Automatic (skips AirPods mics)").tag("")
                ForEach(devices) { Text($0.name).tag($0.uid) }
            }
            Picker("Language", selection: $settings.language) {
                ForEach(LanguageOption.all) { Text($0.name).tag($0.code) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Vocabulary")
                TextField("Names, product names and acronyms, separated by commas", text: $settings.vocabulary, axis: .vertical)
                    .lineLimit(2...4)
                    .textFieldStyle(.roundedBorder)
                Text(settings.modelID == "parakeet-tdt-0.6b-v3"
                     ? "Used by the Whisper models and the English Parakeet model."
                     : "Helps with names and jargon. Names you fix by hand after dictating are added here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Clean up what I say", isOn: $settings.cleanUpSpeech)
                    .disabled(settings.language != "en")
                Text(settings.language == "en"
                     ? "Leaves out fillers such as \u{201C}like\u{201D} and \u{201C}you know\u{201D}, and turns \u{201C}Tuesday, no wait, Wednesday\u{201D} into \u{201C}Wednesday\u{201D}. Writes out emails, web addresses and file names. Adds no wait."
                     : "English only.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if settings.language == "en" {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Smarter clean-up", isOn: $settings.smarterCleanUp)
                        .disabled(!settings.cleanUpSpeech || !Polisher.hasEnoughMemory)
                    Text(Polisher.hasEnoughMemory
                         ? "A language model on this Mac reads each dictation once more and fixes misheard words, such as \u{201C}leash\u{201D} for \u{201C}lease\u{201D}, and changes of mind the rules miss. Text appears about a second later. A \(Polisher.sizeLabel) download."
                         : "Needs a Mac with 16 GB of memory or more.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let status = smarterStatus {
                        Text(status).font(.caption).foregroundStyle(Color.accentColor)
                    }
                    if !settings.smarterCleanUp, polisher.state == .downloaded {
                        Button("Delete the downloaded model", role: .destructive) { polisher.deleteModel() }
                            .buttonStyle(.link).font(.caption)
                    }
                }
                .onChange(of: settings.smarterCleanUp) { _, on in on ? polisher.enable() : polisher.disable() }
            }
            if settings.language == "en", !Distribution.isAppStore {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Use names and terms on screen", isOn: $settings.useScreenWords)
                    Text("Reads the text around the cursor in the app you\u{2019}re dictating into, so names and terms already there come out spelled the same, and notices names you fix after dictating. Never leaves this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Show words as you speak", isOn: $settings.showLiveText)
                    .disabled(ModelOption.named(settings.modelID)?.engine != .parakeet)
                Text(ModelOption.named(settings.modelID)?.engine == .parakeet
                     ? "Your words appear above the recording pill while you talk. What gets pasted is the same either way."
                     : "Works with the Parakeet models.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Add a space after each dictation", isOn: $settings.addTrailingSpace)
            Toggle("Play sounds when recording starts and stops", isOn: $settings.playSounds)
            if !Distribution.isAppStore {
                Toggle("⌃⌘V pastes the last dictation", isOn: $settings.pasteLastShortcut)
            }
            Toggle("Open at login", isOn: $settings.launchAtLogin)
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Share anonymous usage stats", isOn: $settings.shareUsageStats)
                Text("Once a day you dictate: a random ID, the app and macOS versions, your chip, model and language, so we can count installs and daily users. Never audio, text or your vocabulary.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var smarterStatus: String? {
        guard settings.smarterCleanUp else { return nil }
        switch polisher.state {
        case .downloading(let p): return "Downloading… \(Int(p * 100))%"
        case .loading: return "Loading…"
        case .ready, .downloaded: return "On"
        case .failed(let why): return why
        case .notDownloaded: return nil
        }
    }

    private var historySection: some View {
        Section {
            if history.entries.isEmpty {
                Text("Nothing yet.").foregroundStyle(.secondary)
            } else {
                ForEach(history.entries.prefix(15)) { entry in
                    HistoryRow(entry: entry)
                }
            }
        } header: {
            HStack {
                Text("Recent dictations")
                Spacer()
                if !history.entries.isEmpty {
                    Button("Clear") { history.clear() }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private var footer: some View {
        Section {
            HStack {
                Text("Version \(AppInfo.version)").foregroundStyle(.secondary)
                if Distribution.isAppStore {
                    EmptyView()
                } else if let ready = updater.ready {
                    Button("Restart to update to \(ready.release.version)") { updater.installNow() }
                } else if let version = updater.downloading {
                    Text("Downloading version \(version)…").foregroundStyle(.secondary).font(.caption)
                } else if updater.needsManualUpdate, let available = updater.available {
                    Button("Get version \(available.version)") { NSWorkspace.shared.open(AppInfo.website) }
                } else {
                    Button("Check for updates") {
                        updater.check { found in updateMessage = found ? nil : "You're up to date." }
                    }
                    .buttonStyle(.link)
                    if let updateMessage { Text(updateMessage).foregroundStyle(.secondary).font(.caption) }
                }
                Spacer()
                Button("Quit WhisperMax") { NSApp.terminate(nil) }
            }
        }
    }
}

private struct SetupRow: View {
    let done: Bool
    let title: String
    let detail: String
    let action: (String, () -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .font(.system(size: 16))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let action {
                Button(action.0, action: action.1)
            }
        }
    }
}

private struct ModelRow: View {
    let option: ModelOption
    let selected: Bool
    /// Badge text when this is the recommended model.
    let recommended: String?
    let state: Transcriber.State
    /// Set while this model is being prepared in the background to replace the one in use.
    let pending: Transcriber.PendingSwitch?
    let downloaded: Bool
    /// Why it can't be used here (an older chip, an older macOS, or the Language setting), if so.
    let unsupportedReason: String?
    let speed: String?
    let select: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .font(.system(size: 15))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(option.name).fontWeight(.medium)
                    Text(option.sizeLabel).font(.caption).foregroundStyle(.secondary)
                    if let recommended {
                        Text(recommended)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Text(unsupportedReason ?? option.summary)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !unsupported, let speed {
                    Text(speed)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let status { Text(status).font(.caption).foregroundStyle(Color.accentColor) }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                if !unsupported && !selected && pending == nil {
                    Button(downloaded || option.engine == .apple ? "Use" : "Download", action: select)
                        .controlSize(.small)
                }
                if downloaded && !isActive && !selected && pending == nil && option.engine != .apple {
                    Button("Delete", role: .destructive, action: delete).buttonStyle(.link).font(.caption)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if !unsupported { select() } }
        .opacity(unsupported ? 0.45 : 1)
    }

    private var unsupported: Bool { unsupportedReason != nil }

    private var isActive: Bool {
        if case .ready(let id) = state { return id == option.id }
        return false
    }

    private var status: String? {
        if let pending {
            return pending.progress.map { "Switching to this in the background: downloading… \(Int($0 * 100))%" }
                ?? "Switching to this in the background: optimizing for this Mac…"
        }
        switch state {
        case .downloading(let id, let p) where id == option.id: return "Downloading… \(Int(p * 100))%"
        case .loading(let id) where id == option.id: return "Optimizing for this Mac. The first time takes a few minutes…"
        // The filled circle shows the model in use, and Use against Download shows what's on this Mac.
        default: return nil
        }
    }
}

private struct HowToRow: View {
    let keys: String
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(keys)
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .frame(width: 120, alignment: .leading)
            Text(text).foregroundStyle(.secondary)
        }
    }
}

private struct HistoryRow: View {
    let entry: History.Entry
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text).lineLimit(3).textSelection(.enabled)
                Text("\(entry.date.formatted(date: .omitted, time: .shortened)) · \(String(format: "%.1f", entry.audioSeconds))s of audio · \(entry.cancelled == true ? "cancelled" : "ready in \(String(format: "%.2f", entry.latency))s")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button(copied ? "Copied" : "Copy") {
                TextInserter.copy(entry.text)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
            }
            .buttonStyle(.link).font(.caption)
        }
    }
}
