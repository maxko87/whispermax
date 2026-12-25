import AppKit
import AVFoundation
import WhisperMaxCore
import WhisperMaxParakeet

/// Ties the hotkey, microphone, model and paste together.
@MainActor
final class DictationController {
    private let settings = AppSettings.shared
    private let transcriber: Transcriber
    private let history: History
    private let overlay: OverlayController
    private let recorder = AudioRecorder()
    let monitor = HotkeyMonitor()

    private var machine = DictationStateMachine()
    private(set) var isRecording = false
    private(set) var pendingTranscriptions = 0
    private var chain: Task<Void, Never>?
    /// Transcriptions waiting in or running on `chain`.
    private var queuedJobs = 0
    private var soundWork: DispatchWorkItem?
    /// Whether this recording's start sound has played (the stop sound only plays if it did).
    private var startSoundPlayed = false
    /// The stop sound of the last recording, while it is still to come.
    private var stopSound: DispatchWorkItem?
    /// How many loudness values in a row, 25 ms apart, were quiet enough to be a pause.
    private var quietLevels = 0
    private var session: Session?
    /// What the last dictation typed, and into which app: the next one checks whether a name in it was fixed.
    private var lastTyped: (app: pid_t, text: String, at: Date)?
    /// The dictation Undo would bring back, while that is on offer.
    private var undoable: Cancelled?
    private var chunkTimer: Timer?
    /// "Show words as you speak": transcribes what was said so far for the words above the pill.
    private var liveTextTimer: Timer?
    /// Held while recording or transcribing so macOS gives dictation full speed.
    private var activity: NSObjectProtocol?

    var onStateChange: (() -> Void)?
    /// Test hooks (--dictation-test): take the text instead of pasting and remembering it, and
    /// make the microphone's next starts deliver no audio.
    var deliverForTesting: ((String) -> Void)?
    var stalledMicrophoneStartsForTesting: Int {
        get { recorder.stalledStartsForTesting }
        set { recorder.stalledStartsForTesting = newValue }
    }
    /// Test hooks (--playback-test): recordings play this audio instead of using the microphone,
    /// and the live text is reported with how many samples it covers.
    var playbackForTesting: [Float]? {
        get { recorder.playbackForTesting }
        set { recorder.playbackForTesting = newValue }
    }
    var onLiveTextForTesting: ((String, Int) -> Void)?

    /// One recording, plus the text of any pieces already transcribed while it was still going.
    private final class Session {
        var committed = 0
        var pieces = DictationPieces()
        var cancelled = false
        let started = Date()
        /// Parakeet: the newest pass over everything said since `committed`, started at a pause.
        var ahead = LookAhead()
        var aheadText: Task<String?, Never>?
        var aheadRunning = false
        var memory = ParakeetEngine.Memory()
        /// Names and terms to listen for: the vocabulary list, then what was around the cursor.
        var words: [String] = []
        /// Apple Speech streams while recording: the live session and how many samples it has been fed.
        var live: AnyObject?
        var liveStarting: Task<AnyObject?, Never>?
        var fed = 0
        /// The words above the pill: a pass for them is running, the end of the newest one, and the
        /// finished stretches still being transcribed (until they are, part of the text is missing).
        var previewRunning = false
        var previewCovered = 0
        var piecesPending = 0
    }

    /// A dictation cancelled with Escape or the X. Its audio is held only by the queued
    /// transcription, so it is gone from memory once that is done.
    private final class Cancelled {
        var state = CancelledDictation()
        let at = Date()
        let audioSeconds: Double
        /// Its entry in the recent dictations, once the text is ready.
        var entryID: History.Entry.ID?
        /// Undo was clicked before the text was ready, so it counts as a pending transcription.
        var awaited = false

        init(audioSeconds: Double) { self.audioSeconds = audioSeconds }
    }

