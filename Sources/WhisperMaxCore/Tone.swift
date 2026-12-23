import Foundation

/// A short tone that slides from one pitch to another, as the contents of a WAV file.
public enum Tone {
    public static func wav(from start: Double, to end: Double, seconds: Double, peak: Double = 0.36, rate: Int = 48_000) -> Data {
        let count = Int(seconds * Double(rate)), tail = rate / 25
        var samples = [Int16](), phase = 0.0
        samples.reserveCapacity(count + tail)
        for i in 0..<count {
            let done = Double(i) / Double(count), time = Double(i) / Double(rate)
            phase += 2 * .pi * start * pow(end / start, done) / Double(rate)
            // In over 3 ms, then dying away, and down to nothing at the end so it does not click.
            let loudness = min(1, time / 0.003) * exp(-2.2 * done) * min(1, (1 - done) / 0.15)
            samples.append(Int16(sin(phase) * loudness * peak * 32_767))
        }
        samples += [Int16](repeating: 0, count: tail)

        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = samples.count * 2
        data.append(contentsOf: "RIFF".utf8); add(UInt32(36 + bytes)); data.append(contentsOf: "WAVEfmt ".utf8)
        add(UInt32(16)); add(UInt16(1)); add(UInt16(1)); add(UInt32(rate)); add(UInt32(rate * 2)); add(UInt16(2)); add(UInt16(16))
        data.append(contentsOf: "data".utf8); add(UInt32(bytes))
        samples.forEach { add($0) }
        return data
    }
}
