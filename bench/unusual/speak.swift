import AVFoundation
// Says every line of jobs.tsv (file, voice id, rate, text) straight to a 16 kHz file, several at once, without playing anything.
let jobs = try! String(contentsOfFile: "jobs.tsv", encoding: .utf8).split(separator: "\n").map { $0.split(separator: "\t", maxSplits: 3).map(String.init) }
let to = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
var next = 0, done = 0, failed = 0
final class Lane {
    let synth = AVSpeechSynthesizer(); var samples: [AVAudioPCMBuffer] = []; var file = ""; var ended = false
    func start() {
        guard next < jobs.count else { if done + failed == jobs.count { print("spoken", done, "failed", failed); exit(0) }; return }
        let j = jobs[next]; next += 1; file = j[0]; samples = []; ended = false
        guard let voice = AVSpeechSynthesisVoice(identifier: j[1]) else { failed += 1; print("no voice", j[1]); return start() }
        let u = AVSpeechUtterance(string: j[3]); u.voice = voice; u.rate = Float(j[2])!
        synth.write(u) { [self] b in
            guard let b = b as? AVAudioPCMBuffer else { return }
            if b.frameLength > 0 { let c = AVAudioPCMBuffer(pcmFormat: b.format, frameCapacity: b.frameLength)!; c.frameLength = b.frameLength
                let bytes = Int(b.frameLength) * Int(b.format.streamDescription.pointee.mBytesPerFrame)
                memcpy(c.mutableAudioBufferList.pointee.mBuffers.mData!, b.audioBufferList.pointee.mBuffers.mData!, bytes); samples.append(c); return }
            DispatchQueue.main.async { [self] in if ended { return }; ended = true; save(); start() }
        }
    }
    func save() {
        guard let f = samples.first?.format, let conv = AVAudioConverter(from: f, to: to) else { failed += 1; return }
        let url = URL(fileURLWithPath: file), out = try! AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false], commonFormat: .pcmFormatFloat32, interleaved: false)
        func put(_ n: Int) { let q = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(n))!; q.frameLength = AVAudioFrameCount(n); memset(q.floatChannelData![0], 0, n * 4); try! out.write(from: q) }
        put(4_800); var k = 0; let got = samples
        while true {
            let o = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: 16_000)!; var e: NSError?
            let s = conv.convert(to: o, error: &e) { _, st in if k < got.count { st.pointee = .haveData; k += 1; return got[k - 1] }; st.pointee = .endOfStream; return nil }
            if o.frameLength > 0 { try! out.write(from: o) }
            if s != .haveData { break }
        }
        put(4_800); done += 1; if done % 500 == 0 { print(done) }
    }
}
setvbuf(stdout, nil, _IOLBF, 0)
let lanes = (0..<4).map { _ in Lane() }; for l in lanes { l.start() }
RunLoop.main.run()