    init(transcriber: Transcriber, history: History, overlay: OverlayController) {
        self.transcriber = transcriber
        self.history = history
        self.overlay = overlay

        recorder.onLevel = { [weak self, weak overlay] level in
            overlay?.model.push(level: level)
            self?.heard(level: level)
        }
        overlay.model.onStop = { [weak self] in
            guard let self, self.isRecording else { return }
            self.machine.reset()
            self.finishRecording()
        }
        overlay.model.onCancel = { [weak self] in
            guard let self, self.isRecording else { return }
            self.machine.reset()
            self.cancelWithUndo()
        }
        overlay.model.onUndo = { [weak self] in self?.undoCancel() }
        overlay.model.onDismissUndo = { [weak self] in self?.dismissUndo() }

        monitor.onHotkeyDown = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyDown() }
        }
        monitor.onHotkeyUp = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyUp() }
        }
        monitor.onOtherKeyDown = { [weak self] keyCode, flags in
            MainActor.assumeIsolated { self?.otherKey(keyCode, flags) ?? false }
        }
        monitor.onEscape = { [weak self] in
            MainActor.assumeIsolated { self?.escape() ?? false }
        }
    }

    // MARK: - Hotkey events

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func hotkeyDown() { apply(machine.hotkeyDown(at: monitor.eventTime ?? now)) }
    private func hotkeyUp() { apply(machine.hotkeyUp(at: monitor.eventTime ?? now)) }

    /// No second tap came in time. If this runs late, the second tap may be waiting right behind it,
    /// so let the key events in first.
    private func tapTimeout(due: TimeInterval) {
        guard now - due < 0.05 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                self.apply(self.machine.tapTimeout(at: self.now))
            }
            return
        }
        apply(machine.tapTimeout(at: now))
    }

    private func otherKey(_ keyCode: Int64, _ flags: CGEventFlags) -> Bool {
        // ⌃⌘V pastes the last transcript again.
        if settings.pasteLastShortcut, !Distribution.isAppStore, keyCode == 9, machine.mode == .idle,
           flags.contains(.maskControl), flags.contains(.maskCommand),
           !flags.contains(.maskShift), !flags.contains(.maskAlternate) {
            DispatchQueue.main.async { self.pasteLast() }
            return true
        }
        let result = machine.otherKeyDown(isSpace: keyCode == 49 && !Distribution.isAppStore, at: now)
        if result.actions.contains(.cancelRecording) {
            NSLog("WhisperMax: key code \(keyCode) pressed with the hotkey, so the recording was cancelled")
        }
        apply(result.actions)
        return result.swallow
    }

    private func escape() -> Bool {
        // Escape again, while Undo is on offer, closes that.
        if !isRecording, undoable != nil, overlay.model.mode == .cancelled {
            dismissUndo()
            return true
        }
        let result = machine.escape()
        apply(result.actions)
        return result.swallow
    }

    private func updateActivity() {
        let busy = isRecording || pendingTranscriptions > 0 || queuedJobs > 0
        if busy, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Dictation")
        } else if !busy, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }

    private func apply(_ actions: [DictationAction]) {
        for action in actions {
            switch action {
            case .startRecording:
                startRecording()
            case .finishRecording:
                finishRecording()
            case .cancelRecording:
                cancelRecording()
            case .cancelWithUndo:
                cancelWithUndo()
            case .enterHandsFree:
                overlay.show(.listening(handsFree: true))
                playStartSound()
            case .scheduleTapTimeout(let delay):
                let due = now + delay + 0.02
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.02) { [weak self] in self?.tapTimeout(due: due) }
            }
        }
        updateActivity()
        onStateChange?()
    }

    // MARK: - Recording

    private func startRecording() {
        guard transcriber.isReady else {
            machine.reset()
            let message: String
            switch transcriber.state {
            case .downloading(_, let p): message = "Downloading speech model… \(Int(p * 100))%"
            case .loading: message = "Preparing speech model…"
            default: message = "Pick a speech model in WhisperMax settings"
            }
            overlay.show(.message(message))
            return
        }
        guard recorder.playbackForTesting != nil || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            machine.reset()
            overlay.show(.message("WhisperMax needs microphone access"))
            Permissions.shared.requestMicrophone()
            return
        }

        isRecording = true
        if settings.cleansUpSpeech { DispatchQueue.global(qos: .utility).async { SpokenCleanup.prepare() } }
        if settings.cleansUpSmarter { Polisher.shared.prepare() }
        // The microphone would pick up the last recording's stop sound.
        stopSound?.cancel()
        stopSound = nil
        startSoundPlayed = false
        quietLevels = 0
        let session = Session()
        self.session = session
        let preferredUID = settings.inputDeviceUID
        recorder.start(device: { AudioDevices.deviceToUse(preferredUID: preferredUID) }) { [weak self] error in
            // An error means the microphone would not start, or went quiet and restarting it did
            // not help. Stop now and say so, rather than let the user talk to a dead microphone.
            guard let self, let error, self.session === session else { return }
            NSLog("WhisperMax: microphone failed: \(error)")
            self.machine.reset()
            self.cancelRecording()
            Sounds.error()
            self.overlay.show(.message(Self.microphoneFailedMessage))
        }

        // Show the pill the moment the key goes down, for hold and double tap alike. A combo such as
        // fn + arrow cancels within a few frames, and then the pill disappears without fading out.
        overlay.show(.listening(handsFree: false))
        // The start sound waits a beat, so fn + arrow and other combos stay silent.
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.isRecording else { return }
            self.playStartSound()
        }
        soundWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)

        if transcriber.engine == .parakeet { listenForWords(in: session) }
        if transcriber.engine == .apple {
            let vocabulary = settings.vocabulary
            session.liveStarting = Task { await self.transcriber.makeLiveSession(vocabulary: vocabulary) }
            Task {
                session.live = await session.liveStarting?.value
            }
            chunkTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.feedLiveSession(session) }
            }
        } else {
            if transcriber.engine == .parakeet { transcriber.warmUp() }
            chunkTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.transcribeFinishedPieces()
                    // A pass in the last second kept the Neural Engine awake as well.
                    let recently = self.recorder.sampleCount - AudioAnalysis.sampleRate
                    let passed = (session.ahead.covered.map { $0.upperBound > recently } ?? false) || session.previewCovered > recently
                    if self.transcriber.engine == .parakeet, self.queuedJobs == 0, !session.aheadRunning, !session.previewRunning, !passed { self.transcriber.warmUp() }
                }
            }
            if transcriber.engine == .parakeet, settings.showLiveText {
                liveTextTimer = Timer.scheduledTimer(withTimeInterval: LivePreview.refreshSeconds, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshLiveText(session) }
                }
            }
        }
    }

    /// Streams new microphone audio into Apple Speech as it arrives.
    private func feedLiveSession(_ session: Session, samples: [Float]? = nil) {
        guard #available(macOS 26.0, *), let live = session.live as? AppleSpeechSession else { return }
        let new: [Float]
        if let samples {
            new = session.fed < samples.count ? Array(samples[session.fed...]) : []
        } else {
            new = recorder.samples(from: session.fed)
        }
        session.fed += new.count
        live.append(new)
    }

    private func playStartSound() {
        soundWork?.cancel()
        guard !startSoundPlayed else { return }
        startSoundPlayed = true
        Sounds.start()
    }

    /// Plays the stop sound after a delay, in place of one still waiting. Starting a sound holds up
    /// the main thread until the speakers are running, about 0.08 s for AirPods and 0.16 s for the
    /// built-in ones, so it comes after the paste whenever the text is quick.
    private func playStopSound(after delay: TimeInterval) {
        stopSound?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stopSound = nil
            Sounds.stop()
        }
        stopSound = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The dictation is done. ⌘V passes through our own event tap, on the main thread, so give it a
    /// moment before the sound.
    private func playPendingStopSound() {
        if stopSound != nil { playStopSound(after: 0.03) }
    }

    private func heard(level: Float) {
        // Levels up to 0.42 can be a pause; AudioAnalysis.quietTail decides. That looks at ten seconds
        // of audio, so only ask it after 0.1 s of quiet, and then every 0.05 s.
        quietLevels = level < 0.42 ? quietLevels + 1 : 0
        if quietLevels >= 4, quietLevels % 2 == 0 { transcribeAhead() }
    }

    /// Parakeet, at a pause: transcribe everything said so far, in case nothing more comes.
    private func transcribeAhead() {
        // One at a time: a pass that is out of date by the time it runs would only be in the way.
        guard isRecording, let session, transcriber.engine == .parakeet, !session.aheadRunning, queuedJobs == 0 else { return }
        let total = recorder.sampleCount
        let recent = recorder.samples(from: max(0, total - LookAhead.contextSamples), to: total)
        guard session.ahead.isDue(committed: session.committed, recent: recent, total: total) else { return }
        startPass(session, recent: recent, upTo: total)
    }

    private func startPass(_ session: Session, recent: [Float], upTo total: Int) {
        let audio = recorder.samples(from: session.committed, to: total)
        guard AudioAnalysis.hasSpeech(AudioAnalysis.summarize(audio)) else { return }
        session.ahead.started(committed: session.committed, recent: recent, total: total)
        session.aheadRunning = true
        session.previewCovered = max(session.previewCovered, total)
        let committed = session.committed
        let memory = session.memory
        let pass = Task(priority: .userInitiated) { try? await self.transcriber.transcribe(audio, language: nil, vocabulary: "", memory: memory) }
        session.aheadText = pass
        Task {
            let text = await pass.value
            if session.aheadText == pass { session.aheadRunning = false }
            if let text { self.showLiveText(session, text, committed: committed, covered: total) }
            // Smarter clean-up starts on what would be typed if nothing more is said.
            if self.settings.cleansUpSmarter, let text, let done = session.pieces.texts {
                Polisher.shared.lookEarly(at: self.tidy(TextCleanup.join(done + [text])))
            }
        }
    }

    /// "Show words as you speak": transcribe everything said so far, for the words above the pill.
    /// Only while nothing else is waiting for the model, so it never holds up a real transcription.
    /// It shares the dictation's memory, so the passes after it only decode what is new.
    private func refreshLiveText(_ session: Session) {
        guard isRecording, self.session === session, !session.previewRunning, !session.aheadRunning, queuedJobs == 0 else { return }
        let total = recorder.sampleCount
        let newAudio = Double(total - max(session.previewCovered, session.committed)) / Double(AudioAnalysis.sampleRate)
        guard newAudio >= LivePreview.minimumNewSeconds else { return }
        let committed = session.committed
        let audio = recorder.samples(from: committed, to: total)
        guard AudioAnalysis.hasSpeech(AudioAnalysis.summarize(audio)) else { return }
        session.previewRunning = true
        session.previewCovered = total
        let memory = session.memory
        Task {
            let text = try? await self.transcriber.transcribe(audio, language: nil, vocabulary: "", memory: memory)
            session.previewRunning = false
            if let text { self.showLiveText(session, text, committed: committed, covered: total) }
        }
    }

    /// Shows the finished stretches plus `latest`, a pass over everything after `committed`, cleaned
    /// up the way the typed text will be (smarter clean-up aside).
    private func showLiveText(_ session: Session, _ latest: String, committed: Int, covered: Int) {
        guard settings.showLiveText, isRecording, self.session === session, committed == session.committed,
              let text = LivePreview.text(pieces: session.pieces.texts, piecesPending: session.piecesPending, latest: latest) else { return }
        let shown = tidy(text)
        overlay.showLiveText(LivePreview.tail(shown, limit: 2 * LivePreview.maxCharacters))
        onLiveTextForTesting?(shown, covered)
    }

    private func finishRecording() {
        guard isRecording, let session else { return }
        let releasedAt = Date()
        stopTimers()
        isRecording = false
        self.session = nil
        undoable = nil
        pendingTranscriptions += 1
        let held = releasedAt.timeIntervalSince(session.started)

        // People often let go of the key on their last syllable, so keep recording 0.15 s more,
        // unless they had already stopped talking: then there is nothing more to catch. A microphone
        // picked by hand may be a Bluetooth one, which delivers its audio late.
        let total = recorder.sampleCount
        let recent = recorder.samples(from: max(0, total - LookAhead.contextSamples), to: total)
        let enoughQuiet = settings.inputDeviceUID.isEmpty ? 0.18 : 0.3
        let tail = LookAhead.endsQuiet(recent, for: enoughQuiet) ? 0 : 0.15
        // Don't sit out those 0.15 s: transcribe what is there. If they add nothing, that is the text.
        let quick = transcriber.engine == .parakeet
        if quick, !session.ahead.isCurrent(committed: session.committed, recent: recent, total: total) {
            startPass(session, recent: recent, upTo: total)
        }
        let playsStopSound = startSoundPlayed
        // They end as soon as it has been that quiet, rather than always running out.
        recorder.stop(tail: tail, isDone: { LookAhead.endsQuiet($0, for: enoughQuiet) }) { [weak self] samples in
            guard let self else { return }
            // Not before the recording has ended, or the microphone would pick it up. Text that takes
            // longer than this is not worth waiting for in silence.
            if playsStopSound, !self.isRecording { self.playStopSound(after: quick ? 0.25 : 0) }
            let summary = AudioAnalysis.summarize(samples)
            let language = self.settings.languageCode
            let vocabulary = self.settings.vocabulary
            self.enqueue {
                defer {
                    self.playPendingStopSound()
                    self.transcriptionDone()
                }
                guard AudioAnalysis.hasSpeech(summary) else {
                    self.dropLiveSession(session)
                    self.explainEmptyRecording(summary, held: held)
                    return
                }
                switch await self.transcribe(session, samples: samples, language: language, vocabulary: vocabulary) {
                case .text(let text): self.deliver(text, summary: summary, releasedAt: releasedAt, held: held)
                case .nothing(let why): self.say(why)
                }
            }
        }
        overlay.show(.transcribing)
    }

    /// Transcribes a recording that has ended, or what is left of it if parts were done already.
    private func transcribe(_ session: Session, samples: [Float], language: String?, vocabulary: String) async -> Transcript {
        if let starting = session.liveStarting {
            // Apple Speech: hand over the last bit of audio and collect the text.
            session.live = await starting.value
            feedLiveSession(session, samples: samples)
            guard #available(macOS 26.0, *), let live = session.live as? AppleSpeechSession else {
                return .nothing("Apple Speech isn't available")
            }
            return .text(tidy((try? await live.finish()) ?? ""))
        }
        let remainder = session.committed < samples.count ? Array(samples[session.committed...]) : []
        let rest = AudioAnalysis.hasSpeech(AudioAnalysis.summarize(remainder)) ? remainder : nil
        var ready: String?
        if rest != nil, session.ahead.isCurrent(committed: session.committed, recent: Array(samples.suffix(LookAhead.contextSamples)), total: samples.count) {
            // Nothing was said since the last pass, so its text is complete.
            ready = await session.aheadText?.value
        }
        let result = await session.pieces.finish(ready: ready, rest: rest) { audio in
            do {
                return try await self.transcriber.transcribe(audio, language: language, vocabulary: vocabulary, memory: session.memory)
            } catch {
                NSLog("WhisperMax: transcription failed: \(error)")
                throw error
            }
        }
        var text = tidy(TextCleanup.join(result.texts))
        if !result.complete {
            guard !text.isEmpty else { return .nothing("Transcription failed") }
            // The rest is still typed; say that something is missing from it.
            if !isRecording { overlay.show(.message("Part of that could not be transcribed")) }
        }
        if settings.cleansUpSmarter, result.complete {
            text = await Polisher.shared.polish(text, within: Self.smarterPatience(for: text))
        }
        return .text(text)
    }

    /// Gathers the names and terms to listen for, off the main thread: asking another app for its text
    /// can take a moment. The vocabulary list comes first.
    private func listenForWords(in session: Session) {
        let listed = settings.vocabulary.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count >= 3 }
        let screen = settings.listensForScreenWords ? NSWorkspace.shared.frontmostApplication : nil
        // The last dictation, if it went into this same app recently: the user may have fixed a name in it since.
        let typed = lastTyped.flatMap { last in
            screen?.processIdentifier == last.app && Date().timeIntervalSince(last.at) < 20 * 60 ? last.text : nil
        }
        Task.detached(priority: .userInitiated) {
            let field = screen.flatMap { ScreenContext.field(in: $0) }
            var learned: [String] = []
            if let typed, let field, let list = MadeUpWords.bundled {
                learned = LearnedWords.fixes(typed: typed, now: field.before + field.after, isEveryday: list.isEveryday)
            }
            var seen: Set<String> = []
            let words = (listed + learned + (field?.terms ?? [])).filter { seen.insert($0.lowercased()).inserted }
            let fromScreen = field?.terms.count ?? 0
            await MainActor.run {
                self.learn(learned)
                NSLog("WhisperMax: listening for \(words.count) word(s), \(fromScreen) from the screen")
                guard !words.isEmpty, !session.cancelled else { return }
                session.words = Array(words.prefix(150))
                self.transcriber.listen(for: session.words, in: session.memory)
            }
        }
    }

    /// Adds names the user fixed by hand to the vocabulary list, where they can see and remove them.
    private func learn(_ words: [String]) {
        let listed = Set(settings.vocabulary.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let new = words.filter { !listed.contains($0.lowercased()) }
        guard !new.isEmpty else { return }
        let current = settings.vocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.vocabulary = ([current].filter { !$0.isEmpty } + new).joined(separator: ", ")
        NSLog("WhisperMax: learned \(new.count) word(s) from a fix")
    }

    /// How long smarter clean-up may take before the text is typed without it: about a second for a
    /// sentence, more for a long dictation (most of which it has usually read at pauses already).
    static func smarterPatience(for text: String) -> TimeInterval {
        min(4, 1.2 + Double(text.split(separator: " ").count) * 0.025)
    }

    private func tidy(_ raw: String) -> String {
        let text = TextCleanup.clean(raw)
        return settings.cleansUpSpeech ? SpokenCleanup.clean(text) : text
    }

    private func dropLiveSession(_ session: Session) {
        guard let starting = session.liveStarting else { return }
        Task {
            if #available(macOS 26.0, *), let live = await starting.value as? AppleSpeechSession { await live.cancel() }
        }
    }

    static let microphoneFailedMessage = "Microphone didn't work. Try again."
    private static let noWordsMessage = "Didn't catch that"

    /// A dictation that ends with nothing typed always says why, unless it was a slip of the finger.
    private func explainEmptyRecording(_ summary: AudioAnalysis.Summary, held: TimeInterval) {
        switch AudioAnalysis.emptyReason(summary, heldSeconds: held) {
        case .slip:
            break
        case .microphone:
            NSLog("WhisperMax: nothing typed: the microphone gave \(String(format: "%.1f", summary.duration))s of audio in \(String(format: "%.1f", held))s, loudest \(summary.peakRMS)")
            say(Self.microphoneFailedMessage)
        case .noSpeech:
            NSLog("WhisperMax: nothing typed: no speech in \(String(format: "%.1f", summary.duration))s of audio, loudest \(summary.peakRMS)")
            say("Didn't hear anything")
        }
    }

    /// Says how a finished dictation went, unless a new recording has started meanwhile: a message
    /// would replace its pill and then hide it, with the microphone still on.
    private func say(_ message: String) {
        guard !isRecording else { return }
        overlay.show(.message(message))
    }

    private func deliver(_ text: String, summary: AudioAnalysis.Summary, releasedAt: Date, held: TimeInterval) {
        guard !TextCleanup.isLikelyHallucination(text, speechSeconds: summary.speechSeconds) else {
            NSLog("WhisperMax: nothing typed: the speech model found no words in \(String(format: "%.1f", summary.duration))s of audio")
            if held >= 0.7 { say(Self.noWordsMessage) }
            return
        }
        if let deliverForTesting {
            deliverForTesting(text)
            return
        }
        insert(text)
        if settings.listensForScreenWords, let app = NSWorkspace.shared.frontmostApplication {
            lastTyped = (app.processIdentifier, text, Date())
        }
        let latency = Date().timeIntervalSince(releasedAt)
        history.add(text, audioSeconds: summary.duration, latency: latency, model: transcriber.readyModelID)
        NSLog("WhisperMax: \(String(format: "%.1f", summary.duration))s of audio, pasted \(String(format: "%.2f", latency))s after release")
    }

    /// Shown after Undo, which pastes the text and also leaves it on the clipboard.
    static let copiedMessage = "Copied to your clipboard"

    /// Pastes the text, or copies it in the App Store build. `quietly`: the caller says what happened.
    @discardableResult
    private func insert(_ text: String, keepOnClipboard: Bool = false, quietly: Bool = false) -> TextInserter.Outcome {
        let outcome = TextInserter.insert(settings.addTrailingSpace ? text + " " : text, keepOnClipboard: keepOnClipboard)
        Telemetry.shared.dictated()
        if outcome == .copiedOnly, !quietly {
            say("Copied. Press ⌘V to paste")
        }
        return outcome
    }

    // MARK: - Cancelling

    /// Escape or the X. It is transcribed at once rather than when Undo runs out: that way Undo is
    /// instant, and it is normally done long before a next dictation needs the model.
    private func cancelWithUndo() {
        guard isRecording, let session else { return }
        let samples = recorder.cancel()
        let summary = AudioAnalysis.summarize(samples)
        guard CancelledDictation.isWorthKeeping(summary) else {
            cancelRecording()
            return
        }
        stopTimers()
        isRecording = false
        self.session = nil
        let cancelled = Cancelled(audioSeconds: summary.duration)
        undoable = cancelled
        overlay.show(.cancelled)
        DispatchQueue.main.asyncAfter(deadline: .now() + CancelledDictation.undoSeconds) { [weak self] in
            guard let self, self.undoable === cancelled else { return }
            self.dismissUndo()
        }

        let language = settings.languageCode
        let vocabulary = settings.vocabulary
        enqueue {
            var transcript = await self.transcribe(session, samples: samples, language: language, vocabulary: vocabulary)
            if case .text(let text) = transcript, TextCleanup.isLikelyHallucination(text, speechSeconds: summary.speechSeconds) {
                transcript = .nothing(Self.noWordsMessage)
            }
            self.perform(cancelled.state.transcribed(transcript), for: cancelled)
            if cancelled.awaited { self.transcriptionDone() }
        }
        onStateChange?()
    }

    /// Time ran out, Escape again, or the X next to Undo. The text stays in the recent dictations.
    private func dismissUndo() {
        undoable = nil
        if overlay.model.mode == .cancelled { overlay.hide() }
    }

    private func undoCancel() {
        guard !isRecording, let cancelled = undoable else { return }
        undoable = nil
        perform(cancelled.state.undo(), for: cancelled)
        if overlay.model.mode == .cancelled { overlay.hide() }
        updateActivity()
        onStateChange?()
    }

    private func perform(_ actions: [CancelledDictation.Action], for cancelled: Cancelled) {
        for action in actions {
            switch action {
            case .save(let text):
                cancelled.entryID = history.add(text, audioSeconds: cancelled.audioSeconds, latency: Date().timeIntervalSince(cancelled.at),
                                                model: transcriber.readyModelID, cancelled: true)
                NSLog("WhisperMax: \(String(format: "%.1f", cancelled.audioSeconds))s of audio, cancelled and kept in the recent dictations")
            case .type(let text):
                // Also left on the clipboard, in case the cursor has moved since. Say so, or if the paste
                // missed, the text seems to have vanished.
                let outcome = insert(text, keepOnClipboard: true, quietly: true)
                say(outcome == .copiedOnly ? Self.copiedMessage + ". Press ⌘V to paste" : Self.copiedMessage)
                if let id = cancelled.entryID { history.undoCancel(id) }
            case .showTranscribing:
                cancelled.awaited = true
                pendingTranscriptions += 1
                overlay.show(.transcribing)
            case .say(let why):
                say(why)
            }
        }
    }

    /// A key combo, a stray tap or a microphone that failed: the recording is thrown away.
    private func cancelRecording() {
        guard isRecording else { return }
        stopTimers()
        isRecording = false
        session?.cancelled = true
        if let session { dropLiveSession(session) }
        session = nil
        recorder.cancel()
        if undoable != nil {
            // It interrupted the offer to undo an earlier cancel, so put that back.
            overlay.show(.cancelled)
        } else if pendingTranscriptions > 0 {
            overlay.show(.transcribing)
        } else {
            // A combo key or a stray tap: drop the pill at once rather than fading a flash out.
            overlay.hide(animated: startSoundPlayed)
        }
        // Not every caller comes through `apply`: the X on the pill and a failed microphone don't.
        updateActivity()
        onStateChange?()
    }

    private func stopTimers() {
        soundWork?.cancel()
        chunkTimer?.invalidate()
        chunkTimer = nil
        liveTextTimer?.invalidate()
        liveTextTimer = nil
    }

    private func transcriptionDone() {
        pendingTranscriptions -= 1
        defer { updateActivity() }
        if isRecording {
            // A new recording started while this one was finishing; leave its pill up.
        } else if pendingTranscriptions == 0, case .transcribing = overlay.model.mode {
            overlay.hide()
        }
        onStateChange?()
    }

    /// How eagerly to transcribe finished stretches while the user is still talking. Parakeet
    /// transcribes a whole 30 second dictation in about 0.3 s, so it only needs long ones split.
    private var piecePolicy: PiecePolicy { .longOnly }

    /// During long recordings, transcribe finished stretches in the background (cut at pauses),
    /// so letting go only waits for the last few seconds.
    private func transcribeFinishedPieces() {
        guard isRecording, let session else { return }
        let rate = AudioAnalysis.sampleRate
        let total = recorder.sampleCount
        if total > 30 * 60 * rate {
            // Hard stop after 30 minutes.
            machine.reset()
            finishRecording()
            return
        }
        let policy = piecePolicy
        guard Double(total - session.committed) >= policy.waitSeconds * Double(rate) else { return }
        let pending = recorder.samples(from: session.committed, to: total)
        guard let cut = policy.cut(pending) else { return }
        let piece = Array(pending[0..<cut])
        session.committed += cut
        session.piecesPending += 1
        session.memory = ParakeetEngine.Memory()
        transcriber.listen(for: session.words, in: session.memory)
        let pieceMemory = ParakeetEngine.Memory()
        transcriber.listen(for: session.words, in: pieceMemory)
        let language = settings.languageCode
        let vocabulary = settings.vocabulary
        enqueue {
            defer { session.piecesPending -= 1 }
            guard !session.cancelled, AudioAnalysis.hasSpeech(AudioAnalysis.summarize(piece)) else { return }
            do {
                session.pieces.add(try await self.transcriber.transcribe(piece, language: language, vocabulary: vocabulary, memory: pieceMemory))
            } catch {
                NSLog("WhisperMax: transcribing part of a long dictation failed, will try again at the end: \(error)")
                session.pieces.addFailed(piece)
            }
        }
    }

    /// Runs transcriptions one at a time, in the order they were recorded.
    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = chain
        queuedJobs += 1
        chain = Task(priority: .userInitiated) { @MainActor in
            await previous?.value
            await work()
            self.queuedJobs -= 1
            self.updateActivity()
        }
    }

    // MARK: - Menu actions

    /// Sets the microphone up for the next dictation, so it starts sooner. It stays off until then.
    func keepMicrophoneReady() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        let preferredUID = settings.inputDeviceUID
        recorder.keepReady(device: { AudioDevices.deviceToUse(preferredUID: preferredUID) })
    }

    func macDidWake() { recorder.renewReady() }

    func pasteLast() {
        guard let last = history.last else { return }
        TextInserter.insert(settings.addTrailingSpace ? last.text + " " : last.text)
    }

    func applyHotkeySetting() {
        monitor.hotkey = settings.hotkey
        machine.reset()
#if !APPSTORE
        if settings.hotkey == .fn { AppleDictationShortcut.pauseIfItUsesFn() } else { AppleDictationShortcut.restore() }
#endif
    }
}
