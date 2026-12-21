import AppKit
import AVFoundation
import WhisperMaxCore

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
    private var session: Session?
    private var chunkTimer: Timer?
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

    /// One recording, plus the text of any pieces already transcribed while it was still going.
    private final class Session {
        var committed = 0
        var partialTexts: [String] = []
        var cancelled = false
        let started = Date()
        /// Apple Speech streams while recording: the live session and how many samples it has been fed.
        var live: AnyObject?
        var liveStarting: Task<AnyObject?, Never>?
        var fed = 0
    }

    init(transcriber: Transcriber, history: History, overlay: OverlayController) {
        self.transcriber = transcriber
        self.history = history
        self.overlay = overlay

        recorder.onLevel = { [weak overlay] level in overlay?.model.push(level: level) }
        overlay.model.onStop = { [weak self] in
            guard let self, self.isRecording else { return }
            self.machine.reset()
            self.finishRecording()
        }
        overlay.model.onCancel = { [weak self] in
            guard let self, self.isRecording else { return }
            self.machine.reset()
            self.cancelRecording()
        }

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

    private func hotkeyDown() { apply(machine.hotkeyDown(at: now)) }
    private func hotkeyUp() { apply(machine.hotkeyUp(at: now)) }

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
        let result = machine.escape()
        apply(result.actions)
        return result.swallow
    }

    private func updateActivity() {
        let busy = isRecording || pendingTranscriptions > 0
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
            case .enterHandsFree:
                overlay.show(.listening(handsFree: true))
                playStartSound()
            case .scheduleTapTimeout(let delay):
                DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.02) { [weak self] in
                    guard let self else { return }
                    self.apply(self.machine.tapTimeout(at: self.now))
                }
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
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            machine.reset()
            overlay.show(.message("WhisperMax needs microphone access"))
            Permissions.shared.requestMicrophone()
            return
        }

        isRecording = true
        startSoundPlayed = false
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
                    if self.transcriber.engine == .parakeet, self.queuedJobs == 0 { self.transcriber.warmUp() }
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

    private func finishRecording() {
        guard isRecording, let session else { return }
        stopTimers()
        isRecording = false
        self.session = nil
        if startSoundPlayed { Sounds.stop() }
        pendingTranscriptions += 1
        overlay.show(.transcribing)
        let releasedAt = Date()
        let held = releasedAt.timeIntervalSince(session.started)

        // People often let go of the key on their last syllable, so keep recording 0.15 s more,
        // unless they had already stopped talking: then there is nothing more to catch.
        let recent = recorder.samples(from: max(0, recorder.sampleCount - 10 * AudioAnalysis.sampleRate))
        let tail = AudioAnalysis.endsQuietly(recent) ? 0 : 0.15
        recorder.stop(tail: tail) { [weak self] samples in
            guard let self else { return }
            let summary = AudioAnalysis.summarize(samples)
            let remainder = session.committed < samples.count ? Array(samples[session.committed...]) : []
            let language = self.settings.languageCode
            let vocabulary = self.settings.vocabulary
            self.enqueue {
                defer { self.transcriptionDone() }
                if let starting = session.liveStarting {
                    // Apple Speech: hand over the last bit of audio and collect the text.
                    session.live = await starting.value
                    self.feedLiveSession(session, samples: samples)
                    guard #available(macOS 26.0, *), let live = session.live as? AppleSpeechSession else {
                        self.overlay.show(.message("Apple Speech isn't available"))
                        return
                    }
                    guard AudioAnalysis.hasSpeech(summary) else {
                        await live.cancel()
                        self.explainEmptyRecording(summary, held: held)
                        return
                    }
                    let raw = (try? await live.finish()) ?? ""
                    self.deliver(TextCleanup.clean(raw), summary: summary, releasedAt: releasedAt, held: held)
                    return
                }
                guard AudioAnalysis.hasSpeech(summary) else {
                    self.explainEmptyRecording(summary, held: held)
                    return
                }
                var parts = session.partialTexts
                if AudioAnalysis.hasSpeech(AudioAnalysis.summarize(remainder)) {
                    do {
                        parts.append(try await self.transcriber.transcribe(remainder, language: language, vocabulary: vocabulary))
                    } catch {
                        NSLog("WhisperMax: transcription failed: \(error)")
                        self.overlay.show(.message("Transcription failed"))
                        return
                    }
                }
                self.deliver(TextCleanup.clean(TextCleanup.join(parts)), summary: summary, releasedAt: releasedAt, held: held)
            }
        }
    }

    static let microphoneFailedMessage = "Microphone didn't work. Try again."

    /// A dictation that ends with nothing typed always says why, unless it was a slip of the finger.
    private func explainEmptyRecording(_ summary: AudioAnalysis.Summary, held: TimeInterval) {
        switch AudioAnalysis.emptyReason(summary, heldSeconds: held) {
        case .slip:
            break
        case .microphone:
            NSLog("WhisperMax: nothing typed: the microphone gave \(String(format: "%.1f", summary.duration))s of audio in \(String(format: "%.1f", held))s, loudest \(summary.peakRMS)")
            overlay.show(.message(Self.microphoneFailedMessage))
        case .noSpeech:
            NSLog("WhisperMax: nothing typed: no speech in \(String(format: "%.1f", summary.duration))s of audio, loudest \(summary.peakRMS)")
            overlay.show(.message("Didn't hear anything"))
        }
    }

    private func deliver(_ text: String, summary: AudioAnalysis.Summary, releasedAt: Date, held: TimeInterval) {
        guard !TextCleanup.isLikelyHallucination(text, speechSeconds: summary.speechSeconds) else {
            NSLog("WhisperMax: nothing typed: the speech model found no words in \(String(format: "%.1f", summary.duration))s of audio")
            if held >= 0.7 { overlay.show(.message("Didn't catch that")) }
            return
        }
        if let deliverForTesting {
            deliverForTesting(text)
            return
        }
        let output = settings.addTrailingSpace ? text + " " : text
        let outcome = TextInserter.insert(output)
        let latency = Date().timeIntervalSince(releasedAt)
        let model: String? = if case .ready(let id) = transcriber.state { id } else { nil }
        history.add(text, audioSeconds: summary.duration, latency: latency, model: model)
        Telemetry.shared.dictated()
        NSLog("WhisperMax: \(String(format: "%.1f", summary.duration))s of audio, pasted \(String(format: "%.2f", latency))s after release")
        if outcome == .copiedOnly {
            overlay.show(.message("Copied. Press ⌘V to paste"))
        }
    }

    private func cancelRecording() {
        guard isRecording else { return }
        stopTimers()
        isRecording = false
        session?.cancelled = true
        if let starting = session?.liveStarting {
            Task {
                if #available(macOS 26.0, *), let live = await starting.value as? AppleSpeechSession { await live.cancel() }
            }
        }
        session = nil
        recorder.cancel()
        if pendingTranscriptions > 0 {
            overlay.show(.transcribing)
        } else {
            // A combo key or a stray tap: drop the pill at once rather than fading a flash out.
            overlay.hide(animated: startSoundPlayed)
        }
        onStateChange?()
    }

    private func stopTimers() {
        soundWork?.cancel()
        chunkTimer?.invalidate()
        chunkTimer = nil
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
        let language = settings.languageCode
        let vocabulary = settings.vocabulary
        enqueue {
            guard !session.cancelled, AudioAnalysis.hasSpeech(AudioAnalysis.summarize(piece)) else { return }
            do {
                session.partialTexts.append(try await self.transcriber.transcribe(piece, language: language, vocabulary: vocabulary))
            } catch {
                NSLog("WhisperMax: transcribing part of a long dictation failed: \(error)")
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
        }
    }

    // MARK: - Menu actions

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
