import Foundation

public enum AudioAnalysis {
    public static let sampleRate = 16_000

    /// Root mean square of each 30 ms frame of 16 kHz mono audio.
    public static func frameRMS(_ samples: [Float], frameLength: Int = 480) -> [Float] {
        guard !samples.isEmpty else { return [] }
        var out: [Float] = []
        out.reserveCapacity(samples.count / frameLength + 1)
        var i = 0
        while i < samples.count {
            let end = min(i + frameLength, samples.count)
            var sum: Float = 0
            for j in i..<end { sum += samples[j] * samples[j] }
            out.append((sum / Float(end - i)).squareRoot())
            i = end
        }
        return out
    }

    public struct Summary: Sendable {
        public let duration: Double
        public let peakRMS: Float
        /// Rough amount of audio that sounds like speech rather than room noise.
        public let speechSeconds: Double
    }

    public static func summarize(_ samples: [Float]) -> Summary {
        let rms = frameRMS(samples)
        let duration = Double(samples.count) / Double(sampleRate)
        guard !rms.isEmpty else { return Summary(duration: 0, peakRMS: 0, speechSeconds: 0) }
        let sorted = rms.sorted()
        let noiseFloor = sorted[sorted.count / 10]
        let threshold = max(0.006, noiseFloor * 2.5)
        let speechFrames = rms.filter { $0 > threshold }.count
        return Summary(duration: duration, peakRMS: sorted.last ?? 0, speechSeconds: Double(speechFrames) * 0.03)
    }

    /// Whether a clip is worth sending to the model at all.
    public static func hasSpeech(_ summary: Summary) -> Bool {
        summary.duration >= 0.25 && summary.peakRMS >= 0.004 && summary.speechSeconds >= 0.09
    }

    /// Finds a quiet point near the end of `samples` (searching backwards up to `searchSeconds`)
    /// so long recordings can be split between words. Returns the sample index to cut at.
    public static func quietCutPoint(_ samples: [Float], searchSeconds: Double = 8) -> Int? {
        let frame = 480
        let rms = frameRMS(samples, frameLength: frame)
        guard rms.count > 20 else { return nil }
        let searchFrames = min(rms.count - 1, Int(searchSeconds / 0.03))
        // "Quiet" is relative to the room's noise floor (the quietest 5% of frames), capped so
        // that a recording that is mostly loud speech can't make speech itself look quiet.
        let sorted = rms.sorted()
        let quiet = max(0.004, min(sorted[sorted.count / 20] * 2.5, 0.015))
        // Look for at least ~240 ms of quiet, preferring the latest such gap.
        let need = 8
        var run = 0
        var idx = rms.count - 1
        while idx >= rms.count - searchFrames {
            if rms[idx] <= quiet { run += 1 } else { run = 0 }
            if run >= need { return (idx + need / 2) * frame }
            idx -= 1
        }
        return nil
    }
}

extension AudioAnalysis {
    /// True when the last `seconds` of a recording hold no speech, judged against the recording's
    /// own noise floor. People often stop talking a moment before they let go of the key; then the
    /// extra audio recorded after release can't add anything and need not be waited for.
    public static func endsQuietly(_ samples: [Float], seconds: Double = 0.3) -> Bool {
        let rms = frameRMS(samples)
        let tailFrames = Int(seconds / 0.03)
        guard rms.count > tailFrames * 2 else { return false }
        let noiseFloor = rms.sorted()[rms.count / 10]
        let threshold = max(0.006, noiseFloor * 2.5)
        return rms.suffix(tailFrames).allSatisfy { $0 <= threshold }
    }
}

extension AudioAnalysis {
    /// Why a finished recording had nothing in it to type.
    public enum EmptyReason: Equatable, Sendable {
        /// A press too short to mean anything, most likely a slip of the finger. Not worth a message.
        case slip
        /// The microphone sent little or no audio, or only digital silence.
        case microphone
        /// The microphone worked, but there was no speech to hear.
        case noSpeech
    }

    /// Explains a recording without speech. `heldSeconds` is how long the recording ran, from the
    /// key press to the release; a working microphone captures nearly all of that.
    public static func emptyReason(_ summary: Summary, heldSeconds: Double) -> EmptyReason {
        guard heldSeconds >= 0.7 else { return .slip }
        // Even a silent room has some noise; a level of exactly nothing means no real signal.
        if summary.duration < heldSeconds / 2 || summary.peakRMS < 0.00005 { return .microphone }
        return .noSpeech
    }
}

/// When to cut a recording that is still going, so finished stretches are transcribed while the
/// user keeps talking and letting go only waits for the last one.
public struct PiecePolicy: Equatable, Sendable {
    /// Start looking for a cut once this much untranscribed audio has built up.
    public var waitSeconds: Double
    /// Never cut a piece shorter than this.
    public var minPieceSeconds: Double
    /// Cut here even without a pause (Whisper hears at most 30 seconds at a time).
    public var forceSeconds: Double

    public init(waitSeconds: Double, minPieceSeconds: Double, forceSeconds: Double) {
        self.waitSeconds = waitSeconds
        self.minPieceSeconds = minPieceSeconds
        self.forceSeconds = forceSeconds
    }

    /// Only long dictations are split, at a pause after 20 seconds.
    public static let longOnly = PiecePolicy(waitSeconds: 20, minPieceSeconds: 8, forceSeconds: 28)
    /// Split at the first pause after a few seconds, so only the last phrase is left at release.
    public static let eager = PiecePolicy(waitSeconds: 5, minPieceSeconds: 3, forceSeconds: 28)

    /// Where to cut `pending` (the audio not yet sent for transcription, oldest first), or nil to wait.
    public func cut(_ pending: [Float]) -> Int? {
        let rate = Double(AudioAnalysis.sampleRate)
        let seconds = Double(pending.count) / rate
        guard seconds >= waitSeconds else { return nil }
        var cut = AudioAnalysis.quietCutPoint(pending, searchSeconds: seconds - minPieceSeconds)
        if cut == nil, seconds >= forceSeconds { cut = pending.count }
        guard let cut, cut > Int(rate) else { return nil }
        return cut
    }
}

public enum VersionCompare {
    /// True when `remote` is a newer dotted version than `local` ("1.10" > "1.9").
    public static func isNewer(_ remote: String, than local: String) -> Bool {
        let r = remote.split(separator: ".").map { Int($0) ?? 0 }
        let l = local.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0
            let b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }
}
