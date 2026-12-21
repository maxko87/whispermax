#!/usr/bin/env python3
"""Turns the rows written by tools/speed.py into one number per app and recording length.

    python3 tools/speed_report.py [--runs results/speed-v1/runs.jsonl] [--json out.json]

For every app and recording it takes the middle (median) time over the rounds, which is the
number that is published, and the fastest one, which shows how much of the middle time was the
Mac being busy with something else. The three recordings of a length group are then averaged.

"x real time" is the length of all fifteen recordings divided by the middle time to transcribe
them: 100 means a minute of speech takes 0.6 seconds.
"""

import argparse
import json
import os
import statistics
import sys

BENCH = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read_rows(path):
    """All lines of a runs.jsonl file."""
    with open(path, encoding="utf-8") as handle:
        return [json.loads(line) for line in handle if line.strip()]


def summarize(rows, config):
    """One entry per app that has times for every timed recording.

    Returns {name: {"app", "model", "rounds", "groups": {group: {"audio_seconds", "best",
    "median"}}, "clips": {clip: {"audio_seconds", "best", "median", "times"}},
    "average" (the mean wait over every timed recording), "times_real_time",
    "loading": {what: median seconds}, "load": [lowest, highest]}}.
    """
    groups = config["groups"]
    wanted = [clip for clips in groups.values() for clip in clips]
    summary = {}
    for name, engine in config["engines"].items():
        times, audio, loads, loading = {}, {}, [], {}
        for row in rows:
            if row.get("engine") != name:
                continue
            if row.get("kind") == "command":
                loads.append(row["load"])
                for what, seconds in row.get("loaded", []):
                    loading.setdefault(what, []).append(seconds)
            elif row.get("clip") in wanted and row.get("words"):
                times.setdefault(row["clip"], []).append(row["seconds"])
                audio[row["clip"]] = row["audio_seconds"]
        if not times or any(clip not in times for clip in wanted):
            continue
        clips = {clip: {"audio_seconds": audio[clip], "best": min(times[clip]),
                        "median": statistics.median(times[clip]), "times": sorted(times[clip])}
                 for clip in wanted}
        entry = {"app": engine["app"], "model": engine["model"],
                 "as_shipped": bool(engine.get("as_shipped")), "streamed": bool(engine.get("streamed")),
                 "includes_file_reading": bool(engine.get("includes_file_reading")),
                 "rounds": min(len(times[clip]) for clip in wanted), "clips": clips, "groups": {}}
        for group, members in groups.items():
            entry["groups"][group] = {
                "audio_seconds": statistics.mean(clips[clip]["audio_seconds"] for clip in members),
                "best": statistics.mean(clips[clip]["best"] for clip in members),
                "median": statistics.mean(clips[clip]["median"] for clip in members)}
        entry["average"] = statistics.mean(clips[clip]["median"] for clip in wanted)
        entry["times_real_time"] = (sum(clips[clip]["audio_seconds"] for clip in wanted)
                                    / sum(clips[clip]["median"] for clip in wanted))
        entry["loading"] = {what: statistics.median(seconds) for what, seconds in loading.items()}
        entry["load"] = [min(loads), max(loads)] if loads else None
        summary[name] = entry
    return summary


def wait_text(seconds):
    """A waiting time as people read it: 106 ms, 1.02 s."""
    return f"{seconds * 1000:.0f} ms" if seconds < 0.9995 else f"{seconds:.2f} s"


def table(summary, config, field="median"):
    """A Markdown table, fastest first by the 10-second group."""
    groups = list(config["groups"])
    order = sorted(summary, key=lambda name: summary[name]["groups"]["10"][field])
    lines = ["| App | Speech model | " + " | ".join(f"~{group} s" for group in groups) + " | x real time | Rounds |",
             "| --- | --- | " + " | ".join("---:" for _ in groups) + " | ---: | ---: |"]
    for name in order:
        entry = summary[name]
        cells = [wait_text(entry["groups"][group][field]) for group in groups]
        lines.append(f"| {entry['app']} | {entry['model']} | " + " | ".join(cells)
                     + f" | {entry['times_real_time']:.0f} | {entry['rounds']} |")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description="Summarize a speed run.")
    parser.add_argument("--config", default=os.path.join(BENCH, "speed.json"))
    parser.add_argument("--runs", default=os.path.join(BENCH, "results", "speed-v1", "runs.jsonl"))
    parser.add_argument("--json", help="also write the summary to this file")
    parser.add_argument("--fastest", action="store_true", help="print the fastest times instead of the middle ones")
    args = parser.parse_args()
    with open(args.config, encoding="utf-8") as handle:
        config = json.load(handle)
    summary = summarize(read_rows(args.runs), config)
    if not summary:
        sys.exit("No app has times for every recording yet.")
    print(table(summary, config, "best" if args.fastest else "median"))
    if args.json:
        with open(args.json, "w", encoding="utf-8") as handle:
            json.dump(summary, handle, indent=1)
            handle.write("\n")


if __name__ == "__main__":
    main()
