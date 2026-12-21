#!/usr/bin/env python3
"""Runs recordings through FluidVoice (the open-source dictation app, github.com/altic-dev/FluidVoice)
and prints the text in the same layout as `WhisperMax --transcribe`.

    python3 -I tools/fluidvoice_api.py FILE...

How it works

  FluidVoice has no command for files, but the running app has a local interface for other
  programs on the same Mac (off by default, port 47733). This script sends it the path of each
  recording (POST /v1/transcribe) and prints the answer. The app transcribes the file with the
  speech model selected in its settings and its own dictionary, the same ones it uses for
  dictation. It does not record, play sound, paste, or save the text to the app's history.

  The app has to be running, with the interface switched on. Once:

    defaults write com.FluidApp.app LocalAPIEnabled -bool true
    open -g /Applications/FluidVoice.app

  The first launch fetches the speech model if it is not on the Mac yet (Parakeet v3, in the
  folder all FluidAudio apps share) and takes about a minute to prepare it. The script never
  starts the app and never changes its settings.

What it prints (tabs between the fields of a recording's first line)

    FluidVoice 1.6.15
    note-01.wav	2.50s audio	0.094s to transcribe	Parakeet TDT v3 (Multilingual)
      → Send me the report by three pm.

  "s to transcribe" is the wait for the app's answer: reading the file and recognizing it. The
  app reports no time of its own. The model is already loaded in the running app, so loading is
  not in this time. The last field is the model name the app reports.

What this is not

  FluidVoice's optional AI clean-up (off by default) is not applied here, and the live path
  (microphone, streaming preview, typing into the front app) is not exercised.
"""

import argparse
import http.client
import json
import os
import sys
import time

HOST, PORT = "127.0.0.1", 47733
START = ("Start FluidVoice with its local interface on:\n"
         "  defaults write com.FluidApp.app LocalAPIEnabled -bool true\n"
         "  open -g /Applications/FluidVoice.app")


def one_line(text):
    return " ".join((text or "").split())


def call(method, path, body=None, timeout=300):
    """One request to the app. Returns (status, parsed JSON or None)."""
    connection = http.client.HTTPConnection(HOST, PORT, timeout=timeout)
    try:
        payload = json.dumps(body).encode("utf-8") if body is not None else None
        headers = {"Content-Type": "application/json"} if payload is not None else {}
        connection.request(method, path, body=payload, headers=headers)
        response = connection.getresponse()
        raw = response.read()
        try:
            return response.status, json.loads(raw.decode("utf-8"))
        except ValueError:
            return response.status, None
    finally:
        connection.close()


def main():
    parser = argparse.ArgumentParser(description="Transcribe recordings with the running FluidVoice app "
                                                 "and print the text and time of each.")
    parser.add_argument("audio", nargs="+", help="recordings (wav, mp3, m4a and other formats the app reads)")
    parser.add_argument("--timeout", type=float, default=300, help="seconds to wait for one recording")
    args = parser.parse_args()

    for path in args.audio:
        if not os.path.isfile(path):
            sys.exit(f"{path}: no such file")
    try:
        status, health = call("GET", "/v1/health", timeout=5)
    except OSError as error:
        sys.exit(f"FluidVoice does not answer on {HOST}:{PORT} ({error}).\n{START}")
    if status != 200 or not health:
        sys.exit(f"FluidVoice answered {status} on /v1/health.\n{START}")
    print(f"FluidVoice {health.get('version', '?')}", flush=True)

    done = 0
    for path in args.audio:
        name = os.path.basename(path)
        began = time.perf_counter()
        try:
            status, answer = call("POST", "/v1/transcribe", {"path": os.path.abspath(path)}, timeout=args.timeout)
        except OSError as error:
            status, answer = 0, {"error": str(error)}
        took = time.perf_counter() - began
        if status != 200 or not answer or "text" not in answer:
            problem = one_line((answer or {}).get("error") or f"answer {status}")
            # Keeps the place of this recording in the output; it has no text line, so it counts as failed.
            print(f"{name}\t0.00s audio\tfailed: {problem}", flush=True)
            print(f"{path}: {problem}", file=sys.stderr)
            continue
        done += 1
        seconds = (answer.get("sampleCount") or 0) / 16000
        print(f"{name}\t{seconds:.2f}s audio\t{took:.3f}s to transcribe\t{one_line(answer.get('provider'))}")
        print(f"  → {one_line(answer['text'])}", flush=True)
    if not done:
        sys.exit("FluidVoice gave no text for any recording.")


if __name__ == "__main__":
    main()
