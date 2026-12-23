import Foundation

/// Cuts text into the numbered pieces a language model reads, and puts pieces back together. The model's
/// list has every piece in the order it was learned, so the pair that makes the earliest piece joins first.
public struct TextPieces: Sendable {
    private let bytes: [UInt8]
    private let starts: [Int32]
    private let numbers: [UInt64: Int32]

    /// The list as a file: for each piece one byte with its length, then the piece itself.
    public init(_ file: Data) {
        var bytes: [UInt8] = [], starts: [Int32] = [0], numbers: [UInt64: Int32] = [:]
        bytes.reserveCapacity(file.count); starts.reserveCapacity(160_000); numbers.reserveCapacity(160_000)
        file.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            var at = 0
            while at < raw.count {
                let end = at + 1 + Int(raw[at])
                guard end <= raw.count else { return }
                numbers[Self.name(raw[(at + 1)..<end])] = Int32(starts.count - 1)
                bytes.append(contentsOf: raw[(at + 1)..<end])
                starts.append(Int32(bytes.count))
                at = end
            }
        }
        (self.bytes, self.starts, self.numbers) = (bytes, starts, numbers)
    }

    public var count: Int { starts.count - 1 }

    public func numbers(for text: String) -> [Int32] {
        let text = text.precomposedStringWithCanonicalMapping as NSString
        var out: [Int32] = []
        for match in Self.chunks.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            out += join(Array(text.substring(with: match.range).utf8))
        }
        return out
    }

    public func text(of numbers: [Int32]) -> String {
        var out: [UInt8] = []
        for n in numbers where n >= 0 && Int(n) < count { out += bytes[Int(starts[Int(n)])..<Int(starts[Int(n) + 1])] }
        return String(decoding: out, as: UTF8.self)
    }

    private func join(_ word: [UInt8]) -> [Int32] {
        if let whole = numbers[Self.name(word[...])] { return [whole] }
        var cuts = Array(0...word.count)
        while cuts.count > 2 {
            var best: (number: Int32, at: Int)?
            for i in 0..<(cuts.count - 2) {
                if let n = numbers[Self.name(word[cuts[i]..<cuts[i + 2]])], n < best?.number ?? .max { best = (n, i) }
            }
            guard let best else { break }
            cuts.remove(at: best.at + 1)
        }
        return zip(cuts, cuts.dropFirst()).compactMap { numbers[Self.name(word[$0..<$1])] }
    }

    private static func name<Bytes: Sequence>(_ piece: Bytes) -> UInt64 where Bytes.Element == UInt8 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in piece { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return h ^ (h >> 31)
    }

    /// Words with the space before them, single digits, runs of marks, and line breaks.
    private static let chunks = try! NSRegularExpression(
        pattern: #"(?i:'s|'t|'re|'ve|'m|'ll|'d)|[^\r\n\p{L}\p{N}]?\p{L}+|\p{N}| ?[^\s\p{L}\p{N}]+[\r\n]*|\s*[\r\n]+|\s+(?!\S)|\s+"#)
}
