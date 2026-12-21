#!/usr/bin/env python3
"""Runs recordings through OpenWhispr (the open-source dictation app, github.com/OpenWhispr/openwhispr)
and prints the text in the same layout as `WhisperMax --transcribe`.

    python3 -I tools/openwhispr_api.py [--model ID] [--language CODE] FILE...

How it works

  The running OpenWhispr app keeps a small server for other programs on the same Mac. Its
  address and a secret for it are in ~/.openwhispr/cli-bridge.json, which the app rewrites at
  every start. This script sends the server the path of each recording (POST /v1/transcribe);
  the app reads the file itself and transcribes it with one of the speech models downloaded in
  the app, on this Mac. Nothing is sent to OpenWhispr's cloud: that route only takes local
  models and refuses when none is downloaded.

  The app has to be running, set up for on-device transcription, with a speech model downloaded
  (in its first-run setup choose "On your device", or later Settings, Speech to Text). Without
  --model the app uses the model selected in its settings. `--list` shows the models it knows.
  The script never starts the app, changes its settings, or downloads anything.

What it prints (tabs between the fields of a recording's first line)

    OpenWhispr  model openwhispr-ribbon-1
    note-01.wav	2.50s audio	0.094s to transcribe	nvidia/openwhispr-ribbon-1
      → Send me the report by three pm.

  "s to transcribe" is the wait for the app's answer: reading the file and recognizing it. The
  app reports no time of its own. The first recording after the app starts also pays for loading
  the model, so the script first sends one and a half seconds of near-silence and throws the
  answer away (--no-warm-up leaves that out).

What this is not

  The text is the speech model's own. OpenWhispr's optional clean-up model, which removes filler
  words and fixes grammar in live dictation, is not applied by this route, and the live path
  (microphone, typing into the front app) is not exercised.
"""

import argparse
import http.client
import json
import os
import struct
import sys
import tempfile
import time
import wave

BRIDGE = os.path.expanduser("~/.openwhispr/cli-bridge.json")
START = ("Open OpenWhispr (/Applications/OpenWhispr.app), choose \"On your device\" in its setup and let it "
         "download a speech model.")


def one_line(text):
    return " ".join((text or "").split())


class Bridge:
    def __init__(self):
        try:
            with open(BRIDGE, encoding="utf-8") as file:
                info = json.load(file)
            self.port, self.token = int(info["port"]), info["token"]
        except (OSError, ValueError, KeyError) as error:
            sys.exit(f"Cannot read {BRIDGE} ({error}). Is OpenWhispr running?\n{START}")

    def call(self, method, path, body=None, timeout=300):
        """One request to the app. Returns (status, parsed JSON or None)."""
        connection = http.client.HTTPConnection("127.0.0.1", self.port, timeout=timeout)
        try:
            headers = {"Authorization": "Bearer " + self.token}
            payload = None
            if body is not None:
                payload = json.dumps(body).encode("utf-8")
                headers["Content-Type"] = "application/json"
            connection.request(method, path, body=payload, headers=headers)
            response = connection.getresponse()
            raw = response.read()
            try:
                return response.status, json.loads(raw.decode("utf-8"))
            except ValueError:
                return response.status, None
        finally:
            connection.close()


def problem_of(status, answer):
    """The app's error message, whatever shape the answer has."""
    error = (answer or {}).get("error")
    if isinstance(error, dict):
        error = error.get("message") or error.get("code")
    return one_line(str(error)) if error else f"answer {status}"


def audio_seconds(path):
    try:
        with wave.open(path, "rb") as file:
            return file.getnframes() / float(file.getframerate())
    except (wave.Error, OSError, EOFError):
        return 0.0


def write_warm_up(path):
    """One and a half seconds of a faint steady signal: 16 kHz, one channel, 16-bit."""
    with wave.open(path, "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(16000)
        file.writeframes(struct.pack("<h", 328) * 24000)


def main():
    parser = argparse.ArgumentParser(description="Transcribe recordings with the running OpenWhispr app, on this Mac, "
                                                 "and print the text and time of each.")
    parser.add_argument("audio", nargs="*", help="recordings (wav, mp3, m4a and other formats the app reads)")
    parser.add_argument("--model", help="a model id from --list (default: the one selected in the app)")
    parser.add_argument("--language", help="language code to pass to the app, for example en (default: none)")
    parser.add_argument("--list", action="store_true", help="list the local speech models the app knows, and stop")
    parser.add_argument("--no-warm-up", action="store_true", help="do not send a short silent recording first")
    parser.add_argument("--timeout", type=float, default=300, help="seconds to wait for one recording")
    args = parser.parse_args()

    bridge = Bridge()
    try:
        status, models = bridge.call("GET", "/v1/transcribe/models", timeout=20)
    except OSError as error:
        sys.exit(f"OpenWhispr does not answer on port {bridge.port} ({error}). Is it running?\n{START}")
    if status != 200 or not models:
        sys.exit(f"OpenWhispr answered {problem_of(status, models)} when asked for its models.")
    models = models.get("data") or []
    if args.list:
        for model in models:
            marks = [word for word, on in (("downloaded", model.get("downloaded")), ("selected", model.get("default"))) if on]
            print(f"{model.get('provider')}/{model.get('model')}\t{', '.join(marks)}")
        return
    if not args.audio:
        parser.error("give at least one recording, or --list")
    for path in args.audio:
        if not os.path.isfile(path):
            sys.exit(f"{path}: no such file")
    wanted = args.model or next((m.get("model") for m in models if m.get("default")), None)
    chosen = next((m for m in models if m.get("model") == wanted), None)
    if not chosen:
        sys.exit("No local speech model is selected in OpenWhispr; pass --model with an id from --list.")
    if not chosen.get("downloaded"):
        sys.exit(f"The model {wanted} is not downloaded in OpenWhispr.\n{START}")
    print(f"OpenWhispr  model {wanted}", flush=True)

    def transcribe(path):
        body = {"path": os.path.abspath(path), "model": wanted}
        if args.language:
            body["language"] = args.language
        began = time.perf_counter()
        try:
            status, answer = bridge.call("POST", "/v1/transcribe", body, timeout=args.timeout)
        except OSError as error:
            status, answer = 0, {"error": str(error)}
        return status, answer, time.perf_counter() - began

    if not args.no_warm_up:
        folder = tempfile.mkdtemp(prefix="openwhispr-warm-up-")
        warm_up = os.path.join(folder, "warm-up.wav")
        try:
            write_warm_up(warm_up)
            _, _, took = transcribe(warm_up)
            print(f"Warm-up {took:.2f}s (the first recording after the app starts also loads the model)", flush=True)
        finally:
            if os.path.exists(warm_up):
                os.remove(warm_up)
            os.rmdir(folder)

    done = 0
    for path in args.audio:
        name = os.path.basename(path)
        status, answer, took = transcribe(path)
        data = (answer or {}).get("data")
        if status != 200 or not isinstance(data, dict) or "text" not in data:
            problem = problem_of(status, answer)
            # Keeps the place of this recording in the output; it has no text line, so it counts as failed.
            print(f"{name}\t0.00s audio\tfailed: {problem}", flush=True)
            print(f"{path}: {problem}", file=sys.stderr)
            continue
        done += 1
        print(f"{name}\t{audio_seconds(path):.2f}s audio\t{took:.3f}s to transcribe"
              f"\t{data.get('provider')}/{data.get('model')}")
        print(f"  → {one_line(data['text'])}", flush=True)
    if not done:
        sys.exit("OpenWhispr gave no text for any recording.")


if __name__ == "__main__":
    main()
