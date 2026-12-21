# WhisperMax

Free, open-source dictation for macOS that runs entirely on your Mac. Download it at
**[whispermax.app](https://whispermax.app)**.

- Hold fn: push to talk. Let go and the text is pasted at the cursor.
- Double-tap fn (or fn + Space): hands-free until the next fn press.
- Esc cancels. ⌃⌘V pastes the last dictation again.

Transcription runs on the Mac. Whisper models come from
[argmaxinc/whisperkit-coreml](https://huggingface.co/argmaxinc/whisperkit-coreml) via
[WhisperKit](https://github.com/argmaxinc/WhisperKit) and are downloaded after install, never bundled.
Apple Speech (macOS 26) is offered as the instant, less accurate option.

Needs a Mac with Apple silicon and macOS 14 or newer. MIT licensed, see [LICENSE](LICENSE).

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
.build/release/WhisperMax --transcribe a.wav b.m4a [--model <id>] [--vocab "Acme, Kubernetes"]
.build/release/WhisperMax --transcribe --apple a.wav   # Apple Speech, streamed in real time
.build/release/WhisperMax --render-overlays /tmp      # PNGs of the recording pill states
```

## Releasing

Both scripts need Xcode signed in to the developer account (Xcode, Settings, Accounts) and
`brew install xcodegen`.

1. Bump `VERSION`.
2. `./scripts/build-app.sh` (website build). Then publish the zip and the site:
   `gh release create v$(cat VERSION) dist/WhisperMax.zip --title "WhisperMax $(cat VERSION)"`,
   commit `docs/version.json`, and push to main. Running apps see the new `version.json` within a
   day and show "Get WhisperMax x.y". The download button always points at the latest release.
3. `./scripts/build-appstore.sh` (App Store). In App Store Connect, add a new macOS version, pick
   the processed build, and submit it for review. The App Privacy answer is "Data Not Collected"
   and the privacy policy is https://whispermax.app/privacy.

Apps from version 1.0.4 and earlier check `maxkolysh.com/downloads/whispermax/version.json`
instead, which stays in place and points here.

## Benchmarks (M1 Max, Whisper Large v3 Turbo 626MB, Neural Engine)

| Clip | Audio | Time to text |
| --- | --- | --- |
| Short sentence | 3.3 s | 1.2 s |
| Two sentences | 10.7 s | 1.6 s |
| Long paragraph | 33.4 s | 3.4 s (hands-free transcribes finished stretches while you talk, so less in practice) |

Apple Speech returned final text 0.1 to 0.2 s after the audio ended on the same clips, with more
errors on names and numbers. The encoder takes about 0.9 s on the M1's Neural Engine regardless of
clip length, and running it on the GPU was no faster.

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
