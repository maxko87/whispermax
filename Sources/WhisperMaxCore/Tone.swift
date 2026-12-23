import Foundation

/// A short tick, as the contents of a WAV file.
public enum Tone {
    /// Shaped like "Tink", the Mac's own tick: in over 1.5 ms, steady for 15 ms, then gone in about 20 ms.
    /// `stretch` makes all of that longer, as playing it slower would.
    public static func tick(pitch: Double, stretch: Double, peak: Double, rate: Int = 48_000) -> Data {
        let count = Int(0.05 * stretch * Double(rate)), tail = rate / 25
        var samples = [Int16]()
        samples.reserveCapacity(count + tail)
        for i in 0..<count {
            let time = Double(i) / Double(rate) / stretch * 1000
            let loudness = min(1, time / 1.5) * (time < 15 ? 1 - 0.26 * time / 15 : 0.74 * exp(-(time - 15) / 4.6))
            samples.append(Int16(sin(2 * .pi * pitch * Double(i) / Double(rate)) * loudness * peak * 32_767))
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
