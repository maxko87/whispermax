#!/usr/bin/env python3
"""Runs recordings through the command-line tool that ships inside the MacParakeet app.

  python3 tools/macparakeet_cli.py clip.wav [more.wav ...] [--model v3|v2] [--mode raw|clean]

MacParakeet (https://github.com/moona3k/macparakeet, tried with app 0.8.10, tool 5.1.0) has an
official tool for files, /Applications/MacParakeet.app/Contents/MacOS/macparakeet-cli. It works on
its own: the MacParakeet app does not have to run, no window opens, and no microphone or other
permission is asked for.

Why a script around it. The tool can take many recordings in one command, which loads the model
once, but then it writes one result file per recording instead of printing the text, and it never
says how long anything took. This script gives it all recordings in one command, times each one
from the progress lines the tool prints while it works, reads the result files, and prints the
same kind of lines WhisperMax prints, so the same patterns read both:

  Loaded parakeet v3 in 0.43s (...), warm-up 0.21s
  clip.wav<TAB>2.50s audio<TAB>0.101s to transcribe<TAB>convert 0.034s
    → The text.

"to transcribe" runs from the tool's first "Transcribing..." line for a recording (the model is
loaded and recognition starts) to the line that says its result file is written. It leaves out
starting the tool, loading the model and converting the audio file, like the times of the other
engines here. It is this script's stopwatch on the tool's progress lines, not a number the tool
reports: the tool reports none.

Warm-up. The first recognition after the model is loaded takes about twice as long as the ones
after it. So the tool first gets one and a half seconds of near-silence made by this script, and
its result is thrown away (WhisperMax's file mode warms up the same way). --no-warm-up leaves
that out; the first recording of the command is then the slow one.

What the tool is told, every time:

  --engine parakeet --parakeet-model v3   MacParakeet's default model (v2 is its English-only one).
  --mode raw                              MacParakeet's default: the text as the model wrote it.
                                          "--mode clean" here asks for the app's optional Clean
                                          mode: "uh", "um" and similar removed, the owner's custom
                                          words applied, spaces and capital letters tidied.
  --speaker-detection off                 Otherwise the tool also works out who speaks, which is on
                                          by default and needs more models downloaded.
  --no-history                            Otherwise every recording is saved in the owner's
                                          MacParakeet library.
  MACPARAKEET_TELEMETRY=0, DO_NOT_TRACK=1 Otherwise the tool sends a usage message to
                                          macparakeet.com for every command.

The model is not downloaded by this script. If it is missing the script stops, because the tool
would fetch about 465 MB by itself; get it with `macparakeet-cli models download parakeet-v3`.

The result files go to a folder under bench/data/ that is removed again at the end.
"""

import argparse
import json
import os
import re
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import wave

CLI = "/Applications/MacParakeet.app/Contents/MacOS/macparakeet-cli"
# Where the tool keeps its Parakeet models (the folder every app built on FluidAudio shares).
MODELS = os.path.expanduser("~/Library/Application Support/FluidAudio/Models")
MODEL_FOLDERS = {"v3": "parakeet-tdt-0.6b-v3", "v2": "parakeet-tdt-0.6b-v2"}
BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def one_line(text):
    return " ".join((text or "").split())


