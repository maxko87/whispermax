import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation
import WhisperMaxCore

/// Captures microphone audio as 16 kHz mono floats, the format Whisper expects.
///
/// Each recording opens the chosen input device directly (a HAL input unit). AVAudioEngine's input
/// node is not used: it always opens the system default input first, and when that is a Bluetooth
/// headset and the recording then moves to the built-in microphone, the sample rate changes under
/// the engine. If macOS reports that change after the engine has started, the engine stops itself
/// and the recording stays empty while the pill is still on screen. Opening the wanted device
/// directly also never wakes the headset's microphone, and is about half a second quicker.
///
/// A watchdog restarts the microphone if audio stops arriving, and reports an error if that
/// doesn't bring it back.
///
/// Setting a unit up takes longer than starting it: macOS checks the microphone permission four
/// times on the way, about 16 ms each, and three of those come before the start. So `keepReady` sets
/// up the built-in microphone's next unit ahead of time. That unit is stopped: the microphone is off
/// and its indicator stays dark until a recording starts.
final class AudioRecorder {
    static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// Called on the main thread with a 0...1 loudness value, about 40 times a second.
    var onLevel: ((Float) -> Void)?

    /// Units are built and torn down here, and incoming audio is converted and stored here.
    private let queue = DispatchQueue(label: "WhisperMax.audio", qos: .userInteractive)
    private let lock = NSLock()
    /// The recording in progress. Guarded by `lock`.
    private var current: Capture?
    private var stalledStarts = 0

    /// The next recording's unit, set up but not running. Recorder queue only, like the rest here.
    private var ready: InputUnit?
    /// Picks the microphone to keep ready. nil until `keepReady` is called.
    private var readyDevice: (() -> AudioDeviceID?)?
    private var readyRequest = 0
    private var listening = false

    /// Test hook (--dictation-test --audio): recordings play this audio in real time instead of
    /// opening a microphone, then silence. No microphone is touched.
    var playbackForTesting: [Float]?

    /// Test hook (see MicTest): this many of the next microphone starts deliver no audio, the way
    /// a stalled microphone behaves, so the watchdog can be exercised.
    var stalledStartsForTesting: Int {
        get { lock.lock(); defer { lock.unlock() }; return stalledStarts }
        set { lock.lock(); stalledStarts = newValue; lock.unlock() }
    }

    /// One recording from start to stop. `samples` and `chunks` are guarded by the recorder's
    /// lock; everything else is only touched on the recorder's queue.
    private final class Capture {
        var samples: [Float] = []
        /// Pieces of audio received so far, so the watchdog can tell when they stop coming.
        var chunks = 0

        let device: () -> AudioDeviceID?
        let completion: (Error?) -> Void
        var input: InputUnit?
        var watchdog: DispatchSourceTimer?
        var seenChunks = 0
        var quietTicks = 0
        /// Watchdog ticks without audio before the microphone is restarted.
        var patienceTicks = 4
        /// The unit was set up ahead of time and has given no audio yet.
        var unprovenReadyUnit = false
        var restarts = 0
        var ended = false
        var levelSum: Float = 0
        var levelCount = 0
        /// When the first sample was recorded, in host time. Guarded by the lock.
        var firstSampleTime: UInt64 = 0

        init(device: @escaping () -> AudioDeviceID?, completion: @escaping (Error?) -> Void) {
            self.device = device
            self.completion = completion
        }
    }

    var sampleCount: Int {
        lock.lock(); defer { lock.unlock() }
        return current?.samples.count ?? 0
    }

    /// When the first sample of this recording was captured, in host time (for MicTest).
    var firstSampleTime: UInt64? {
        lock.lock(); defer { lock.unlock() }
        guard let time = current?.firstSampleTime, time > 0 else { return nil }
        return time
    }

