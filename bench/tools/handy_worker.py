#!/usr/bin/env python3
"""Feeds recordings straight to the transcription worker inside the Handy app.

  python3 tools/handy_worker.py --model parakeet-unified-en-0.6b clip.wav [more.wav ...]

Why this exists. Handy (https://github.com/cjpais/Handy, tried with 0.10.3) has an official
file mode, `handy --transcribe-file clip.wav --json`. That mode starts the whole app without a
window, and on a Mac an app started that way still gets an icon in the Dock and asks to become
the active app for as long as it runs. This script avoids that. Handy does all of its speech
recognition in a second copy of its own program, started with the hidden first argument
`--transcribe-worker`, which never touches the screen and only reads requests on its standard
input. This script starts that worker itself and sends it the same requests the app sends:
hello, load this model file, transcribe this audio.

What you get is therefore the text exactly as the model returned it to Handy, before Handy
cleans it up. The app itself would afterwards remove filler words ("uh", "hmm", and "um",
"ah", "eh" for English), collapse a word repeated three or more times into one, and squeeze
spaces. It would also cut a recording longer than 40 seconds at pauses for models that do not
stream (Parakeet Unified streams, so the app gives it the whole recording in one go, like
this script does). None of that is done here.

The worker's request format is not documented and may change with any Handy release. It is:
4 bytes length, a JSON message, 4 bytes length, raw audio (32-bit floats, 16 kHz, one channel).
See src-tauri/src/engine_supervisor/protocol.rs in the Handy source.

Recordings must be 16 kHz, one channel, 16-bit WAV, the same as Handy's own file mode requires.

Output, made to look like what WhisperMax prints so the same patterns read both:

  Loaded parakeet-unified-en-0.6b-Q8_0.gguf in 1.23s (metal, Apple M1 Max)
  clip.wav<TAB>2.50s audio<TAB>0.087s to transcribe<TAB>model reports mel 3 ms, encode 60 ms, decode 20 ms
    → The text.

"to transcribe" is a stopwatch around one request to the worker, without loading the model.
"""

import argparse
import array
import glob
import json
import os
import statistics
import struct
import subprocess
import sys
import time
import wave

HANDY = "/Applications/Handy.app/Contents/MacOS/handy"
MODELS = os.path.expanduser("~/Library/Application Support/com.pais.handy/models")


def find_model(model):
    """Turns a model id from Handy's catalog, or a path, into the path of a model file."""
    if os.path.isfile(model):
        return model
    found = sorted(glob.glob(os.path.join(MODELS, glob.escape(model) + "-*.gguf")))
    if len(found) == 1:
        return found[0]
    if not found:
        sys.exit(f"No file for model \"{model}\" in {MODELS}. Handy must have downloaded it first.")
    sys.exit(f"Several files for model \"{model}\"; pass one of them as --model: {', '.join(found)}")


def read_wav(path):
    """Returns the audio as raw 32-bit floats, scaled the way Handy scales it, and its length in seconds."""
    with wave.open(path, "rb") as file:
        if (file.getframerate(), file.getnchannels(), file.getsampwidth()) != (16000, 1, 2):
            sys.exit(f"{path}: expected 16 kHz, one channel, 16-bit WAV, got {file.getframerate()} Hz, "
                     f"{file.getnchannels()} channel(s), {8 * file.getsampwidth()}-bit")
        samples = array.array("h", file.readframes(file.getnframes()))
    if sys.byteorder == "big":
        samples.byteswap()                      # WAV files are little-endian
    floats = array.array("f", (sample / 32767.0 for sample in samples))
    if sys.byteorder == "big":
        floats.byteswap()                       # the worker reads little-endian floats
    return floats.tobytes(), len(samples) / 16000.0


