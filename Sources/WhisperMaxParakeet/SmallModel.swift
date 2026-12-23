// 16-bit numbers do not exist on Intel Macs, which WhisperMax does not run on, but Xcode compiles this for both.
#if arch(arm64)
import CoreML
import Foundation
import WhisperMaxCore

/// A small language model on this Mac that reads what was dictated once and writes a short answer. It keeps
/// what it has read, so each further word costs only a few milliseconds.
@available(macOS 15, *)
public final class SmallModel: @unchecked Sendable {
    private let read: MLModel, write: MLModel
    private let pieces: TextPieces
    private let chunk: Int, room: Int, shape: [Int]
    private let start: Int32 = 151_643, end: Int32 = 151_645
    private let lock = NSLock()

    public struct Answer: Sendable {
        public let text: String
        /// How likely the model thought its whole answer was, and that nothing needed changing (logarithms).
        public let sure: Float, fine: Float
    }

    public init(model: URL, pieces: Data, units: MLComputeUnits = .cpuAndGPU) throws {
        func part(_ name: String) throws -> MLModel {
            let how = MLModelConfiguration()
            how.computeUnits = units
            if #available(macOS 15, *) { how.functionName = name }
            return try MLModel(contentsOf: model, configuration: how)
        }
        read = try part("read"); write = try part("write")
        self.pieces = TextPieces(pieces)
        func size(_ m: MLModel, _ name: String) -> [Int] { m.modelDescription.inputDescriptionsByName[name]?.multiArrayConstraint?.shape.map(\.intValue) ?? [] }
        shape = size(read, "keys"); chunk = size(read, "ids").last ?? 0; room = shape.count == 4 ? shape[2] : 0
        guard shape.count == 4, chunk > 0 else { throw CocoaError(.featureUnsupported) }
    }

    /// The model's answer, or nil when the text is too long for it or `deadline` passed first.
    public func answer(_ prompt: String, most: Int = 80, deadline: Date = .distantFuture) throws -> Answer? {
        let ids = [start] + pieces.numbers(for: prompt)
        guard ids.count + most <= room else { return nil }
        return try lock.withLock {
            let keys = try MLMultiArray(shape: shape.map(NSNumber.init), dataType: .float16), values = try MLMultiArray(shape: shape.map(NSNumber.init), dataType: .float16)
            for memory in [keys, values] { memory.withUnsafeMutableBytes { p, _ in _ = p.initializeMemory(as: UInt8.self, repeating: 0) } }
            var had = 0, scores: [Float] = []
            for from in stride(from: 0, to: ids.count, by: chunk) {
                scores = try step(read, Array(ids[from..<min(ids.count, from + chunk)]), width: chunk, had: had, keys, values)
                had += min(chunk, ids.count - from)
            }
            let ok = pieces.numbers(for: " ok").first.map(Int.init) ?? -1, fine = ok >= 0 ? scores[ok] : 0
            // "ok" is the whole answer when nothing needs changing: no need to read on to the end of it.
            if ok >= 0, scores.indices.max(by: { scores[$0] < scores[$1] }) == ok { return Answer(text: "ok", sure: fine, fine: fine) }
            var out: [Int32] = [], sure: Float = 0
            while out.count < most {
                guard Date() < deadline, !Task.isCancelled else { return nil }
                let next = scores.indices.max { scores[$0] < scores[$1] }!
                sure += scores[next]
                if next == Int(end) || next == Int(start) { break }
                out.append(Int32(next))
                scores = try step(write, [Int32(next)], width: 1, had: had, keys, values)
                had += 1
            }
            return Answer(text: pieces.text(of: out).trimmingCharacters(in: .whitespaces), sure: sure, fine: fine)
        }
    }

    /// Reads some more words, adds them to what was read before, and gives every next piece's likelihood.
    private func step(_ model: MLModel, _ new: [Int32], width: Int, had: Int, _ keys: MLMultiArray, _ values: MLMultiArray) throws -> [Float] {
        let ids = try MLMultiArray(shape: [1, NSNumber(value: width)], dataType: .int32), places = try MLMultiArray(shape: [1, NSNumber(value: width)], dataType: .int32)
        let last = try MLMultiArray(shape: [1], dataType: .int32), mask = try MLMultiArray(shape: [1, 1, NSNumber(value: width), NSNumber(value: room + width)], dataType: .float16)
        ids.withUnsafeMutableBufferPointer(ofType: Int32.self) { p, _ in for i in 0..<width { p[i] = i < new.count ? new[i] : 0 } }
        places.withUnsafeMutableBufferPointer(ofType: Int32.self) { p, _ in for i in 0..<width { p[i] = Int32(min(had + i, 511)) } }
        last.withUnsafeMutableBufferPointer(ofType: Int32.self) { p, _ in p[0] = Int32(new.count - 1) }
        mask.withUnsafeMutableBufferPointer(ofType: Float16.self) { p, _ in
            for r in 0..<width {
                let row = r * (room + width)
                for c in 0..<(room + width) { p[row + c] = c < had || (c >= room && c - room <= min(r, new.count - 1)) ? 0 : -10_000 }
            }
        }
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["ids": ids, "places": places, "last": last, "mask": mask, "keys": keys, "values": values]))
        guard let scores = out.featureValue(for: "scores")?.multiArrayValue, let k = out.featureValue(for: "newKeys")?.multiArrayValue, let v = out.featureValue(for: "newValues")?.multiArrayValue else { throw CocoaError(.featureUnsupported) }
        for (from, to) in [(k, keys), (v, values)] { keep(from, in: to, at: had, count: new.count) }
        return scores.withUnsafeBufferPointer(ofType: Float16.self) { $0.map(Float.init) }
    }

    /// Copies what was just read into the memory, behind what was there.
    private func keep(_ new: MLMultiArray, in memory: MLMultiArray, at place: Int, count: Int) {
        let from = new.strides.map(\.intValue), to = memory.strides.map(\.intValue), wide = shape[3]
        new.withUnsafeBufferPointer(ofType: Float16.self) { source in
            memory.withUnsafeMutableBufferPointer(ofType: Float16.self) { target, _ in
                for layer in 0..<shape[0] { for head in 0..<shape[1] { for i in 0..<count {
                    let a = layer * from[0] + head * from[1] + i * from[2], b = layer * to[0] + head * to[1] + (place + i) * to[2]
                    (target.baseAddress! + b).update(from: source.baseAddress! + a, count: wide)
                } } }
            }
        }
    }
}
#endif