    /// Copy of the audio captured so far, starting at `index`.
    func samples(from index: Int, to end: Int? = nil) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard let buffer = current?.samples else { return [] }
        let stop = min(end ?? buffer.count, buffer.count)
        guard index < stop else { return [] }
        return Array(buffer[index..<stop])
    }

    /// Starts a recording. `device` picks the microphone (nil for the system default) and is asked
    /// again if the microphone has to be restarted. `completion` runs on the main thread: with nil
    /// once the microphone is running, and with an error if it can't be started or later goes
    /// quiet and restarting it doesn't help.
    func start(device: @escaping () -> AudioDeviceID?, completion: @escaping (Error?) -> Void) {
        let capture = Capture(device: device, completion: completion)
        // Room for two minutes, so the array rarely has to grow while audio is arriving.
        capture.samples.reserveCapacity(Int(Self.target.sampleRate) * 120)
        lock.lock()
        let previous = current
        current = capture
        lock.unlock()
        queue.async { [self] in
            if let previous { close(previous) }
            if let audio = playbackForTesting {
                play(audio, into: capture)
                DispatchQueue.main.async { completion(nil) }
                return
            }
            do {
                try open(capture)
                startWatchdog(capture)
                DispatchQueue.main.async { completion(nil) }
            } catch {
                capture.ended = true
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    /// Keeps recording for `tail` seconds (people often let go of the key on their last syllable), or
    /// until `isDone` says of the end of the recording that it is enough. Then stops and hands back
    /// everything captured. A recording started meanwhile is unaffected.
    func stop(tail: TimeInterval, isDone: (@Sendable ([Float]) -> Bool)? = nil, completion: @escaping ([Float]) -> Void) {
        guard let capture = detach() else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let finish = { [self] in
            // Audio is stored on this queue, so everything the microphone has delivered is in.
            // Hand it over before switching the microphone off, which takes a moment.
            lock.lock()
            let out = capture.samples
            capture.samples = []
            lock.unlock()
            DispatchQueue.main.async { completion(out) }
            close(capture)
        }
        guard tail > 0 else { return queue.async(execute: finish) }
        let end = DispatchTime.now() + tail
        func wait() {
            queue.asyncAfter(deadline: min(end, .now() + 0.02)) { [self] in
                lock.lock()
                let recent = Array(capture.samples.suffix(LookAhead.contextSamples))
                lock.unlock()
                if DispatchTime.now() >= end || isDone?(recent) == true { finish() } else { wait() }
            }
        }
        wait()
    }

    /// Stops right away and hands back what was captured so far.
    @discardableResult
    func cancel() -> [Float] {
        guard let capture = detach() else { return [] }
        queue.async { [self] in close(capture) }
        lock.lock(); defer { lock.unlock() }
        let out = capture.samples
        capture.samples = []
        return out
    }

    private func detach() -> Capture? {
        lock.lock(); defer { lock.unlock() }
        let capture = current
        current = nil
        return capture
    }

    // MARK: - The input unit (recorder queue only)

    private func open(_ capture: Capture) throws {
        guard let device = capture.device() ?? AudioDevices.defaultInputID() else { throw RecorderError.noMicrophone }
        if let input = takeReady(for: device) {
            do {
                try run(input, for: capture)
                // It normally gives audio at once. If it doesn't, don't wait long to build a new one.
                capture.unprovenReadyUnit = true
                capture.patienceTicks = 3
                return
            } catch {
                NSLog("WhisperMax: the microphone set up ahead of time did not start (\(error)), setting it up again")
                input.shutDown()
                stopKeepingReady()
            }
        }
        try run(InputUnit(device: device), for: capture)
        // Bluetooth, Continuity and other outside microphones can take a few seconds to wake up.
        capture.patienceTicks = AudioDevices.isBuiltIn(device) ? 6 : 12
    }

    /// Starts `input` and sends its audio to `capture`.
    private func run(_ input: InputUnit, for capture: Capture) throws {
        lock.lock()
        let stalled = stalledStarts > 0
        if stalled { stalledStarts -= 1 }
        lock.unlock()
        if !stalled {
            input.deliver = { [weak self, weak capture, weak input] pcm, time in
                // Called on the audio thread: hand the audio over and return at once.
                self?.queue.async {
                    guard let self, let capture, let input, capture.input === input else { return }
                    self.process(pcm, recordedAt: time, converter: input.converter, into: capture)
                }
            }
        }
        try input.start()
        capture.input = input
        capture.quietTicks = 0
    }

    /// Stops the microphone for this recording, for good.
    private func close(_ capture: Capture) {
        capture.ended = true
        capture.watchdog?.cancel()
        capture.watchdog = nil
        shutDownInput(of: capture)
        // A moment later, so it doesn't compete with transcribing what was just said, but soon enough
        // for people who press the key again right away.
        refreshReady(after: 0.3)
    }

    // MARK: - Keeping the next unit ready (recorder queue only, except the first two)

    /// Sets up the microphone for the next recording ahead of time, now and after every recording,
    /// and again when the audio devices change. Only the built-in microphone: others can come and go,
    /// or change format. Call it only once the microphone permission is granted, because setting up
    /// a unit would otherwise make macOS ask for it. Call it again when `device` would answer
    /// differently, or with nil to stop.
    func keepReady(device: (() -> AudioDeviceID?)?) {
        queue.async { [self] in
            readyDevice = device
            if device == nil { dropReady() } else { listenForDeviceChanges() }
            refreshReady(after: 0)
        }
    }

    /// Throws away what was set up ahead and sets it up again, for example after the Mac slept.
    func renewReady() {
        queue.async { [self] in
            dropReady()
            refreshReady(after: 1)
        }
    }

    private func refreshReady(after delay: TimeInterval) {
        guard readyDevice != nil else { return }
        readyRequest += 1
        let request = readyRequest
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            // Only the latest request counts, and never while recording: the end of that asks again.
            guard let self, request == self.readyRequest, let pick = self.readyDevice, !self.isCapturing else { return }
            guard let device = pick() ?? AudioDevices.defaultInputID(), AudioDevices.isBuiltIn(device) else {
                self.dropReady()
                return
            }
            if let ready = self.ready, ready.fits(device) { return }
            self.dropReady()
            do {
                let input = try InputUnit(device: device)
                try input.prepare()
                self.ready = input
            } catch {
                NSLog("WhisperMax: could not set up the microphone ahead of time: \(error)")
            }
        }
    }

    private var isCapturing: Bool {
        lock.lock(); defer { lock.unlock() }
        return current != nil
    }

    /// The unit set up ahead of time, if it is for `device` and the device has not changed since.
    private func takeReady(for device: AudioDeviceID) -> InputUnit? {
        guard let input = ready else { return nil }
        ready = nil
        if input.fits(device) { return input }
        queue.async { input.shutDown() }  // after the recording has started
        return nil
    }

    private func dropReady() {
        ready?.shutDown()
        ready = nil
    }

    /// A unit set up ahead of time let us down. Do it the slower way until the app is restarted.
    private func stopKeepingReady() {
        readyDevice = nil
        dropReady()
    }

    private func listenForDeviceChanges() {
        guard !listening else { return }
        listening = true
        AudioDevices.onChange(queue: queue) { [weak self] audioSystemRestarted in
            if audioSystemRestarted { self?.dropReady() }
            self?.refreshReady(after: 1)
        }
    }

    private func shutDownInput(of capture: Capture) {
        guard let input = capture.input else { return }
        capture.input = nil
        input.shutDown()
    }

    private func startWatchdog(_ capture: Capture) {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(30))
        timer.setEventHandler { [weak self, weak capture] in
            guard let self, let capture, !capture.ended else { return }
            self.checkAudioIsArriving(capture)
        }
        capture.watchdog = timer
        timer.resume()
    }

    private func checkAudioIsArriving(_ capture: Capture) {
        lock.lock()
        let chunks = capture.chunks
        lock.unlock()
        if chunks != capture.seenChunks {
            capture.seenChunks = chunks
            capture.quietTicks = 0
            if capture.unprovenReadyUnit {
                capture.unprovenReadyUnit = false
                capture.patienceTicks = 6
            }
            return
        }
        capture.quietTicks += 1
        guard capture.quietTicks >= capture.patienceTicks else { return }
        guard capture.restarts < 3 else {
            NSLog("WhisperMax: the microphone gave no audio after \(capture.restarts) restarts, giving up")
            close(capture)
            let completion = capture.completion
            DispatchQueue.main.async { completion(RecorderError.noAudio) }
            return
        }
        capture.restarts += 1
        if capture.unprovenReadyUnit {
            capture.unprovenReadyUnit = false
            stopKeepingReady()
        }
        NSLog("WhisperMax: no audio from the microphone, restarting it (try \(capture.restarts))")
        shutDownInput(of: capture)
        capture.quietTicks = 0
        do {
            try open(capture)
        } catch {
            NSLog("WhisperMax: could not restart the microphone: \(error)")
        }
    }

    /// Converts one piece of microphone audio to 16 kHz mono and stores it.
    private func process(_ pcm: AVAudioPCMBuffer, recordedAt time: UInt64, converter: AVAudioConverter, into capture: Capture) {
        let ratio = Self.target.sampleRate / pcm.format.sampleRate
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.target, frameCapacity: capacity) else { return }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return pcm
        }
        guard error == nil, let data = out.floatChannelData?[0], out.frameLength > 0 else { return }
        store(UnsafeBufferPointer(start: data, count: Int(out.frameLength)), recordedAt: time, into: capture)
    }

    /// Plays `audio` into `capture` as if a microphone delivered it, 20 ms at a time, then silence.
    private func play(_ audio: [Float], into capture: Capture) {
        let started = DispatchTime.now().uptimeNanoseconds
        var position = 0
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.02, repeating: 0.02, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self, weak capture] in
            guard let self, let capture, !capture.ended else { return }
            let due = Int(Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9 * Self.target.sampleRate)
            guard due > position else { return }
            var chunk = [Float](repeating: 0, count: due - position)
            if position < audio.count {
                let n = min(audio.count, due) - position
                chunk.replaceSubrange(0..<n, with: audio[position..<(position + n)])
            }
            position = due
            chunk.withUnsafeBufferPointer { self.store($0, recordedAt: mach_absolute_time(), into: capture) }
        }
        capture.watchdog = timer  // stopped along with the recording
        timer.resume()
    }

    /// Adds audio that arrived to the recording, and passes its loudness on to the waveform.
    private func store(_ chunk: UnsafeBufferPointer<Float>, recordedAt time: UInt64, into capture: Capture) {
        lock.lock()
        capture.samples.append(contentsOf: chunk)
        capture.chunks += 1
        if capture.firstSampleTime == 0 { capture.firstSampleTime = time }
        lock.unlock()

        // One loudness value for the waveform every 25 ms.
        for s in chunk { capture.levelSum += s * s }
        capture.levelCount += chunk.count
        guard capture.levelCount >= 400 else { return }
        let rms = (capture.levelSum / Float(capture.levelCount)).squareRoot()
        capture.levelSum = 0
        capture.levelCount = 0
        // Map roughly -55 dB...-10 dB to 0...1.
        let db = 20 * log10(max(rms, 1e-6))
        let level = min(1, max(0, (db + 55) / 45))
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    enum RecorderError: LocalizedError {
        case noMicrophone
        case noAudio
        case setup(String, OSStatus)

        var errorDescription: String? {
            switch self {
            case .noMicrophone: return "No microphone is available."
            case .noAudio: return "The microphone is not sending any audio."
            case .setup(let step, let status): return "Could not \(step) (error \(status))."
            }
        }
    }
}

