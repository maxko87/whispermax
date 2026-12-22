import AppKit
import AVFoundation
import CoreAudio
import WhisperMaxCore

/// WhisperMax --mic-test [runs] [--device "part of a microphone's name"] [--ahead] [--stall] [--dead]
///
/// Starts and stops the microphone the way dictations do (same choice of device, same start
/// sound) and prints, for each run, how long the first audio took to arrive and how much of the
/// recording was actually captured. "Missed" is how much of what was said right after the key press
/// is not in the recording. --ahead sets the microphone up ahead of time for every second run, as
/// dictations do, and compares the two. --stall makes every second run start with a microphone that
/// sends nothing, to check that the recorder notices and restarts it; --dead makes every third run
/// stay silent, which must end in an error. Run it from the signed app, which has microphone
/// permission:
///
///   open -n -W /Applications/WhisperMax.app --stdout /tmp/mic.txt --args --mic-test 30
enum MicTest {
    static func run() -> Never {
        let args = CommandLine.arguments
        var runs = 20
        if let i = args.firstIndex(of: "--mic-test"), i + 1 < args.count, let n = Int(args[i + 1]) { runs = n }
        Task { @MainActor in
            await main(runs: max(1, runs))
            exit(0)
        }
        dispatchMain()
    }

    @MainActor
    private static func main(runs: Int) async {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            print("No microphone permission (status \(AVCaptureDevice.authorizationStatus(for: .audio).rawValue)).")
            return
        }
        let devices = AudioDevices.inputDevices()
        let defaultID = AudioDevices.defaultInputID()
        // --device records from another microphone than the one dictation would pick.
        var forced: UInt32?
        if let i = CommandLine.arguments.firstIndex(of: "--device"), i + 1 < CommandLine.arguments.count {
            forced = devices.first { $0.name.localizedCaseInsensitiveContains(CommandLine.arguments[i + 1]) }?.id
            if forced == nil { print("No microphone matches \(CommandLine.arguments[i + 1])."); return }
        }
        let pick = { forced ?? AudioDevices.deviceToUse(preferredUID: AppSettings.shared.inputDeviceUID) }
        let chosen = pick()
        func name(_ id: UInt32?) -> String { devices.first { $0.id == id }?.name ?? "none" }
        print("Default input: \(name(defaultID)). Recording from: \(name(chosen ?? defaultID)).")

        let recorder = AudioRecorder()
        var firstAudioTimes: [Double] = []
        let compare = CommandLine.arguments.contains("--ahead")
        var missed: [Bool: [Double]] = [:]
        var failures = 0
        for run in 1...runs {
            let device = pick()
            var length = 1.2 + Double(run % 4) * 0.4
            var note = ""
            let dead = CommandLine.arguments.contains("--dead") && run % 3 == 0
            if dead {
                recorder.stalledStartsForTesting = 100
                // The recorder gives up after about 6 s on the built-in microphone and 12 s on
                // others. Hold longer than that; the loop below ends as soon as the error arrives.
                length = 15
                note = "  (microphone made to stay silent)"
            } else if CommandLine.arguments.contains("--stall"), run % 2 == 0 {
                recorder.stalledStartsForTesting = 1
                // Long enough for the recorder to notice the silence (1.5 to 3 s) and restart.
                length = max(length, 5)
                note = "  (microphone made to stall once)"
            }
            let ahead = compare && run % 2 == 0
            recorder.keepReady(device: ahead ? { device } : nil)
            if compare { try? await Task.sleep(nanoseconds: 500_000_000) }
            if ahead { note += "  (set up ahead)" }
            let started = Date()
            let pressed = AudioGetCurrentHostTime()
            var startError: Error?
            var errorAfter = 0.0
            recorder.start(device: { device }) {
                if let error = $0 { startError = error; errorAfter = Date().timeIntervalSince(started) }
            }
            var firstAudio: Double?
            var soundPlayed = false
            while Date().timeIntervalSince(started) < length, !(dead && startError != nil) {
                let t = Date().timeIntervalSince(started)
                if !soundPlayed, t >= 0.12 { soundPlayed = true; Sounds.start() }
                if firstAudio == nil, recorder.sampleCount > 0 { firstAudio = t }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
            var missedNote = "missed unknown"
            if let first = recorder.firstSampleTime, !dead {
                let ms = (Double(AudioConvertHostTimeToNanos(first)) - Double(AudioConvertHostTimeToNanos(pressed))) / 1e6
                missed[ahead, default: []].append(ms)
                missedNote = String(format: "missed %3.0f ms", ms)
            }
            let samples: [Float] = await withCheckedContinuation { done in
                recorder.stop(tail: 0) { done.resume(returning: $0) }
            }
            Sounds.stop()
            recorder.stalledStartsForTesting = 0
            let wall = Date().timeIntervalSince(started)
            let captured = Double(samples.count) / Double(AudioAnalysis.sampleRate)
            let peak = AudioAnalysis.summarize(samples).peakRMS
            // Audio can't arrive before the microphone is running; after that, all of it should.
            let expected = wall - (firstAudio ?? 0)
            let verdict: String
            if dead {
                verdict = startError == nil ? "NO ERROR REPORTED" : String(format: "ok, error reported after %.1fs", errorAfter)
            } else if let startError {
                verdict = "MICROPHONE FAILED (\(startError.localizedDescription))"
            } else if captured < 0.1 {
                verdict = "NOTHING RECORDED"
            } else if captured < expected - 0.3 {
                verdict = "LOST AUDIO"
            } else if peak == 0, forced == nil {
                verdict = "SILENT"
            } else {
                verdict = "ok"
            }
            if !verdict.hasPrefix("ok") { failures += 1 }
            if let firstAudio { firstAudioTimes.append(firstAudio) }
            print(String(format: "run %2d  held %.1fs  first audio after %@  %@  captured %.2fs  loudest %.4f  %@%@",
                         run, wall, firstAudio.map { String(format: "%.3fs", $0) } ?? "never", missedNote, captured, peak, verdict, note))
            try? await Task.sleep(nanoseconds: UInt64((0.3 + Double(run % 3) * 0.5) * 1_000_000_000))
        }
        firstAudioTimes.sort()
        let median = firstAudioTimes.isEmpty ? 0 : firstAudioTimes[firstAudioTimes.count / 2]
        print(String(format: "%d of %d runs failed. First audio after %.3fs typically, %.3fs at worst.",
                     failures, runs, median, firstAudioTimes.last ?? 0))
        for (ahead, times) in missed.sorted(by: { !$0.key && $1.key }) {
            let sorted = times.sorted()
            print(String(format: "%@: missed %.0f ms typically, %.0f to %.0f ms, %d runs.", ahead ? "Set up ahead" : "Set up at the key press",
                         sorted[sorted.count / 2], sorted[0], sorted[sorted.count - 1], sorted.count))
        }
    }
}
