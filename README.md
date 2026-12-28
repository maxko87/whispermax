<div align="center">
  <img src="docs/icon.png" width="96" height="96" alt="">
  <h1>WhisperMax</h1>
  <p>Free, open-source dictation for macOS that runs entirely on your Mac.</p>
  <a href="https://github.com/maxko87/whispermax/releases/latest/download/WhisperMax.zip"><picture>
    <source media="(prefers-color-scheme: dark)" srcset=".github/download-dark.svg">
    <img src=".github/download-light.svg" alt="Download for Mac" width="212" height="48">
  </picture></a>
  <p><sub>macOS 14 or newer on Apple silicon · <a href="https://whispermax.app">whispermax.app</a></sub></p>
</div>

- Hold fn: push to talk. Let go and the text is pasted at the cursor.
- Double-tap fn (or fn + Space): hands-free until the next fn press.
- Esc cancels, and you can undo that for 10 seconds (Esc again hides the offer). ⌃⌘V pastes the last dictation again.
- Your words appear above the recording pill while you talk ("Show words as you speak" in Settings, Parakeet models). The final text is still made from the whole recording when you let go.
- Fillers, false starts and corrections are cleaned up: "Tuesday, no wait, Wednesday" becomes "Wednesday". "Clean up what I say" in Settings switches it off (English only).

