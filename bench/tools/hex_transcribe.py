#!/usr/bin/env python3
r"""Runs recordings through Hex (the open-source dictation app, github.com/anomalyco/hex)
without opening the app, and prints the text in the same layout as `WhisperMax --transcribe`.

    python3 -I tools/hex_transcribe.py [--model ID] [--language CODE] [--cleanup] [--runs N] FILE...

Why this exists

  Hex's own command, `hex transcribe FILE`, takes one recording, starts a helper process,
  loads the model, prints the text and quits. It prints no timing, so a stopwatch around it
  mostly measures starting up. It also never applies the text clean-up ("Clean up what I
  say") that the app applies to every English dictation by default.

  This script does what that command does when the app is not running: it starts the same
  helper (`hex service --embedded`, a local service without a window that never opens the
  microphone) and sends it each recording, cut into the same pieces. The difference is that it
  keeps the helper for all the recordings it is given, so the model is loaded once, and it
  times the loading and each recording separately. With --cleanup it then passes the text
  through the app's clean-up model with `hex dev cleanup-eval`, the app's own offline command
  for that step.

What it prints (tabs between the fields of a recording's first line)

    Hex 3.9.1  model parakeet_unified_en  language en  clean-up on
    Loaded parakeet_unified_en in 0.68s
    Loaded clean-up model in 1.30s
    note-01.wav	2.50s audio	0.094s to transcribe	speech 0.088s + clean-up 0.006s
      raw → um send me the report by three pm
      → Send me the report by 3 pm.

  The line that starts with an arrow is the final text. The "raw" line is only there with
  --cleanup and shows what the speech model wrote before the clean-up. "s to transcribe" is the
  wait for the helper's answer (plus the clean-up when it is on); it leaves out starting the
  helper, loading the model and reading the file.

What it never does

  It never opens the Hex window, records, plays sound, or downloads: a model that is not
  already in the profile folder is refused with the command that would fetch it. It uses its
  own profile folder (bench/data/hex-profile by default), not your real Hex settings.

How close this is to the app

  Recordings that are 16 kHz mono 16-bit WAV are sent the way `hex transcribe` sends them: whole
  when they are 30 seconds or shorter, otherwise in pieces of at most 30 seconds that are cut in
  the middle of the quietest tenth of a second of each piece's last five seconds, and the
  pieces' texts are joined with a space. Any other file is handed to the real `hex transcribe`
  command; for those the time printed is the whole command, starting up included, and the line
  says so.

  The clean-up here is the app's "Clean up what I say" step with an empty vocabulary. Two small
  steps the app runs around it are not available outside the app: turning a spoken
  "quote ... end quote" into quotation marks, and a pass that fixes capital letters. Like the
  app, the clean-up is skipped for text that is not English or that holds only numbers.

Setting up (once)

  Install Hex in /Applications (`brew install --cask hex`), then put the model files in the
  profile folder. Hex checks a speech model against the size and checksum it expects and
  refuses anything else. From the bench folder:

    P="$PWD/data/hex-profile"; mkdir -p "$P/models" "$P/downloads"
    HF=https://huggingface.co/handy-computer

    # The default speech model, Parakeet Unified English (731 MB).
    curl -fL --limit-rate 4M -o "$P/models/parakeet-unified-en-0.6b-Q8_0.gguf" \
      $HF/parakeet-unified-en-0.6b-gguf/resolve/7e948f21b7bdbac698d3318db9d350f1096f3b6c/parakeet-unified-en-0.6b-Q8_0.gguf
    # The speech detector that Hex downloads with every speech model (1.2 MB).
    curl -fL -o "$P/models/silero-vad-v6.2-F32.gguf" \
      $HF/silero-vad-v6.2-gguf/resolve/a9b2d61c20ae4ddf3644edb34969e8185a485448/silero-vad-v6.2-F32.gguf
    # The clean-up model, only for --cleanup (30 MB); it unpacks to models/cleanup-v3/.
    curl -fL -o "$P/downloads/HexCleanupTagger-3-macos.zip" \
      https://github.com/anomalyco/hex/releases/download/model-cleanup-tagger-3/HexCleanupTagger-3-macos.zip
    unzip -q "$P/downloads/HexCleanupTagger-3-macos.zip" -d "$P/models/"

    # Let Hex check the speech model and write its receipt (no download when the file is there).
    HEX_APPLICATION_SUPPORT_DIR="$P" /Applications/Hex.app/Contents/MacOS/hex model install parakeet_unified_en

  Without the curl lines, the last command downloads the speech model itself, at full speed.
  The other models are fetched the same way (ids for --model, then file, then size):

    parakeet_v2             parakeet-tdt-0.6b-v2-gguf/resolve/07cee0616125a08ef619729bb47f40ef747e4bc4/parakeet-tdt-0.6b-v2-Q8_0.gguf      730 MB
    parakeet_v3             parakeet-tdt-0.6b-v3-gguf/resolve/85ac09ea12fc4b1112fa76810059364bc6adc9de/parakeet-tdt-0.6b-v3-Q8_0.gguf      740 MB
    whisper_large_v3_turbo  whisper-large-v3-turbo-gguf/resolve/d222c9f621c1128299248f2ded4d8a1820519780/whisper-large-v3-turbo-Q8_0.gguf  886 MB

  `hex model install ID` also makes ID the profile's selected model. That does not matter
  here, because this script always names the model it wants.
"""

