import Foundation

/// Transcribes ahead of the release: when the user pauses, everything said so far is transcribed
/// right away. If the key is let go before anything more is said, that text is already the whole
/// dictation and nobody has to wait for it. Pure state; the controller runs the passes.
///
/// `recent` is always the last `contextSamples` of the recording (or all of a shorter one), and
/// `total` how many samples the recording has.
public struct LookAhead: Equatable, Sendable {
    /// A gap this long is worth a pass. Gaps inside words are shorter.
    public static let pauseSeconds = 0.12
    /// While the pause goes on, look again this often. Each of these passes stands in for a
    /// keep-warm pass.
    public static let refreshSeconds = 1.0
    /// How much of the end of a recording to judge the pause by.
    public static let contextSamples = 10 * AudioAnalysis.sampleRate

    /// The samples the newest pass transcribed.
    public private(set) var covered: Range<Int>?
    /// The loudest moment of the pause that pass was started in; nil if the user was still talking.
    private var pauseLevel: Float?

    public init() {}

    /// Whether a recording ends in at least `seconds` of quiet. Words have gaps of their own: 0.12 s still
    /// falls inside "October", "fifty-two" and "actually".
    public static func endsQuiet(_ recent: [Float], for seconds: Double) -> Bool {
        Double(AudioAnalysis.quietTail(recent)) >= seconds * Double(AudioAnalysis.sampleRate)
    }

    /// Whether the newest pass still holds everything said since `committed`.
    public func isCurrent(committed: Int, recent: [Float], total: Int) -> Bool {
        guard let covered, covered.lowerBound == committed, covered.upperBound >= total - AudioAnalysis.quietTail(recent) else { return false }
        guard let pauseLevel, covered.upperBound < total else { return true }
        // Someone trailing off can be quieter than speech usually is, but not as quiet as the pause
        // itself. When in doubt it is transcribed again: a moment slower, but no word is lost.
        let since = recent.suffix(min(total - covered.upperBound, recent.count))
        return AudioAnalysis.frameRMS(Array(since)).allSatisfy { $0 <= max(0.0008, pauseLevel * 2) }
    }

    /// Whether to start a pass over everything after `committed` now.
    public func isDue(committed: Int, recent: [Float], total: Int) -> Bool {
        let rate = Double(AudioAnalysis.sampleRate)
        guard total > committed, Double(AudioAnalysis.quietTail(recent)) >= Self.pauseSeconds * rate else { return false }
        guard let covered, isCurrent(committed: committed, recent: recent, total: total) else { return true }
        return Double(total - covered.upperBound) >= Self.refreshSeconds * rate
    }

    /// A pass over `committed..<total` has started.
    public mutating func started(committed: Int, recent: [Float], total: Int) {
        covered = committed..<total
        let quiet = AudioAnalysis.quietTail(recent)
        let isPause = Double(quiet) >= Self.pauseSeconds * Double(AudioAnalysis.sampleRate)
        pauseLevel = isPause ? AudioAnalysis.frameRMS(Array(recent.suffix(quiet))).max() : nil
    }
}

extension AudioAnalysis {
    /// How many samples at the end of a recording hold no speech. Quiet is judged against the
    /// recording's own noise floor, but always far below its loud parts, so that whispering or a
    /// distant microphone can't pass for silence.
    public static func quietTail(_ samples: [Float]) -> Int {
        let frame = 480
        // Whole frames counted from the end, so the newest audio is always in a full frame.
        let rms = frameRMS(Array(samples.suffix(samples.count / frame * frame)), frameLength: frame)
        guard rms.count >= 10 else { return 0 }
        let sorted = rms.sorted()
        let quiet = min(max(0.002, sorted[sorted.count / 10] * 2.5), sorted[sorted.count * 19 / 20] * 0.15, 0.015)
        return rms.reversed().prefix { $0 <= quiet }.count * frame
    }
}