Transcription runs on the Mac, and models are downloaded after install, never bundled. The
recommended model for English is NVIDIA's Parakeet TDT 0.6B v2 from
[FluidInference](https://huggingface.co/FluidInference) via
[FluidAudio](https://github.com/FluidInference/FluidAudio): text appears a fraction of a second after
you let go. Whisper models from
[argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml) via
[WhisperKit](https://github.com/argmaxinc/WhisperKit) are recommended for other languages. Apple Speech
(macOS 26) is offered as the instant, less accurate option. For English, Cohere Transcribe 2.0
(Apache 2.0, [FluidInference's Core ML copy](https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml))
is the most accurate option: on Voice Arena's 151 public dictations it left 79.5% needing no edits,
against 69.5% for Parakeet v2, with the same clean-up. It costs a 4.3 GB download, 16 GB of memory,
and about a second of waiting after each dictation.

In English, names and terms from the vocabulary list and from the text around the cursor in the app being
dictated into ("Okafor", "Pydantic", "useEffect") are checked against the recording by a small second
model (FluidInference's Parakeet CTC 110M, 100 MB), which swaps a word only where the recording sounds
like it. Names fixed by hand after dictating are added to the vocabulary list. The screen text is read
through the Accessibility permission WhisperMax already has for typing, kept for one dictation, and never
leaves the Mac; password fields and password managers are skipped.

Smarter clean-up, off by default, runs a language model on the Mac's GPU after the rules: Qwen3.5 9B in
[MLX](https://github.com/ml-explore/mlx-swift-lm) 5-bit form, a 7.1 GB download, for Macs with 16 GB of
memory or more. It fixes misheard words and changes of mind the rules miss, adds about half a second, and
falls back to the rules' text if it takes too long.

MIT licensed, see [LICENSE](LICENSE).

## How it compares

<!-- benchmark:start (written by bench/tools/publish.py, do not edit by hand) -->
Which Mac dictation app is the best? [MicDrop Bench](https://whispermax.app/micdrop) ranks seven on speed and accuracy. WhisperMax has the best score, 82 out of 100.

**Speed: the wait after a 10-second dictation**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="bench/charts/micdrop-dark.svg">
  <img alt="Bar chart: how long seven dictation apps make you wait after a 10-second dictation, with a blink for scale" src="bench/charts/micdrop-light.svg" width="760">
</picture>

<table>
<thead>
<tr><th rowspan="2" align="left">App</th><th colspan="1">Overall</th><th colspan="4">Latency after a dictation of</th><th colspan="1">Accuracy</th></tr>
<tr><th align="right">Score</th><th align="right">10&nbsp;s</th><th align="right">20&nbsp;s</th><th align="right">1&nbsp;min</th><th align="right">Average</th><th align="right">Words&nbsp;wrong</th></tr>
</thead>
<tbody>
<tr><td><b>WhisperMax</b>&nbsp;1.1.0<br><sub>Parakeet v2</sub></td><td align="right"><b>82</b></td><td align="right"><b>106&nbsp;ms</b></td><td align="right"><b>140&nbsp;ms</b></td><td align="right"><b>358&nbsp;ms</b></td><td align="right"><b>182&nbsp;ms</b></td><td align="right">6.1%</td></tr>
<tr><td>MacParakeet&nbsp;0.8.10<br><sub>Parakeet v3</sub></td><td align="right">71</td><td align="right">124&nbsp;ms</td><td align="right">206&nbsp;ms</td><td align="right">378&nbsp;ms</td><td align="right">213&nbsp;ms</td><td align="right">6.7%</td></tr>
<tr><td>OpenWhispr&nbsp;1.12.7<br><sub>Ribbon 1</sub></td><td align="right">66</td><td align="right">124&nbsp;ms</td><td align="right">226&nbsp;ms</td><td align="right">611&nbsp;ms</td><td align="right">271&nbsp;ms</td><td align="right"><b>6.0%</b></td></tr>
<tr><td>FluidVoice&nbsp;1.6.15<br><sub>Parakeet v3</sub></td><td align="right">65</td><td align="right">112&nbsp;ms</td><td align="right">202&nbsp;ms</td><td align="right">556&nbsp;ms</td><td align="right">243&nbsp;ms</td><td align="right">7.0%</td></tr>
<tr><td>Superwhisper&nbsp;($8.49/mo)<br><sub>3.9.1, S1 Voice, cloud</sub></td><td align="right">63*</td><td align="right">410&nbsp;ms*</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">6.6%*</td></tr>
<tr><td>Hex&nbsp;3.9.1<br><sub>Parakeet Unified + clean-up</sub></td><td align="right">57</td><td align="right">161&nbsp;ms</td><td align="right">271&nbsp;ms</td><td align="right">724&nbsp;ms</td><td align="right">322&nbsp;ms</td><td align="right">6.7%</td></tr>
<tr><td>Wispr&nbsp;Flow&nbsp;($15/mo)<br><sub>1.6.1898, cloud</sub></td><td align="right">52*</td><td align="right">547&nbsp;ms*</td><td align="right">727&nbsp;ms*</td><td align="right">871&nbsp;ms*</td><td align="right">655&nbsp;ms*</td><td align="right">2.7&nbsp;to&nbsp;8.7%*</td></tr>
</tbody>
</table>

Score: half speed, half accuracy, out of 100. In the other columns lower is better. The best of the five free apps here is in bold. Words wrong is on 30 dictated messages. \* Speed: Wispr Flow from 166 of our own dictations on the same Mac, Superwhisper from its website (cloud model; its on-Mac model is faster). Words wrong: Wispr Flow is 2.7% in Wispr's test and 8.7% in Superwhisper's. Superwhisper is 6.6% in its own, where WhisperMax's speech model gets 10.4%.

The findings, the method, the raw results and where other apps do better are at
[whispermax.app/micdrop](https://whispermax.app/micdrop) and in [bench/RESULTS.md](bench/RESULTS.md).
<!-- benchmark:end -->

## Building from source

```bash
brew install xcodegen
swift build -c release            # command-line build, enough for the tests and benchmarks below
xcodegen generate && open WhisperMax.xcodeproj   # the full app
```

To run your own signed build, set `DEVELOPMENT_TEAM` in `project.yml` to your Apple developer team
and change the bundle id prefix. Bug reports and pull requests are welcome at
[github.com/maxko87/whispermax/issues](https://github.com/maxko87/whispermax/issues).

## Layout

- `Sources/WhisperMaxCore`: pure logic with unit tests (the fn state machine, text cleanup, audio analysis).
- `Sources/WhisperMax`: the app. `DictationController` ties together `HotkeyMonitor` (event tap),
  `AudioRecorder`, `Transcriber` (WhisperKit) or `AppleSpeechSession`, and `TextInserter` (paste and
  restore the clipboard).
- `project.yml`: XcodeGen spec for the signed builds. Two app targets share the code and bundle id:
  `WhisperMaxApp` (website, Developer ID, pastes into other apps) and `WhisperMaxStore` (Mac App
  Store, sandboxed, built with the `APPSTORE` flag; see `Distribution` in `Support.swift`).
- `scripts/build-app.sh`: archives, signs with Developer ID, notarizes, zips into `dist/`, and
  updates `docs/version.json`. The app checks that file every 6 hours, downloads the new zip, checks
  it is signed by this project's Developer ID, swaps it in after 3 minutes without input (or at
  quit) and relaunches (`SelfUpdate.swift`). Test it with `WhisperMax --update-test <version.json URL>
  <copy of WhisperMax.app>`.
- `scripts/build-appstore.sh`: archives the sandboxed build and uploads it to App Store Connect.
- `appstore/`: the App Store screenshots (2880x1800) and the HTML they were rendered from.
- `docs/`: the website at whispermax.app (GitHub Pages), including `version.json`, which running
  apps check every 6 hours, and `install.sh`.

## Commands

```bash
swift test                                   # unit tests
swift build -c release
.build/release/WhisperMax --selftest-keys    # fn/hotkey parsing on synthetic events
.build/release/WhisperMax --transcribe a.wav b.m4a [--model <id>] [--vocab "Acme, Kubernetes"] [--runs 3]
.build/release/WhisperMax --transcribe a.wav --model parakeet-tdt-0.6b-v2 --gap 30   # first run after idle time
.build/release/WhisperMax --transcribe a.wav --live eager      # replay in real time, splitting at pauses
.build/release/WhisperMax --transcribe --apple a.wav   # Apple Speech, streamed in real time
.build/release/WhisperMax --render-overlays /tmp      # PNGs of the recording pill states
# play recordings into the app in place of the microphone: one JSON line per dictation with the text,
# how long after letting go it came, and the live text as it appeared (--compare: live text off, then on)
.build/release/WhisperMax --playback-test --compare a.wav b.flac [--release-after 0.2]
```

The microphone tests need microphone permission, so run them from a signed app (`-W` waits for it
to finish, `--stdout` saves what it prints):

```bash
# 30 start-and-stop recordings: how soon audio arrived and how much was captured in each
open -n -W /Applications/WhisperMax.app --stdout /tmp/mic.txt --args --mic-test 30
# the same from another input, or with a microphone made to stall (--stall) or stay silent (--dead)
open -n -W /Applications/WhisperMax.app --stdout /tmp/mic.txt --args --mic-test 30 --device "Zoom" --stall
# one whole dictation, driven as a double tap would, printing the text instead of pasting it
open -n -W /Applications/WhisperMax.app --stdout /tmp/dictation.txt --args --dictation-test 6
```

## Microphone

`AudioRecorder` opens the chosen input device directly (a HAL input unit), not through
AVAudioEngine's input node. The engine always opens the system default input first. With AirPods
connected that is the AirPods microphone at 24 kHz, and WhisperMax then moves the recording to the
Mac's built-in microphone at 48 kHz; when macOS reported that change after the engine had started,
the engine stopped itself and the recording stayed empty while the pill was still up (about one
dictation in seven with AirPods, up to 1.0.7). Opening the wanted device directly avoids that,
never wakes the headset's microphone, and brings the first audio in after about 0.1 s rather than
0.3 s. The built-in microphone is also set up ahead of time, but not switched on, so the next
dictation only has to start it (`--mic-test 30 --ahead` compares the two).

If audio stops arriving anyway, a watchdog restarts the microphone (after 1.5 s without audio from
the built-in microphone, 3 s from others), and after three restarts the recording ends with
"Microphone didn't work. Try again." A dictation that ends with nothing typed says why
("Microphone didn't work. Try again.", "Didn't hear anything" or "Didn't catch that"), unless the
key was held for under 0.7 s.

## Releasing

Both scripts need Xcode signed in to the developer account (Xcode, Settings, Accounts) and
`brew install xcodegen`.

1. Bump `VERSION`.
2. `./scripts/build-app.sh` (website build). Then publish the zip and the site:
   `gh release create v$(cat VERSION) dist/WhisperMax.zip --title "WhisperMax $(cat VERSION)"`,
   commit `docs/version.json`, and push to main. Running apps see the new `version.json` within
   6 hours and update themselves. To stop a bad release, put the previous `version.json` back: apps
   that have downloaded it but not installed it yet drop it at their next check. The download button
   always points at the latest release.
3. `./scripts/build-appstore.sh` (App Store). In App Store Connect, add a new macOS version, pick
   the processed build, and submit it for review. App Privacy (because of the anonymous usage
   counts): Identifiers, Device ID; Usage Data, Product Interaction; Diagnostics, Other Diagnostic
   Data; each used for Analytics, not linked to the user, not used for tracking. The privacy
   policy is https://whispermax.app/privacy.

Apps from version 1.0.4 and earlier check `maxkolysh.com/downloads/whispermax/version.json`
instead, which stays in place and points here.

## Benchmarks (M1 Max, Neural Engine)

Time for the model to produce text once the audio has ended, median of 3 runs, on eleven clips of 2 to
13 seconds (seven of real speech, four synthetic with names and numbers) and one 60 second clip.
Word errors are counted after normalizing case, punctuation and number spellings.

| Model | 2 to 13 s clips | 60 s clip | Word errors |
| --- | --- | --- | --- |
| Parakeet v2 (`parakeet-tdt-0.6b-v2`) | 0.07 to 0.11 s | 0.7 s | 0.8% |
| Parakeet v3 (`parakeet-tdt-0.6b-v3`) | 0.06 to 0.13 s | 1.0 s | 1.6% |
| Whisper Large v3 Turbo (`openai_whisper-large-v3-v20240930_turbo_632MB`) | 0.7 to 1.3 s | 4.1 s | 0.4% |
| Same model, `..._626MB` build (the default through 1.0.5) | 1.1 to 1.8 s | 5.4 s | 0.4% (identical text) |
| Whisper Small, English (`openai_whisper-small.en_217MB`) | 0.4 to 1.2 s | 3.7 s | 0.8% |

Cohere Transcribe 2.0 (`cohere-transcribe-2.0`), measured separately on Voice Arena's 151 public
dictations: median 1.08 s on the M1 Max (0.9 s under 8 seconds of audio, 1.5 s at 15 to 30 seconds,
4 s past 30 seconds), and 1.0 s on an M4. Its encoder always runs over a full 35 second window,
however short the dictation.

In the app, Parakeet doesn't wait for you to let go. Each time you pause, it transcribes everything
since the last cut (`LookAhead`), and if nothing more is said that text is pasted. In a test on five
recordings the text was ready in under 0.06 s when the key was let go 0.2 s after the last word, and
in about 0.16 s when it was let go right on it: then the app keeps recording 0.15 s more, in case
you were still talking. Before this, both took 0.25 to 0.3 s. The price is two to three times the
computing while you talk. A tiny warm-up pass each second keeps the Neural Engine awake, which is
about 0.08 s slower after even a few seconds idle.

Parakeet hears 15 seconds at a time, and in longer recordings it can skip a phrase. With Parakeet v2,
`MissedSpeech` looks for sound without words and listens to that part once more. FluidAudio's own
search listens up to five times to every hesitation, which made some 30 second dictations take
0.6 s. Parakeet writes stutters down as spoken; the cleanup step drops repeated words ("I I would"). Long dictations
are split at pauses after 20 seconds and transcribed while you keep talking. Splitting at every
pause would bring Whisper down to about 0.6 to 1.2 s but breaks capitals and punctuation at the cuts.

Apple Speech returned final text 0.1 to 0.2 s after the audio ended, with more errors on names and
numbers. The Whisper encoder takes about 0.5 s on an M1 regardless of clip length (0.9 s in the
older `_626MB` build), and running it on the GPU was no faster. Users on the `_626MB` build move to
Parakeet v2 (English) or to the `_turbo_632MB` build after updating; the old
model keeps working while the new one downloads.

## fn key and Apple Dictation

macOS can also react to fn: “Press 🌐 key to” (emoji picker, input source switch) and Dictation's
“Press 🌐 Twice” shortcut, which fires on top of WhisperMax's double tap. The website build:

- hides fn presses from other apps (the event tap swallows the fn key's own events; keys pressed
  with fn still carry the fn flag, so fn + arrow, fn + Delete and Globe shortcuts keep working);
- pauses Dictation's press-fn-twice shortcut (symbolic hotkey 164) in the window server while fn is
  the hotkey, through the private `CGSSetSymbolicHotKeyEnabled`, and turns it back on when the app
  quits or the hotkey changes. The saved setting is never written, so a crash leaves it off only
  until the next login. Synthetic fn presses don't trigger Dictation, so this was checked by
  reading the live state (`CGSIsSymbolicHotKeyEnabled(164)`) rather than by simulating presses;
- offers a Fix button that sets “Press 🌐 key to” Do Nothing.

The App Store build can't do the first two (listen-only tap, no private API), so its How to use
section tells people which two settings to change.

## Signing

The Apple developer team is set in `project.yml`. Xcode's automatic signing uses the cloud-managed
Developer ID certificate for the website build, so no certificate needs to live in the keychain.
The website build has the hardened runtime plus the `com.apple.security.device.audio-input`
entitlement, is notarized and stapled, and keeps macOS permissions across updates because the
designated requirement is tied to the team. Builds from before 1.0.1 were signed ad hoc, so people
upgrading from those must turn Accessibility on again once.

The App Store build is sandboxed. App Review rejects apps that post synthetic keystrokes, so it
watches the hotkey with a listen-only event tap (Input Monitoring permission instead of
Accessibility), leaves the text on the clipboard for the user to paste with ⌘V, and drops the
self-updater, fn+Space, ⌃⌘V and the Globe-key fix.
