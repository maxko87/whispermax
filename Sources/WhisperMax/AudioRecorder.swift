import AudioToolbox
import AVFoundation
import CoreAudio
import Foundation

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
        var restarts = 0
        var ended = false
        var levelSum: Float = 0
        var levelCount = 0

        init(device: @escaping () -> AudioDeviceID?, completion: @escaping (Error?) -> Void) {
            self.device = device
            self.completion = completion
        }
    }

    var sampleCount: Int {
        lock.lock(); defer { lock.unlock() }
        return current?.samples.count ?? 0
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

    /// Keeps recording for `tail` seconds (people often let go of the key on their last syllable),
    /// then stops and hands back everything captured. A recording started meanwhile is unaffected.
    func stop(tail: TimeInterval, completion: @escaping ([Float]) -> Void) {
        guard let capture = detach() else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        let finish = { [self] in
            // Once the unit has stopped no more audio arrives, and whatever it delivered just before
            // is already waiting on this queue. Collect the samples behind it.
            capture.watchdog?.cancel()
            capture.watchdog = nil
            if let unit = capture.input?.unit { AudioOutputUnitStop(unit) }
            queue.async { [self] in
                close(capture)
                lock.lock()
                let out = capture.samples
                capture.samples = []
                lock.unlock()
                DispatchQueue.main.async { completion(out) }
            }
        }
        if tail > 0 {
            queue.asyncAfter(deadline: .now() + tail, execute: finish)
        } else {
            queue.async(execute: finish)
        }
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
        let input = try InputUnit(device: device)
        lock.lock()
        let stalled = stalledStarts > 0
        if stalled { stalledStarts -= 1 }
        lock.unlock()
        if !stalled {
            input.deliver = { [weak self, weak capture, weak input] pcm in
                // Called on the audio thread: hand the audio over and return at once.
                self?.queue.async {
                    guard let self, let capture, let input, capture.input === input else { return }
                    self.process(pcm, converter: input.converter, into: capture)
                }
            }
        }
        try input.start()
        capture.input = input
        capture.quietTicks = 0
        // Bluetooth, Continuity and other outside microphones can take a few seconds to wake up.
        let builtIn = AudioDevices.inputDevices().first { $0.id == device }?.isBuiltIn ?? false
        capture.patienceTicks = builtIn ? 6 : 12
    }

    /// Stops the microphone for this recording, for good.
    private func close(_ capture: Capture) {
        capture.ended = true
        capture.watchdog?.cancel()
        capture.watchdog = nil
        shutDownInput(of: capture)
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
    private func process(_ pcm: AVAudioPCMBuffer, converter: AVAudioConverter, into capture: Capture) {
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
        let chunk = UnsafeBufferPointer(start: data, count: Int(out.frameLength))

        lock.lock()
        capture.samples.append(contentsOf: chunk)
        capture.chunks += 1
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
    private var isShutDown = false
    /// What the unit hands over: the device's own sample rate, as floats, one buffer per channel.
    let format: AVAudioFormat
    let converter: AVAudioConverter
    /// Called on the audio thread with each piece of audio.
    var deliver: ((AVAudioPCMBuffer) -> Void)?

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
            self.format = format
            self.converter = converter
        } catch {
            AudioComponentInstanceDispose(unit)
            throw error
        }
    }

    func start() throws {
        var callback = AURenderCallbackStruct(inputProc: inputCallback, inputProcRefCon: Unmanaged.passUnretained(self).toOpaque())
        try Self.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0,
                                            &callback, UInt32(MemoryLayout<AURenderCallbackStruct>.size)), "listen to the microphone")
        try Self.check(AudioUnitInitialize(unit), "prepare the microphone")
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
    if status == noErr { input.deliver?(pcm) }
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
