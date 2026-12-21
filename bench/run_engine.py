#!/usr/bin/env python3
"""Runs one speech engine over every clip in a manifest and saves what it wrote.

  python3 run_engine.py ENGINE [--manifest FILE] [--engines FILE] [--results-dir DIR]
                               [--timeout SECONDS] [--repeat N] [--batch N] [--force]

ENGINE is a name from the engines file (engines.json by default). Each engine there has:

  command           a shell command that prints the transcript. These placeholders are filled in
                    for every clip, already quoted for the shell (do not add quotes around them):
                      {audio}     full path of the recording
                      {id}        the clip's id
                      {language}  the clip's language code
                    The command runs from the bench/ folder.
  transcript_regex  optional. A pattern that finds the transcript in the command's output when
                    the output holds other lines too. If the pattern has brackets, the first
                    bracketed part is the transcript. All matches are joined with spaces, so one
                    pattern can pick up a transcript printed over several lines. "^" and "$"
                    match at line starts and ends. Without it, everything printed is the transcript.
  seconds_regex     optional. A pattern whose first bracketed part is the processing time the
                    engine itself reports, in seconds. Useful when the command also spends
                    time loading a model, which the stopwatch here cannot tell apart.
  languages         optional list of language codes. Clips in other languages are skipped.
  timeout           optional number of seconds to wait for one clip (default 120).
  note              optional text for people; ignored.

Only what the command prints to standard output is read. If a tool prints its transcript to
standard error, add 2>&1 to the command.

One line is added to DIR/ENGINE.jsonl per clip:

  {"engine": ..., "clip": ..., "hypothesis": ..., "seconds": ..., "audio_seconds": ..., "date": ...}

  hypothesis      what the engine wrote
  seconds         stopwatch time of the whole command (the median when --repeat is above 1)
  engine_seconds  the time the engine reported, when seconds_regex is set (median as well)
  runs            every stopwatch time, when --repeat is above 1
  batch           how many clips shared one command, when --batch was used (see below)
  error           present, with hypothesis null, when the clip failed (crash, timeout, pattern
                  not found, recording missing)

Running the same command again continues where it stopped: clips that already have a good line
are skipped, failed ones are tried again. --force runs everything again; the newest line wins.

Several clips per command (--batch N). A tool that loads a large model spends most of a
one-clip command on loading. If it accepts several recordings at once, --batch N hands it up to
N clips per command, so the model is loaded once for all of them. The engine needs two more
settings for this:

  batch_command     like command, but with {audios}: all recordings of the batch, each quoted,
                    separated by spaces. {id} and {language} are not filled in here.
  batch_start       a pattern that finds where the tool starts printing about one recording.
                    {name} in it stands for that recording's file name. The output from there
                    up to the start of the next recording is read with transcript_regex and
                    seconds_regex, exactly as for a command with one clip.

In a batch the stopwatch cannot time one clip, so "seconds" is an even share of the whole
command. Set seconds_regex as well, so each clip gets the time the tool reported for it. A clip
the command did not get to, or whose part of the output cannot be read, is run again on its
own with the ordinary command. --repeat does not work together with --batch.
"""

import argparse
import datetime
import json
import os
import re
import shlex
import signal
import statistics
import subprocess
import sys
import time

from manifest import BENCH, DEFAULT_MANIFEST, load_manifest, read_jsonl


def fill(template, clip):
    """Puts the clip's details into a command template."""
    values = {"{audio}": os.path.join(BENCH, clip["audio"]), "{id}": clip["id"], "{language}": clip["language"]}
    for placeholder, value in values.items():
        template = template.replace(placeholder, shlex.quote(value))
    return template


def fill_batch(template, clips):
    """Puts the recordings of several clips into a batch command template."""
    audios = " ".join(shlex.quote(os.path.join(BENCH, clip["audio"])) for clip in clips)
    return template.replace("{audios}", audios)