import argparse
import array
import http.client
import io
import json
import os
import select
import signal
import statistics
import subprocess
import sys
import time
import urllib.parse
import wave

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_HEX = "/Applications/Hex.app/Contents/MacOS/hex"
DEFAULT_PROFILE = os.path.join(BENCH, "data", "hex-profile")

# How `hex transcribe` cuts a long recording (src/transcription/pieces.rs and gguf_session.rs).
PIECE_SAMPLES = 30 * 16000          # the longest piece: 30 seconds at 16 kHz
QUIET_SEARCH_SAMPLES = 5 * 16000    # the cut is looked for in a piece's last five seconds
QUIET_SPAN_SAMPLES = 1600           # in the middle of the quietest 100 ms there

# Hex tells its clean-up model which family of speech model wrote the text (src/dictation/
# cleanup/v2/live.rs): Parakeet-style models, Apple's recognizer, or everything else.
PARAKEET_FAMILY = {"parakeet_unified_en", "parakeet_v2", "parakeet_v3", "orukeet", "fluid_speech_pro",
                   "underdog_bark_3_pro", "underdog_bark_3_clean", "parakeet_ultra", "nemotron_3_5_asr"}

# Hex leaves text that holds only numbers as it was heard (src/dictation/numbers.rs).
NUMBER_WORDS = {"zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
                "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen",
                "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
                "hundred", "thousand", "million", "billion"}
NUMBER_JOINERS = {"and", "point", "minus", "negative"}


class Problem(Exception):
    """Something this script cannot go on from; the message is for the person running it."""


def numbers_only(text):
    """True when the text says nothing but numbers, the way Hex decides it."""
    any_number = False
    for token in text.replace("-", " ").split():
        word = token
        while word and not word[0].isalnum():
            word = word[1:]
        while word and not word[-1].isalnum():
            word = word[:-1]
        if not word:
            continue
        if all(c in "0123456789.," for c in word) or word.lower() in NUMBER_WORDS:
            any_number = True
        elif word.lower() not in NUMBER_JOINERS:
            return False
    return any_number


def read_wav(path):
    """Returns (length in seconds, samples). The samples are there only for a 16 kHz mono 16-bit
    WAV, the one kind this script sends itself. The length is None when the file is not a WAV
    Python can read."""
    try:
        with wave.open(path, "rb") as audio:
            rate, channels, width = audio.getframerate(), audio.getnchannels(), audio.getsampwidth()
            seconds = audio.getnframes() / rate
            if (rate, channels, width) != (16000, 1, 2) or seconds == 0:
                return seconds, None
            samples = array.array("h")
            samples.frombytes(audio.readframes(audio.getnframes()))
    except (wave.Error, EOFError, OSError, ZeroDivisionError, ValueError):
        return None, None
    if sys.byteorder == "big":
        samples.byteswap()
    return seconds, samples


