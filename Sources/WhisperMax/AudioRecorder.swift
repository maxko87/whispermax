import AVFoundation
import CoreAudio
import Foundation

/// Captures microphone audio as 16 kHz mono floats, the format Whisper expects.
final class AudioRecorder {
    static let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    /// Called on the main thread with a 0...1 loudness value, about 40 times a second.
    var onLevel: ((Float) -> Void)?

    private let queue = DispatchQueue(label: "WhisperMax.audio", qos: .userInteractive)
    private var engine: AVAudioEngine?
    private let lock = NSLock()
    private var buffer: [Float] = []
    private var generation = 0

    var sampleCount: Int {
        lock.lock(); defer { lock.unlock() }
        return buffer.count
    }

    /// Copy of the audio captured so far, starting at `index`.
    func samples(from index: Int, to end: Int? = nil) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let stop = min(end ?? buffer.count, buffer.count)
        guard index < stop else { return [] }
        return Array(buffer[index..<stop])
    }

    func start(deviceID: AudioDeviceID?, completion: @escaping (Error?) -> Void) {
        queue.async { [self] in
            teardown()
            lock.lock(); buffer.removeAll(keepingCapacity: true); generation += 1; lock.unlock()
            let gen = generation
            let engine = AVAudioEngine()
            let input = engine.inputNode
            if let deviceID, let unit = input.audioUnit {
                var id = deviceID
                let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                                  &id, UInt32(MemoryLayout<AudioDeviceID>.size))
                if status != noErr { NSLog("WhisperMax: could not select input device \(deviceID): \(status)") }
            }
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                DispatchQueue.main.async { completion(RecorderError.noMicrophone) }
                return
            }
            let state = TapState()
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] pcm, _ in
                self?.process(pcm, state: state, generation: gen)
            }
            do {
                engine.prepare()
                try engine.start()
                self.engine = engine
                DispatchQueue.main.async { completion(nil) }
            } catch {
                input.removeTap(onBus: 0)
                DispatchQueue.main.async { completion(error) }
            }
        }
    }

    /// Keeps recording for `tail` seconds (people often let go of the key on their last syllable),
    /// then stops and hands back everything captured.
    func stop(tail: TimeInterval, completion: @escaping ([Float]) -> Void) {
        queue.asyncAfter(deadline: .now() + tail) { [self] in
            teardown()
            lock.lock()
            let out = buffer
            buffer.removeAll()
            lock.unlock()
            DispatchQueue.main.async { completion(out) }
        }
    }

    func cancel() {
        queue.async { [self] in
            teardown()
            lock.lock(); buffer.removeAll(); lock.unlock()
        }
    }

    private func teardown() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    /// Per-recording converter, owned by the audio thread.
    private final class TapState {
        var converter: AVAudioConverter?
    }

    private func process(_ pcm: AVAudioPCMBuffer, state: TapState, generation gen: Int) {
        if state.converter == nil || state.converter?.inputFormat != pcm.format {
            state.converter = AVAudioConverter(from: pcm.format, to: Self.target)
            state.converter?.downmix = true
        }
        guard let converter = state.converter else { return }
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
        var sum: Float = 0
        for s in chunk { sum += s * s }
        let rms = (sum / Float(chunk.count)).squareRoot()

        lock.lock()
        if gen == generation { buffer.append(contentsOf: chunk) }
        lock.unlock()

        // Map roughly -55 dB...-10 dB to 0...1 for the waveform.
        let db = 20 * log10(max(rms, 1e-6))
        let level = min(1, max(0, (db + 55) / 45))
        DispatchQueue.main.async { [weak self] in self?.onLevel?(level) }
    }

    enum RecorderError: LocalizedError {
        case noMicrophone
        var errorDescription: String? { "No microphone is available." }
    }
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