def run_command(command, timeout):
    """Runs a shell command from bench/. Returns (what it printed, seconds taken, problem or None)."""
    start = time.perf_counter()
    # A new session lets us stop the command together with anything it started.
    process = subprocess.Popen(command, shell=True, cwd=BENCH, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
    printed = complaints = b""
    try:
        printed, complaints = process.communicate(timeout=timeout)
        seconds = time.perf_counter() - start
        problem = None if process.returncode == 0 else f"exit code {process.returncode}"
    except subprocess.TimeoutExpired:
        seconds, problem = timeout, f"no answer within {timeout:g} seconds"
    finally:
        if process.poll() is None:          # timed out, or interrupted with Ctrl-C
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            # What it had printed before it was stopped. A batch keeps the clips that were finished.
            printed, complaints = process.communicate()
    if problem and complaints.strip():
        # Shown on screen only. Error text can hold folder names, so it is not saved to the results.
        print("    " + complaints.decode("utf-8", "replace").strip()[-300:], file=sys.stderr)
    return printed.decode("utf-8", "replace"), seconds, problem


def extract_transcript(pattern, printed):
    """Pulls the transcript out of what a command printed. Returns None if the pattern is not found."""
    if pattern:
        found = [m.group(1) if m.groups() else m.group(0) for m in re.finditer(pattern, printed, re.MULTILINE)]
        if not found:
            return None
        printed = " ".join(found)
    return " ".join(printed.split())


def extract_seconds(pattern, printed):
    """Reads the time the engine reported about itself. Returns None if it is not there."""
    found = re.search(pattern, printed, re.MULTILINE)
    try:
        return float(found.group(1))
    except (AttributeError, IndexError, ValueError):
        return None


def run_clip(name, engine, clip, timeout, repeat):
    """Runs one clip `repeat` times and returns the line to save."""
    line = {"engine": name, "clip": clip["id"], "hypothesis": None, "seconds": None,
            "audio_seconds": clip["seconds"],
            "date": datetime.datetime.now().astimezone().isoformat(timespec="seconds")}
    if not os.path.exists(os.path.join(BENCH, clip["audio"])):
        return dict(line, error="recording not found")
    stopwatch, reported = [], []
    for _ in range(repeat):
        printed, seconds, problem = run_command(fill(engine["command"], clip), timeout)
        text = None if problem else extract_transcript(engine.get("transcript_regex"), printed)
        if not problem and text is None:
            problem = "transcript pattern not found in the output"
        if not problem and engine.get("seconds_regex"):
            reported.append(extract_seconds(engine["seconds_regex"], printed))
            if reported[-1] is None:
                problem = "time pattern not found in the output"
        if problem:
            return dict(line, error=problem)
        stopwatch.append(seconds)
        if line["hypothesis"] is None:
            line["hypothesis"] = text           # the text of the first run is kept
    line["seconds"] = round(statistics.median(stopwatch), 3)
    if reported:
        line["engine_seconds"] = round(statistics.median(reported), 3)
    if repeat > 1:
        line["runs"] = [round(seconds, 3) for seconds in stopwatch]
    return line


def split_batch(start_pattern, printed, clips):
    """Cuts what one batch command printed into one piece per clip, in the order of `clips`.

    The piece of a clip runs from the place where the tool starts printing about its recording
    (start_pattern, with {name} standing for the recording's file name) up to the start of the
    next clip. A clip whose start is not found gets None, and so does every clip after it.
    """
    starts, position = [], 0
    for clip in clips:
        name = re.escape(os.path.basename(clip["audio"]))
        found = re.compile(start_pattern.replace("{name}", name), re.MULTILINE).search(printed, position)
        if not found:
            break
        starts.append(found.start())
        position = found.end()
    pieces = [printed[start:end] for start, end in zip(starts, starts[1:] + [len(printed)])]
    return pieces + [None] * (len(clips) - len(pieces))


def run_batch(name, engine, clips, timeout):
    """Runs several clips with one command, so the engine loads its model once.

    Returns the lines to save, in the order of `clips`. A clip the command did not get to, or
    whose part of the output cannot be read, is run again on its own with the ordinary command,
    which also gives it an error message of its own.
    """
    present = [clip for clip in clips if os.path.exists(os.path.join(BENCH, clip["audio"]))]
    good = {}
    if present:
        printed, seconds, problem = run_command(fill_batch(engine["batch_command"], present), timeout * len(present))
        pieces = split_batch(engine["batch_start"], printed, present)
        found = sum(piece is not None for piece in pieces)
        if problem and found:
            pieces[found - 1] = None    # the command stopped early, so its last piece may be cut short
        date = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
        for clip, piece in zip(present, pieces):
            if piece is None:
                continue
            text = extract_transcript(engine.get("transcript_regex"), piece)
            reported = extract_seconds(engine["seconds_regex"], piece) if engine.get("seconds_regex") else None
            if text is None or (engine.get("seconds_regex") and reported is None):
                continue
            good[clip["id"]] = {"engine": name, "clip": clip["id"], "hypothesis": text, "seconds": None,
                                "audio_seconds": clip["seconds"], "date": date}
            if reported is not None:
                good[clip["id"]]["engine_seconds"] = round(reported, 3)
        for line in good.values():
            # The stopwatch only knows the whole command: every clip gets an even share of it.
            line.update(seconds=round(seconds / len(good), 3), batch=len(good))
    return [good.get(clip["id"]) or run_clip(name, engine, clip, timeout, 1) for clip in clips]


def main():
    parser = argparse.ArgumentParser(description="Run one speech engine over every clip in a manifest.")
    parser.add_argument("engine", help="a name from the engines file")
    parser.add_argument("--manifest", default=DEFAULT_MANIFEST, help="clip list (default: clips/manifest.jsonl)")
    parser.add_argument("--engines", default=os.path.join(BENCH, "engines.json"), help="engines file")
    parser.add_argument("--results-dir", default=os.path.join(BENCH, "results"), help="where results go")
    parser.add_argument("--timeout", type=float, help="seconds to wait for one clip")
    parser.add_argument("--repeat", type=int, default=1, help="run each clip this many times and keep the median time")
    parser.add_argument("--batch", type=int, default=1, metavar="N",
                        help="give the engine up to N clips per command, so it loads its model once "
                             "(the engine needs batch_command and batch_start)")
    parser.add_argument("--force", action="store_true", help="run clips again even if they are already done")
    args = parser.parse_args()

    with open(args.engines, encoding="utf-8") as file:
        engines = json.load(file)
    if args.engine not in engines:
        sys.exit(f"No engine called \"{args.engine}\" in {args.engines}. It has: {', '.join(engines)}")
    if not re.fullmatch(r"[\w.-]+", args.engine):
        sys.exit("Engine names may only use letters, digits, dots, dashes and underscores.")
    engine = engines[args.engine]
    timeout = args.timeout or engine.get("timeout", 120)
    batch = max(1, args.batch)
    if batch > 1 and not (engine.get("batch_command") and engine.get("batch_start")):
        sys.exit(f"--batch needs batch_command and batch_start for \"{args.engine}\" in {args.engines}.")
    if batch > 1 and args.repeat > 1:
        sys.exit("--repeat does not work together with --batch. If the tool can repeat a recording itself "
                 "(WhisperMax: --runs 3), add that to its batch_command instead.")
    clips = load_manifest(args.manifest)

    results = os.path.join(args.results_dir, args.engine + ".jsonl")
    done = set()
    if os.path.exists(results) and not args.force:
        newest = {line["clip"]: line for line in read_jsonl(results)}
        done = {clip for clip, line in newest.items() if not line.get("error")}
    wanted = engine.get("languages")
    in_language = [c for c in clips if not wanted or c["language"] in wanted]
    todo = [c for c in in_language if c["id"] not in done]
    print(f"{args.engine}: {len(todo)} to run, {len(in_language) - len(todo)} already done, "
          f"{len(clips) - len(in_language)} skipped for their language")

    failed = 0
    os.makedirs(args.results_dir, exist_ok=True)
    with open(results, "a", encoding="utf-8") as out:
        for first in range(0, len(todo), batch):
            group = todo[first:first + batch]
            if batch > 1:
                lines = run_batch(args.engine, engine, group, timeout)
            else:
                lines = [run_clip(args.engine, engine, group[0], timeout, max(1, args.repeat))]
            for number, (clip, line) in enumerate(zip(group, lines), first + 1):
                out.write(json.dumps(line, ensure_ascii=False) + "\n")
                if line.get("error"):
                    failed += 1
                    print(f"[{number}/{len(todo)}] {clip['id']}  FAILED: {line['error']}")
                else:
                    print(f"[{number}/{len(todo)}] {clip['id']}  {line['seconds']:.2f}s  {line['hypothesis']}")
            out.flush()                         # saved at once, so stopping loses at most one command
    if failed:
        sys.exit(f"{failed} clip(s) failed. Run the same command again to retry them.")


if __name__ == "__main__":
    main()