def quiet_cut(samples, start):
    """Where the piece that starts at `start` ends: the middle of the quietest 100 ms in the last
    five seconds of its first 30 seconds. On a tie the latest spot wins. Same rule as Hex."""
    low = start + PIECE_SAMPLES - QUIET_SEARCH_SAMPLES
    window = samples[low:start + PIECE_SAMPLES]
    energy = sum(sample * sample for sample in window[:QUIET_SPAN_SAMPLES])
    quietest, quietest_start = energy, 0
    for position in range(1, len(window) - QUIET_SPAN_SAMPLES + 1):
        leaving, entering = window[position - 1], window[position + QUIET_SPAN_SAMPLES - 1]
        energy += entering * entering - leaving * leaving
        if energy <= quietest:
            quietest, quietest_start = energy, position
    return low + quietest_start + QUIET_SPAN_SAMPLES // 2


def cut_pieces(samples):
    """The recording as WAV files in memory, one per piece of at most 30 seconds."""
    ranges, start = [], 0
    while len(samples) - start > PIECE_SAMPLES:
        cut = quiet_cut(samples, start)
        ranges.append((start, cut))
        start = cut
    ranges.append((start, len(samples)))
    pieces = []
    for first, end in ranges:
        part = samples[first:end]
        if sys.byteorder == "big":
            part.byteswap()
        buffer = io.BytesIO()
        with wave.open(buffer, "wb") as out:
            out.setnchannels(1)
            out.setsampwidth(2)
            out.setframerate(16000)
            out.writeframes(part.tobytes())
        pieces.append(buffer.getvalue())
    return pieces


def read_line(stream, seconds, what):
    """One line from a helper's output, or a Problem if it does not come in time."""
    ready, _, _ = select.select([stream], [], [], seconds)
    line = stream.readline() if ready else b""
    if not line:
        raise Problem(f"{what} did not answer within {seconds:g} seconds")
    return line


def stop_process(process):
    """Ends a helper: both quit when their input closes."""
    if process.poll() is None:
        try:
            process.stdin.close()
            process.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            process.kill()
            process.wait()


class Service:
    """Hex's helper process: `hex service --embedded`. It lives as long as its input stays open."""

    def __init__(self, hex_path, environment):
        self.process = subprocess.Popen([hex_path, "service", "--embedded"], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=environment)
        try:
            ready = json.loads(read_line(self.process.stdout, 20, "Hex's helper"))
            address = urllib.parse.urlsplit(ready["url"])
            if ready.get("type") != "ready" or address.hostname != "127.0.0.1":
                raise Problem("Hex's helper printed something unexpected when it started")
            self.port, self.token = address.port, ready["token"]
        except (ValueError, KeyError) as error:
            self.stop()
            raise Problem(f"Hex's helper did not start properly: {error}") from None
        except Problem:
            self.stop()
            raise

    def request(self, method, path, body=None, content_type=None, timeout=600):
        """Sends one request. Returns (connection, response); close the connection when done."""
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=timeout)
        headers = {"Authorization": "Bearer " + self.token, "Connection": "close"}
        if content_type:
            headers["Content-Type"] = content_type
        connection.request(method, path, body=body, headers=headers)
        return connection, connection.getresponse()

    def get_json(self, path):
        connection, response = self.request("GET", path, timeout=30)
        try:
            data = response.read()
            if response.status != 200:
                raise Problem(f"Hex's helper answered {response.status} to {path}")
            return json.loads(data)
        finally:
            connection.close()

    def prepare(self, model, language):
        """Checks, loads and warms up a model that is already downloaded."""
        query = urllib.parse.urlencode({"language": language})
        connection, response = self.request("POST", f"/models/{model}/prepare?{query}", body=b"", timeout=900)
        try:
            if response.status != 200:
                raise Problem(f"Hex refused to load {model}: {response.status} {response.read()[:200]!r}")
            while True:
                line = response.readline()
                if not line:
                    raise Problem(f"Hex stopped loading {model} before it finished")
                if not line.startswith(b"data:"):
                    continue
                event = json.loads(line[5:])
                if event.get("type") == "ok":
                    return
                if event.get("type") == "error":
                    raise Problem(f"Hex could not load {model}: {json.dumps(event.get('error', event))}")
        finally:
            connection.close()

    def transcribe(self, model, language, wav_bytes):
        """Returns (text, seconds it took) for one piece."""
        query = urllib.parse.urlencode({"model": model, "language": language})
        start = time.perf_counter()
        connection, response = self.request("POST", f"/transcriptions?{query}", body=wav_bytes,
                                            content_type="audio/wav")
        try:
            data = response.read()
        finally:
            connection.close()
        seconds = time.perf_counter() - start
        if response.status != 200:
            raise Problem(f"Hex answered {response.status}: {data[:200].decode('utf-8', 'replace')}")
        return json.loads(data)["transcript"].strip(), seconds

    def transcribe_pieces(self, model, language, pieces):
        """Returns (text, seconds) for a whole recording: the pieces' texts joined with a space."""
        answers = [self.transcribe(model, language, piece) for piece in pieces]
        return " ".join(text for text, _ in answers if text), sum(seconds for _, seconds in answers)

    def stop(self):
        stop_process(self.process)


