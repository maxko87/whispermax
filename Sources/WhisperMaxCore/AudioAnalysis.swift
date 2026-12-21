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