/// A HAL input unit reading from one audio device.
private final class InputUnit {
    let unit: AudioUnit
    let device: AudioDeviceID
    private var isPrepared = false
    private var isShutDown = false
    /// What the unit hands over: the device's own sample rate, as floats, one buffer per channel.
    let format: AVAudioFormat
    let converter: AVAudioConverter
    /// Called on the audio thread with each piece of audio and the host time of its first sample.
    var deliver: ((AVAudioPCMBuffer, UInt64) -> Void)?

    init(device: AudioDeviceID) throws {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                                    componentSubType: kAudioUnitSubType_HALOutput,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple,
                                                    componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else { throw AudioRecorder.RecorderError.noMicrophone }
        var instance: AudioUnit?
        try Self.check(AudioComponentInstanceNew(component, &instance), "create the audio input")
        guard let unit = instance else { throw AudioRecorder.RecorderError.noMicrophone }
        do {
            // Take audio in from the device (element 1), send none out to it (element 0).
            var on: UInt32 = 1
            var off: UInt32 = 0
            let flagSize = UInt32(MemoryLayout<UInt32>.size)
            try Self.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &on, flagSize), "turn on audio input")
            try Self.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &off, flagSize), "turn off audio output")
            var id = device
            try Self.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                                &id, UInt32(MemoryLayout<AudioDeviceID>.size)), "select the microphone")

            var hardware = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try Self.check(AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &hardware, &size), "read the microphone's format")
            guard hardware.mSampleRate > 0, hardware.mChannelsPerFrame > 0 else { throw AudioRecorder.RecorderError.noMicrophone }
            // The unit converts samples to floats and picks channels, but it can't change the sample
            // rate, so ask for the device's own rate. Devices with many channels give their first two.
            let channels = min(hardware.mChannelsPerFrame, 2)
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: hardware.mSampleRate,
                                             channels: channels, interleaved: false),
                  let converter = AVAudioConverter(from: format, to: AudioRecorder.target) else {
                throw AudioRecorder.RecorderError.noMicrophone
            }
            converter.downmix = true
            try Self.check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1,
                                                format.streamDescription, size), "set the recording format")
            if hardware.mChannelsPerFrame > channels {
                var map: [Int32] = (0..<Int32(channels)).map { $0 }
                AudioUnitSetProperty(unit, kAudioOutputUnitProperty_ChannelMap, kAudioUnitScope_Output, 1,
                                     &map, UInt32(MemoryLayout<Int32>.size * map.count))
            }
            // Devices set to a large buffer hand over more audio at a time than the default allows.
            var maxFrames: UInt32 = 8192
            AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames, flagSize)
            self.unit = unit
            self.device = device
            self.format = format
            self.converter = converter
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
    }

    /// Everything short of turning the microphone on.
    func prepare() throws {
        guard !isPrepared else { return }
        var callback = AURenderCallbackStruct(inputProc: inputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try Self.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                            &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "listen to the microphone")
        try Self.check(AudioUnitInitialize(unit), "prepare the microphone")
        isPrepared = true
    }

    /// Whether this unit can still record from `device`: same device, still there, same sample rate.
    func fits(_ device: AudioDeviceID) -> Bool {
        device == self.device && AudioDevices.isAlive(device) && AudioDevices.sampleRate(device) == format.sampleRate
    }

    func start() throws {
        try prepare()
        try Self.check(AudioOutputUnitStart(unit), "start the microphone")
    }

    /// Stops the microphone and frees the unit. Stopping waits for the audio thread to leave the
    /// callback, so nothing touches this object afterwards.
    func shutDown() {
        guard !isShutDown else { return }
        isShutDown = true
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    deinit { shutDown() }

    private static func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw AudioRecorder.RecorderError.setup(step, status) }
    }
}

/// Runs on the audio thread whenever the device has new input: pull it out of the unit and pass it on.
private let inputCallback: AURenderCallback = { refCon, flags, timeStamp, _, frames, _ in
    let input = Unmanaged<InputUnit>.fromOpaque(refCon).takeUnretainedValue()
    guard let pcm = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: frames) else { return noErr }
    pcm.frameLength = frames
    let status = AudioUnitRender(input.unit, flags, timeStamp, 1, frames, pcm.mutableAudioBufferList)
    if status == noErr { input.deliver?(pcm, timeStamp.pointee.mHostTime) }
    return status
}

extension AudioRecorder {
    /// Reads any audio file into 16 kHz mono floats using the same converter path as live capture.
    static func loadFile(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else { return [] }
        try file.read(into: pcm)
        guard let converter = AVAudioConverter(from: format, to: target) else { return [] }
        converter.downmix = true
        let capacity = AVAudioFrameCount(Double(pcm.frameLength) * target.sampleRate / format.sampleRate) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return [] }
        var supplied = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if supplied { status.pointee = .endOfStream; return nil }
            supplied = true
            status.pointee = .haveData
            return pcm
        }
        if let error { throw error }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }
}