class Cleanup:
    """Hex's clean-up model, run by `hex dev cleanup-eval`: one JSON line in, one out."""

    def __init__(self, hex_path, environment, folder, family):
        if not os.path.isfile(os.path.join(folder, "tokenizer.json")):
            raise Problem(f"The clean-up model is not in {folder}. See the note in engines-hex.json.")
        self.process = subprocess.Popen([hex_path, "dev", "cleanup-eval", "--model-dir", folder, "--asr", family],
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, env=environment)
        self.count = 0

    def clean(self, text, wait=30):
        """Returns (cleaned text, seconds it took). When the model fails or runs out of its one
        second, the text comes back unchanged, which is also what the app does."""
        self.count += 1
        start = time.perf_counter()
        self.process.stdin.write((json.dumps({"id": self.count, "text": text}) + "\n").encode("utf-8"))
        self.process.stdin.flush()
        answer = json.loads(read_line(self.process.stdout, wait, "Hex's clean-up"))
        seconds = time.perf_counter() - start
        if answer.get("trace"):
            print(f"    clean-up kept the text as heard: {'; '.join(answer['trace'])}", file=sys.stderr)
        return answer["rendered"], seconds

    def stop(self):
        stop_process(self.process)


def hex_transcribe_command(hex_path, environment, path, model, language):
    """The real `hex transcribe` for one file. Returns (text, seconds of the whole command)."""
    start = time.perf_counter()
    done = subprocess.run([hex_path, "transcribe", path, "--model", model, "--language", language, "--json"],
                          stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                          env=environment, timeout=3600)
    seconds = time.perf_counter() - start
    try:
        reply = json.loads(done.stdout)
    except ValueError:
        raise Problem(f"hex transcribe ended with code {done.returncode} and no readable answer") from None
    if reply.get("status") == "transcript":
        return reply.get("text", "").strip(), seconds
    if reply.get("code") == "no-speech":            # exit code 4: nothing was said
        return "", seconds
    raise Problem(f"hex transcribe: {reply.get('code')}: {reply.get('message')}")


def one_line(text):
    return " ".join(text.split())


