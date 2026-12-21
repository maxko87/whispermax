#!/usr/bin/env python3
"""Runs one speech engine over every clip in a manifest and saves what it wrote.

  python3 run_engine.py ENGINE [--manifest FILE] [--engines FILE] [--results-dir DIR]
                               [--timeout SECONDS] [--repeat N] [--force]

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
  error           present, with hypothesis null, when the clip failed (crash, timeout, pattern
                  not found, recording missing)

Running the same command again continues where it stopped: clips that already have a good line
are skipped, failed ones are tried again. --force runs everything again; the newest line wins.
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


def run_command(command, timeout):
    """Runs a shell command from bench/. Returns (what it printed, seconds taken, problem or None)."""
    start = time.perf_counter()
    # A new session lets us stop the command together with anything it started.
    process = subprocess.Popen(command, shell=True, cwd=BENCH, stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
    try:
        printed, complaints = process.communicate(timeout=timeout)
        seconds = time.perf_counter() - start
        problem = None if process.returncode == 0 else f"exit code {process.returncode}"
    except subprocess.TimeoutExpired:
        printed, complaints, seconds, problem = b"", b"", timeout, f"no answer within {timeout:g} seconds"
    finally:
        if process.poll() is None:          # timed out, or interrupted with Ctrl-C
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.communicate()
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


def main():
    parser = argparse.ArgumentParser(description="Run one speech engine over every clip in a manifest.")
    parser.add_argument("engine", help="a name from the engines file")
    parser.add_argument("--manifest", default=DEFAULT_MANIFEST, help="clip list (default: clips/manifest.jsonl)")
    parser.add_argument("--engines", default=os.path.join(BENCH, "engines.json"), help="engines file")
    parser.add_argument("--results-dir", default=os.path.join(BENCH, "results"), help="where results go")
    parser.add_argument("--timeout", type=float, help="seconds to wait for one clip")
    parser.add_argument("--repeat", type=int, default=1, help="run each clip this many times and keep the median time")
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
        for number, clip in enumerate(todo, 1):
            line = run_clip(args.engine, engine, clip, timeout, max(1, args.repeat))
            out.write(json.dumps(line, ensure_ascii=False) + "\n")
            out.flush()                         # saved at once, so stopping loses at most one clip
            if line.get("error"):
                failed += 1
                print(f"[{number}/{len(todo)}] {clip['id']}  FAILED: {line['error']}")
            else:
                print(f"[{number}/{len(todo)}] {clip['id']}  {line['seconds']:.2f}s  {line['hypothesis']}")
    if failed:
        sys.exit(f"{failed} clip(s) failed. Run the same command again to retry them.")


if __name__ == "__main__":
    main()
