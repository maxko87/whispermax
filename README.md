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
- Esc cancels. ⌃⌘V pastes the last dictation again.

Transcription runs on the Mac, and models are downloaded after install, never bundled. The
recommended model for English is NVIDIA's Parakeet TDT 0.6B v2 from
[FluidInference](https://huggingface.co/FluidInference) via
[FluidAudio](https://github.com/FluidInference/FluidAudio): text appears a fraction of a second after
you let go. Whisper models from
[argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml) via
[WhisperKit](https://github.com/argmaxinc/WhisperKit) are recommended for other languages and are the
only ones that use the vocabulary list. Apple Speech (macOS 26) is offered as the instant, less
accurate option.

MIT licensed, see [LICENSE](LICENSE).

## How it compares

<!-- benchmark:start (written by bench/tools/publish.py, do not edit by hand) -->
Measured against five other free, open-source dictation apps for Mac, on the same recordings and the
same Mac. Two paid apps are below them, timed in other ways.

<table>
<thead>
<tr><th rowspan="2" align="left">App</th><th colspan="4">Latency after dictation</th><th colspan="2">Accuracy (words wrong)</th><th colspan="1">Size</th></tr>
<tr><th align="right">10&nbsp;s</th><th align="right">20&nbsp;s</th><th align="right">1&nbsp;min</th><th align="right">Average</th><th align="right">All&nbsp;recordings</th><th align="right">Dictated&nbsp;messages</th><th align="right">Download</th></tr>
</thead>
<tbody>
<tr><td><b>WhisperMax</b>&nbsp;1.0.8<br><sub>Parakeet v2</sub></td><td align="right"><b>103&nbsp;ms</b></td><td align="right"><b>139&nbsp;ms</b></td><td align="right"><b>367&nbsp;ms</b></td><td align="right"><b>209&nbsp;ms</b></td><td align="right">7.5%</td><td align="right">6.1%</td><td align="right"><b>3.5&nbsp;MB</b></td></tr>
<tr><td>FluidVoice&nbsp;1.6.15<br><sub>Parakeet v3</sub></td><td align="right">114&nbsp;ms</td><td align="right">206&nbsp;ms</td><td align="right">570&nbsp;ms</td><td align="right">250&nbsp;ms</td><td align="right">7.9%</td><td align="right">7.0%</td><td align="right">83&nbsp;MB</td></tr>
<tr><td>OpenWhispr&nbsp;1.12.7<br><sub>Ribbon 1</sub></td><td align="right">125&nbsp;ms</td><td align="right">226&nbsp;ms</td><td align="right">619&nbsp;ms</td><td align="right">272&nbsp;ms</td><td align="right">12.8%*</td><td align="right">6.0%</td><td align="right">374&nbsp;MB</td></tr>
<tr><td>MacParakeet&nbsp;0.8.10<br><sub>Parakeet v3</sub></td><td align="right">126&nbsp;ms</td><td align="right">205&nbsp;ms</td><td align="right">385&nbsp;ms</td><td align="right">214&nbsp;ms</td><td align="right">7.4%</td><td align="right">6.7%</td><td align="right">181&nbsp;MB</td></tr>
<tr><td>Handy&nbsp;0.10.3<br><sub>Parakeet Unified</sub></td><td align="right">142&nbsp;ms</td><td align="right">253&nbsp;ms</td><td align="right">662&nbsp;ms</td><td align="right">292&nbsp;ms</td><td align="right"><b>6.8%</b></td><td align="right"><b>5.0%</b></td><td align="right">15&nbsp;MB</td></tr>
<tr><td>Hex&nbsp;3.9.1<br><sub>Parakeet Unified + clean-up</sub></td><td align="right">168&nbsp;ms</td><td align="right">292&nbsp;ms</td><td align="right">766&nbsp;ms</td><td align="right">340&nbsp;ms</td><td align="right">8.0%</td><td align="right">6.7%</td><td align="right">50&nbsp;MB</td></tr>
<tr><td colspan="8"><i>Paid apps, not run on our recordings</i></td></tr>
<tr><td>Wispr&nbsp;Flow&nbsp;(paid)<br><sub>1.6.1898, cloud</sub></td><td align="right">547&nbsp;ms†</td><td align="right">727&nbsp;ms†</td><td align="right">871&nbsp;ms†</td><td align="right">655&nbsp;ms†</td><td align="right">–</td><td align="right">–</td><td align="right">335&nbsp;MB</td></tr>
<tr><td>Superwhisper&nbsp;(paid)<br><sub>3.9.1, S1 Voice, cloud</sub></td><td align="right">0.41&nbsp;s‡</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">–</td><td align="right">38&nbsp;MB</td></tr>
</tbody>
</table>

*Latency after dictation: how long you wait for your text after you stop talking, for dictations of 10 seconds, 20 seconds and 1 minute, and on average over all fifteen test recordings (5 seconds to 1 minute long). Accuracy: the share of words each app got wrong on 110 English recordings, and on the 30 dictated messages among them. Size: the installer you download. Lower is better in every column; the best of the six apps we measured is in bold. Each app with its default speech model, on a MacBook Pro, Apple M1 Max, 32 GB, December 21, 2026.*

\* OpenWhispr returned no text for ten very quiet recordings, which count as all words wrong. On the 100 it did transcribe it gets 7.7% wrong, the same as WhisperMax (7.7%).

† From our own everyday use of Wispr Flow on the same Mac: the median wait it recorded itself for 166 dictations of about these lengths in the 30 days to December 20, 2026. It includes the trip to its servers and its clean-up of the text.

‡ Published by Superwhisper for its cloud service, from other recordings. It can also run a speech model on the Mac, with 0.07 s published for a newer Mac than ours.

The paid apps are a rough guide next to the rows above, and accuracy on other recordings cannot be put in the same column. Prices: Wispr Flow $15 a month and Superwhisper $8.49 a month; both also have a limited free plan. [More on the paid apps](bench/RESULTS.md#paid-apps).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="bench/charts/wait-20s-dark.svg">
  <img alt="Bar chart: latency after a 20-second dictation (time until the text is ready), for six free Mac dictation apps" src="bench/charts/wait-20s-light.svg" width="760">
</picture>

Every number, the method, the raw results and where other apps do better are in
[bench/RESULTS.md](bench/RESULTS.md) and at [whispermax.app/benchmark](https://whispermax.app/benchmark).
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
  updates `docs/version.json`.
- `scripts/build-appstore.sh`: archives the sandboxed build and uploads it to App Store Connect.
- `appstore/`: the App Store screenshots (2880x1800) and the HTML they were rendered from.
- `docs/`: the website at whispermax.app (GitHub Pages), including `version.json`, which running
  apps check once a day, and `install.sh`.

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
0.3 s.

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
   commit `docs/version.json`, and push to main. Running apps see the new `version.json` within a
   day and show "Get WhisperMax x.y". The download button always points at the latest release.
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

In the app, Parakeet's text appears about 0.2 to 0.3 s after you let go: the app keeps recording
0.15 s after release unless you had already stopped talking, and it runs a tiny warm-up pass while
you talk, because the Neural Engine is about 0.08 s slower after even a few seconds idle. Parakeet
writes stutters down as spoken; the cleanup step drops repeated words ("I I would"). Long dictations
are split at pauses after 20 seconds and transcribed while you keep talking. Splitting at every
pause would bring Whisper down to about 0.6 to 1.2 s but breaks capitals and punctuation at the cuts.

Apple Speech returned final text 0.1 to 0.2 s after the audio ended, with more errors on names and
numbers. The Whisper encoder takes about 0.5 s on an M1 regardless of clip length (0.9 s in the
older `_626MB` build), and running it on the GPU was no faster. Users on the `_626MB` build move to
Parakeet v2 (English, no vocabulary list) or to the `_turbo_632MB` build after updating; the old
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