class Worker:
    """One running Handy transcription worker."""

    def __init__(self, cpu_only, verbose):
        command = [HANDY, "--transcribe-worker"] + (["--cpu-only"] if cpu_only else [])
        # The worker logs to standard error. It has to go somewhere, or the worker stops when the pipe is full.
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=None if verbose else subprocess.DEVNULL)

    def ask(self, message, audio=b""):
        """Sends one request and returns (kind of answer, its content)."""
        body = json.dumps(message).encode("utf-8")
        self.process.stdin.write(struct.pack("<I", len(body)) + body + struct.pack("<I", len(audio)))
        self.process.stdin.write(audio)
        self.process.stdin.flush()
        answer = json.loads(self._read(self._length()))
        self._read(self._length())              # answers carry no audio; read the empty part anyway
        if isinstance(answer, str):             # an answer without content, such as "Ok"
            return answer, None
        (kind, content), = answer.items()
        if kind in ("Error", "BackendError"):
            self.close()
            sys.exit(f"Handy's worker answered with an error: {content}")
        return kind, content

    def _length(self):
        return struct.unpack("<I", self._read(4))[0]

    def _read(self, count):
        data = b""
        while len(data) < count:
            more = self.process.stdout.read(count - len(data))
            if not more:
                sys.exit("Handy's worker stopped without answering (run again with --verbose to see why).")
            data += more
        return data

    def close(self):
        """Closing its input is how the app tells the worker to stop."""
        try:
            self.process.stdin.close()
            self.process.wait(timeout=5)
        except (OSError, subprocess.TimeoutExpired):
            self.process.kill()


def main():
    parser = argparse.ArgumentParser(description="Transcribe WAV files with Handy's own transcription worker, "
                                                 "without starting the Handy app.")
    parser.add_argument("audio", nargs="+", help="16 kHz, one channel, 16-bit WAV files")
    parser.add_argument("--model", required=True,
                        help="a model id from Handy's catalog (looked up in Handy's models folder) or a .gguf path")
    parser.add_argument("--language", help="language code to tell the model, as the app does when the person "
                                           "speaks one language. Only passed on if the model lists it.")
    parser.add_argument("--runs", type=int, default=1, help="transcribe each file this many times and report the median time")
    parser.add_argument("--cpu-only", action="store_true", help="keep the worker off the graphics chip")
    parser.add_argument("--verbose", action="store_true", help="show the worker's own log lines and the model details")
    args = parser.parse_args()

    model = find_model(args.model)
    start = time.perf_counter()
    worker = Worker(args.cpu_only, args.verbose)
    worker.ask({"Hello": {"list_devices": False}})
    _, loaded = worker.ask({"Load": {"path": model, "backend": "Cpu" if args.cpu_only else "Auto", "device": "Auto"}})
    print(f"Loaded {os.path.basename(model)} in {time.perf_counter() - start:.2f}s "
          f"({loaded.get('backend')}, {loaded.get('device')})", flush=True)
    if args.verbose:
        print(json.dumps(loaded), file=sys.stderr)

    options = {}
    abilities = loaded.get("capabilities") or {}
    if args.language and args.language in (abilities.get("languages") or []):
        options["language"] = args.language
    # The app cuts long recordings at pauses for models that neither stream nor handle long audio.
    app_would_cut = not abilities.get("supports_streaming") and not loaded.get("supports_long_form")

    for path in args.audio:
        audio, length = read_wav(path)
        if app_would_cut and length > 40:
            print(f"{os.path.basename(path)}: {length:.0f}s is longer than 40s. The Handy app would cut it at pauses "
                  f"for this model; here it goes in whole, so the text may differ from the app's.", file=sys.stderr)
        seconds, transcript = [], None
        for _ in range(max(1, args.runs)):
            start = time.perf_counter()
            _, transcript = worker.ask({"Run": {"options": options}}, audio)
            seconds.append(time.perf_counter() - start)
        timings = transcript.get("timings") or {}
        reported = ", ".join(f"{part} {timings.get(part + '_ms', 0):.0f} ms" for part in ("mel", "encode", "decode"))
        text = " ".join((transcript.get("text") or "").split())
        print(f"{os.path.basename(path)}\t{length:.2f}s audio\t{statistics.median(seconds):.3f}s to transcribe"
              f"\tmodel reports {reported}")
        print(f"  → {text}", flush=True)
    worker.close()


if __name__ == "__main__":
    main()
