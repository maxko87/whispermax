#!/usr/bin/env python3
"""Times how long each app takes to turn a finished recording into text.

    python3 tools/speed.py [--rounds 5] [--engines a,b] [--out results/speed-v1]

This is the wait you feel after you stop talking: the recording is complete, the speech model
is already loaded, and the clock runs until the text is back. It is not the whole trip from
key press to pasted text; the microphone and the typing into the front app are not exercised.

How a run goes. The recordings and the commands are in speed.json. In every round each app gets
one command with all the recordings, a warm-up recording first, so its model is loaded once and
the first, slower recognition after loading is thrown away. The apps take turns within a round,
and the order turns by one place every round, so that whatever else the Mac is doing at a given
minute falls on all of them rather than on one. Each app's time for a recording is later taken
as the middle value over the rounds (tools/speed_report.py).

Every line of results/…/runs.jsonl is one recording in one round:

    {"round": 1, "engine": "…", "clip": "…", "audio_seconds": 10.6, "seconds": 0.094,
     "words": 23, "load": 3.1, "date": "…"}

"load" is the Mac's one-minute load average when that app's command started. Lines with
"kind": "command" hold the time of a whole command and the model loading times it printed.

Run it from the bench folder on a Mac that is doing as little else as possible. FluidVoice and
OpenWhispr have to be running already (see their notes in engines-fluidvoice.json and
engines-openwhispr.json); the script never starts or stops an app.
"""

import argparse
import datetime
import json
import os
import re
import shlex
import subprocess
import sys
import time

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

CLIP_LINE = re.compile(r"^([^\t\n]+)\t([0-9.]+)s audio\t(.*)$")
TEXT_LINE = re.compile(r"^\s*→ ?(.*)$")
LOADED_LINE = re.compile(r"^Loaded (.+?) in ([0-9.]+)s", re.M)


def load_manifest(path):
    """Clip id to its line of the manifest."""
    with open(path, encoding="utf-8") as handle:
        return {row["id"]: row for row in (json.loads(line) for line in handle if line.strip())}


def timed_clips(config):
    """The ids of the timed recordings, in the order they are given to every app."""
    return [clip for group in config["groups"].values() for clip in group]


def parse(output, seconds_regex):
    """Pulls one row per recording out of what a command printed.

    A recording's first line is `name<TAB>10.6s audio<TAB>…0.094s to transcribe…`, and the line
    with an arrow that follows it is the text. Returns [{"file", "audio_seconds", "seconds",
    "words"}] in the order printed.
    """
    rows = []
    for line in output.splitlines():
        clip = CLIP_LINE.match(line)
        if clip:
            took = re.search(seconds_regex, clip.group(3))
            if took:
                rows.append({"file": clip.group(1), "audio_seconds": float(clip.group(2)),
                             "seconds": float(took.group(1)), "words": None})
            continue
        text = TEXT_LINE.match(line)
        if text and rows and rows[-1]["words"] is None:
            rows[-1]["words"] = len(text.group(1).split())
    return rows


def loading_times(output):
    """The `Loaded X in 1.2s` lines of a command: [[what, seconds]]."""
    return [[what, float(seconds)] for what, seconds in LOADED_LINE.findall(output)]


def order_for_round(names, number):
    """The apps' turn order in round `number` (1-based): turned by one place per round."""
    shift = (number - 1) % len(names)
    return names[shift:] + names[:shift]