def main():
    parser = argparse.ArgumentParser(description="Run recordings through Hex without opening the app.")
    parser.add_argument("files", nargs="+", help="recordings; 16 kHz mono 16-bit WAV files are timed on their own")
    parser.add_argument("--model", default="parakeet_unified_en", help="a Hex model id (default: parakeet_unified_en)")
    parser.add_argument("--language", default="en", help="language code the model is told (default: en)")
    parser.add_argument("--cleanup", action="store_true",
                        help="also apply Hex's default \"Clean up what I say\" step to English text")
    parser.add_argument("--runs", type=int, default=1,
                        help="transcribe each recording this many times and print the median time")
    parser.add_argument("--hex", default=os.environ.get("HEX_BIN", DEFAULT_HEX), help="the hex program inside Hex.app")
    parser.add_argument("--profile", default=os.environ.get("HEX_APPLICATION_SUPPORT_DIR", DEFAULT_PROFILE),
                        help="Hex's data folder for this run (default: bench/data/hex-profile)")
    args = parser.parse_args()

    if not os.path.isfile(args.hex):
        sys.exit(f"Hex is not installed at {args.hex}. Install it, or pass --hex.")
    profile = os.path.abspath(args.profile)
    environment = dict(os.environ, HEX_APPLICATION_SUPPORT_DIR=profile)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))     # so the helpers are stopped below

    service = cleanup = None
    failed = 0
    try:
        service = Service(args.hex, environment)
        version = service.get_json("/health").get("version", "?")
        listed = service.get_json("/models?" + urllib.parse.urlencode({"language": args.language}))
        models = listed.get("models", []) if isinstance(listed, dict) else listed
        info = next((m for m in models if m.get("id") == args.model), None)
        if info is None:
            raise Problem(f"Hex {version} has no model called {args.model}. It has: "
                          + ", ".join(sorted(m.get("id", "?") for m in models)))
        if not (info.get("installed") and info.get("verified")):
            raise Problem(f"{args.model} is not downloaded and checked in {profile}. This script never downloads. "
                          f"Fetch it once with: HEX_APPLICATION_SUPPORT_DIR={profile} {args.hex} model install {args.model}")
        cleaning = args.cleanup and args.language.split("-")[0].split("_")[0].lower() == "en"
        print(f"Hex {version}  model {args.model}  language {args.language}  "
              f"clean-up {'on' if cleaning else 'off (not English)' if args.cleanup else 'off'}")

        start = time.perf_counter()
        service.prepare(args.model, args.language)
        print(f"Loaded {args.model} in {time.perf_counter() - start:.2f}s")
        if cleaning:
            family = "parakeet" if args.model in PARAKEET_FAMILY else "apple" if args.model == "apple_speech" else "qwen3"
            start = time.perf_counter()
            cleanup = Cleanup(args.hex, environment, os.path.join(profile, "models", "cleanup-v3"), family)
            cleanup.clean("this is a warm up", wait=300)        # the first call also loads the model
            print(f"Loaded clean-up model in {time.perf_counter() - start:.2f}s")
        sys.stdout.flush()

        for path in args.files:
            name = os.path.basename(path)
            try:
                length, samples = read_wav(path)
                if samples is not None:
                    pieces = cut_pieces(samples)
                    runs = [service.transcribe_pieces(args.model, args.language, pieces)
                            for _ in range(max(1, args.runs))]
                    raw, speech = runs[0][0], statistics.median(seconds for _, seconds in runs)
                    how = f"\t{len(pieces)} pieces" if len(pieces) > 1 else ""
                else:
                    raw, speech = hex_transcribe_command(args.hex, environment, path, args.model, args.language)
                    how = "\twhole hex transcribe command, starting up included"
                text, cleaned_in = raw, 0.0
                if cleaning and raw and not numbers_only(raw):
                    text, cleaned_in = cleanup.clean(raw)
            except (Problem, OSError, ValueError, KeyError, http.client.HTTPException,
                    subprocess.TimeoutExpired) as error:
                failed += 1
                print(f"{name}: {error}", file=sys.stderr)
                continue
            line = f"{name}\t{length or 0:.2f}s audio\t{speech + cleaned_in:.3f}s to transcribe"
            if cleaning:
                line += f"\tspeech {speech:.3f}s + clean-up {cleaned_in:.3f}s"
            print(line + how)
            if cleaning:
                print(f"  raw → {one_line(raw)}")
            print(f"  → {one_line(text)}")
            sys.stdout.flush()
    except Problem as error:
        sys.exit(str(error))
    finally:
        if cleanup:
            cleanup.stop()
        if service:
            service.stop()
    if failed:
        sys.exit(f"{failed} recording(s) failed.")


if __name__ == "__main__":
    main()
