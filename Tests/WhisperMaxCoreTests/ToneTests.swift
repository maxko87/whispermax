import XCTest
@testable import WhisperMaxCore

final class ToneTests: XCTestCase {
    func testThePitchFalls() {
        let data = Tone.wav(from: 620, to: 400, seconds: 0.09)
        let samples = stride(from: 44, to: data.count, by: 2).map { Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0 + 1]) << 8) }
        /// Times the wave crosses zero on the way up, per second.
        func pitch(_ part: ArraySlice<Int16>) -> Double {
            Double(zip(part, part.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count) / (Double(part.count) / 48_000)
        }
        XCTAssertEqual(pitch(samples[0..<1440]), 575, accuracy: 60)
        XCTAssertEqual(pitch(samples[2600..<4040]), 440, accuracy: 60)
        XCTAssertLessThan(samples.map { abs(Int($0)) }.max()!, 12_000)
        XCTAssertEqual(samples.last, 0)
    }
}