def run(command, timeout):
    """Runs one command from the bench folder. Returns (output, seconds, exit code)."""
    began = time.perf_counter()
    try:
        done = subprocess.run(command, shell=True, cwd=BENCH, stdin=subprocess.DEVNULL,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        output, code = done.stdout.decode("utf-8", "replace"), done.returncode
    except subprocess.TimeoutExpired as late:
        output, code = (late.stdout or b"").decode("utf-8", "replace"), -1
    return output, time.perf_counter() - began, code


def main():
    parser = argparse.ArgumentParser(description="Time each app on the recordings in speed.json.")
    parser.add_argument("--config", default=os.path.join(BENCH, "speed.json"))
    parser.add_argument("--manifest", default=os.path.join(BENCH, "clips", "manifest.jsonl"))
    parser.add_argument("--out", default=os.path.join(BENCH, "results", "speed-v1"))
    parser.add_argument("--rounds", type=int, default=5)
    parser.add_argument("--first-round", type=int, default=1, help="number of the first round, to add rounds to a run")
    parser.add_argument("--engines", help="comma-separated names from speed.json (default: all)")
    parser.add_argument("--timeout", type=float, default=1800, help="seconds allowed for one command")
    parser.add_argument("--stop-if-running", metavar="PROCESS",
                        help="stop before a command if a process with exactly this name is running "
                             "(for example CptHost, which runs during a Zoom meeting)")
    args = parser.parse_args()

    with open(args.config, encoding="utf-8") as handle:
        config = json.load(handle)
    manifest = load_manifest(args.manifest)
    clips = timed_clips(config)
    by_file = {os.path.basename(manifest[clip]["audio"]): clip for clip in clips}
    paths = [os.path.join(BENCH, manifest[clip]["audio"]) for clip in [config["warm_up"]] + clips]
    missing = [path for path in paths if not os.path.isfile(path)]
    if missing:
        sys.exit("Missing recordings (make them with tools/build_clips.py): " + ", ".join(missing))
    audios = " ".join(shlex.quote(path) for path in paths)

    names = list(config["engines"])
    if args.engines:
        wanted = [name.strip() for name in args.engines.split(",") if name.strip()]
        unknown = [name for name in wanted if name not in config["engines"]]
        if unknown:
            sys.exit("Not in speed.json: " + ", ".join(unknown))
        names = [name for name in names if name in wanted]

    os.makedirs(args.out, exist_ok=True)
    log = os.path.join(args.out, "runs.jsonl")
    for number in range(args.first_round, args.first_round + args.rounds):
        for name in order_for_round(names, number):
            engine = config["engines"][name]
            if number - args.first_round >= engine.get("rounds", args.rounds):
                continue
            if args.stop_if_running and subprocess.run(["pgrep", "-x", args.stop_if_running],
                                                       stdout=subprocess.DEVNULL).returncode == 0:
                sys.exit(f"{args.stop_if_running} is running; stopped before round {number} of {name}.")
            load = os.getloadavg()[0]
            date = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
            output, wall, code = run(engine["command"].replace("{audios}", audios), args.timeout)
            rows = [row for row in parse(output, engine["seconds_regex"]) if row["file"] in by_file]
            with open(log, "a", encoding="utf-8") as handle:
                handle.write(json.dumps({"kind": "command", "round": number, "engine": name, "wall_seconds": round(wall, 3),
                                         "exit": code, "loaded": loading_times(output), "load": round(load, 2),
                                         "date": date}) + "\n")
                for row in rows:
                    handle.write(json.dumps({"round": number, "engine": name, "clip": by_file[row["file"]],
                                             "audio_seconds": row["audio_seconds"], "seconds": row["seconds"],
                                             "words": row["words"], "load": round(load, 2), "date": date}) + "\n")
            empty = sum(1 for row in rows if not row["words"])
            problem = ""
            if code != 0 or len(rows) != len(clips) or empty:
                problem = f"  PROBLEM: exit {code}, {len(rows)} of {len(clips)} recordings timed, {empty} without text"
                with open(os.path.join(args.out, f"problem-round{number}-{name}.txt"), "w", encoding="utf-8") as handle:
                    handle.write(output)
            total = sum(row["seconds"] for row in rows)
            print(f"round {number}  {name:28s} {total:7.2f}s for {len(rows)} recordings, command {wall:6.1f}s, "
                  f"load {load:5.1f}{problem}", flush=True)


if __name__ == "__main__":
    main()