def write_warm_up(path):
    """One and a half seconds of a faint steady signal: 16 kHz, one channel, 16-bit."""
    with wave.open(path, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(16000)
        file.writeframes(struct.pack("<h", 328) * 24000)


def report(path, times, finished, result_file, mode):
    """Prints the two lines for one finished recording."""
    with open(result_file, encoding="utf-8") as file:
        result = json.load(file)
    text = result.get("rawTranscript")
    if mode == "clean" and result.get("cleanTranscript") is not None:
        text = result["cleanTranscript"]
    begin = times.get("recognizing") or times.get("preparing") or times["started"]
    details = []
    if "converting" in times and "preparing" in times:
        details.append(f"convert {times['preparing'] - times['converting']:.3f}s")
    if "preparing" in times and "recognizing" in times and times["recognizing"] - times["preparing"] >= 0.01:
        details.append(f"wait for model {times['recognizing'] - times['preparing']:.3f}s")
    print(f"{os.path.basename(path)}\t{(result.get('durationMs') or 0) / 1000:.2f}s audio"
          f"\t{finished - begin:.3f}s to transcribe\t{', '.join(details)}")
    print(f"  → {one_line(text)}", flush=True)


def main():
    parser = argparse.ArgumentParser(description="Transcribe recordings with MacParakeet's command-line tool, "
                                                 "all in one command, and print the text and time of each.")
    parser.add_argument("audio", nargs="+",
                        help="recordings: wav, mp3, m4a, flac, ogg, opus, or the sound of mp4, mov, mkv, webm, avi")
    parser.add_argument("--model", choices=sorted(MODEL_FOLDERS), default="v3",
                        help="Parakeet model: v3 (MacParakeet's default, 25 European languages) or v2 (English only)")
    parser.add_argument("--mode", choices=["raw", "clean"], default="raw",
                        help="raw: the text as the model wrote it (MacParakeet's default). clean: the app's Clean mode")
    parser.add_argument("--no-warm-up", action="store_true",
                        help="do not run a short silent recording first; the first recording is then slower")
    parser.add_argument("--cli", default=os.environ.get("MACPARAKEET_CLI", CLI), help="path of macparakeet-cli")
    parser.add_argument("--allow-download", action="store_true",
                        help="let the tool download the model (about 465 MB) if it is not on this Mac")
    parser.add_argument("--verbose", action="store_true", help="show the tool's own progress lines")
    args = parser.parse_args()

    if not os.path.exists(args.cli):
        sys.exit(f"{args.cli} not found. Install MacParakeet first (brew install --cask macparakeet).")
    if not args.allow_download and not os.path.isdir(os.path.join(MODELS, MODEL_FOLDERS[args.model], "Encoder.mlmodelc")):
        sys.exit(f"The Parakeet {args.model} model is not in {MODELS}. The tool would download about 465 MB by itself. "
                 f"Get it first with: {args.cli} models download parakeet-{args.model}   (or pass --allow-download)")

    # The tool skips a recording it is given twice, so it gets every recording once, in order,
    # and a recording named twice here is printed once.
    given = {}
    for path in args.audio:
        if not os.path.isfile(path):
            sys.exit(f"{path}: no such file")
        given.setdefault(os.path.realpath(path), path)
    inputs = list(given)

    os.makedirs(os.path.join(BENCH, "data"), exist_ok=True)
    folder = tempfile.mkdtemp(prefix="macparakeet-out-", dir=os.path.join(BENCH, "data"))
    warm_up = None
    if not args.no_warm_up:
        warm_up = os.path.join(folder, "warm-up.wav")
        write_warm_up(warm_up)
        inputs.insert(0, warm_up)
    command = [args.cli, "transcribe", *inputs, "--output-dir", folder, "--format", "json",
               "--engine", "parakeet", "--parakeet-model", args.model, "--mode", args.mode,
               "--speaker-detection", "off", "--no-history"]
    environment = dict(os.environ, MACPARAKEET_TELEMETRY="0", DO_NOT_TRACK="1")

    process = None

    def stop(*_):
        if process and process.poll() is None:
            process.kill()
        shutil.rmtree(folder, ignore_errors=True)
        sys.exit(1)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    done, failed, tail, code = 0, 0, [], None
    ready = None                    # seconds from starting the tool until its first recognition began
    launched = time.perf_counter()
    try:
        process = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.PIPE, text=True, encoding="utf-8", errors="replace",
                                   env=environment)
        current, times = None, {}
        for line in process.stderr:
            now = time.perf_counter()
            line = line.rstrip("\n")
            if args.verbose:
                print(f"{now - launched:8.3f}  {line}", file=sys.stderr)
            tail = (tail + [line])[-8:]
            # macOS sometimes writes a warning of its own without a line end, so the tool's next line
            # can follow it on the same line. Every line is therefore recognized by how it ends.
            number = re.search(r"\[(\d+)/\d+\] (.*)$", line)
            mark = re.search("  ([\u2192\u2717]) (.*)$", line)
            if (number and 1 <= int(number.group(1)) <= len(inputs)
                    and number.group(2) == os.path.basename(inputs[int(number.group(1)) - 1])):
                current, times = inputs[int(number.group(1)) - 1], {"started": now}
            elif current is None:
                continue
            elif line.endswith("Converting audio..."):
                times["converting"] = now
            elif line.endswith("Preparing speech model..."):
                times["preparing"] = now
            elif re.search(r"Transcribing\.\.\. \d+%$", line):
                times.setdefault("recognizing", now)
                if ready is None:
                    ready = now - launched
                    if not warm_up:
                        print(f"Loaded parakeet {args.model} in {ready:.2f}s (from starting macparakeet-cli until "
                              f"recognition of the first recording began), no warm-up", flush=True)
            elif mark:
                worked, rest = mark.group(1) == "\u2192", mark.group(2)
                if current == warm_up:
                    began = times.get("recognizing")
                    took = f"warm-up {now - began:.2f}s" if worked and began else f"warm-up failed: {one_line(rest)}"
                    print(f"Loaded parakeet {args.model} in {ready or now - launched:.2f}s (from starting "
                          f"macparakeet-cli until recognition began), {took}", flush=True)
                elif worked:
                    done += 1
                    # Printed at once, so a command that is stopped half way keeps what was finished.
                    report(given[current], times, now, rest, args.mode)
                else:
                    failed += 1
                    # Keeps the place of this recording in the output; it has no text line, so it counts as failed.
                    print(f"{os.path.basename(given[current])}\t0.00s audio\tfailed: {one_line(rest)}", flush=True)
                    print(f"{given[current]}: {rest}", file=sys.stderr)
                current = None
        code = process.wait()
    finally:
        if process and process.poll() is None:
            process.kill()
        shutil.rmtree(folder, ignore_errors=True)

    if not done:
        if not failed:
            print("\n".join(tail), file=sys.stderr)
        sys.exit(f"macparakeet-cli gave no result (exit code {code}).")


if __name__ == "__main__":
    main()
