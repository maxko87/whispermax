#!/usr/bin/env python3
"""Builds the real test clip set from public speech datasets.

It picks clips (always the same ones: every random choice starts from the seed 2026), converts
them to 16 kHz mono 16-bit WAV in clips/<set>/, and writes clips/manifest.jsonl and
clips/SOURCES.md. Run it from the bench/ folder:

    python3 -I tools/build_clips.py            # no network: works from what is in data/raw/
    python3 -I tools/build_clips.py --fetch    # also downloads any raw file that is missing
    python3 -I tools/build_clips.py --only fleurs,edacc    # try some sets; writes no manifest

`-I` matters: the script reads downloaded files, and with -I Python does not load code from the
current folder or from environment variables. Only the standard library, curl and ffmpeg are
used. No audio is played.

What is taken (about 170 clips)

  dictation    hey-lemon/streaming-dictation-asr: 20 quiet, 5 with a fan running, 5 whispered,
               under 60 seconds where possible. The reference is what the reader really said
               (the script with the dataset's confirmed corrections applied); the script itself
               is kept in the extra field "script".
  librispeech  LibriSpeech test-clean and test-other, 10 clips each, 3 to 30 seconds, with the
               punctuated text from LibriSpeech-PC in the extra field "text_formatted".
  fleurs       FLEURS test split, 20 English (en_us) and 20 Russian (ru_ru) clips, 3 to 30
               seconds, each a different sentence. The reference is the raw transcription.
  earnings22   distil-whisper/earnings22 (chunked), 25 clips of 5 to 20 seconds, each from a
               different earnings call.
  edacc        edinburghcstr/edacc test split, 15 clips of 5 to 30 seconds, each from a
               different speaker.

Where the raw files come from

  Whole files (the dictation set, the LibriSpeech-PC manifests, the FLEURS archives) are
  downloaded once into data/raw/<set>/. Of the dictation set only the 30 chosen recordings are
  downloaded, since its metadata already gives every length.

  LibriSpeech, Earnings22 and EdAcc are stored on Hugging Face as Parquet files, which the
  standard library cannot read, so their clips are fetched through the Hugging Face dataset
  viewer (https://datasets-server.huggingface.co/rows), a few rows at a time: the rows of a
  split are visited in a fixed shuffled order and a row is kept when it passes the rules above
  (see viewer_pick). Every answer of the viewer and every audio file fetched that way is kept
  in data/raw/<set>/rows/ and data/raw/<set>/audio/, so a later run without --fetch walks the
  same rows and makes the same choice. The viewer refuses clients that ask too fast, so the
  script waits 8 seconds between requests to it; a full --fetch takes about 20 minutes.

Downloads use curl with a plain user agent and no account. While a Zoom meeting is running
(the process CptHost exists) they are limited to 4 MB per second.
"""

import argparse
import csv
import hashlib
import json
import os
import random
import re
import shutil
import subprocess
import sys
import tarfile
import time
import urllib.parse
import wave

TOOLS = os.path.dirname(os.path.abspath(__file__))
BENCH = os.path.dirname(TOOLS)
RAW = os.path.join(BENCH, "data", "raw")
CLIPS = os.path.join(BENCH, "clips")
DOWNLOAD_LOG = os.path.join(BENCH, "data", "downloads.tsv")

SEED = 2026
USER_AGENT = "curl/8"
FFMPEG = "/opt/homebrew/bin/ffmpeg" if os.path.exists("/opt/homebrew/bin/ffmpeg") else (shutil.which("ffmpeg") or "ffmpeg")

HUB = "https://huggingface.co"
VIEWER = "https://datasets-server.huggingface.co"
ALLOWED_HOSTS = (HUB + "/", VIEWER + "/", "https://www.openslr.org/")

# The exact versions of the Hugging Face repositories the whole files are taken from.
LEMON_REPO, LEMON_REVISION = "hey-lemon/streaming-dictation-asr", "1aa347ee84acd5f8c83e8d0e23532c2e170062b6"
FLEURS_REPO, FLEURS_REVISION = "google/fleurs", "70bb2e84b976b7e960aa89f1c648e09c59f894dd"
FLEURS_SHA256 = {
    "en_us": "d9c2e37b41aacd41bc283554a0a82b5476b36887049774ecb2819dcaaa55a356",
    "ru_ru": "8a0d6a0d23c3421f50c575bcf65d875cd19dadae2f7cabb415024f81b65178b1",
}
LIBRISPEECH_PC_URL = "https://www.openslr.org/resources/145/manifests.tar.gz"

FETCH = False          # set by --fetch: may the script download what is missing?


# ----------------------------------------------------------------------------------------------
# Downloading
# ----------------------------------------------------------------------------------------------

def zoom_meeting_running():
    """True while a Zoom meeting is open (Zoom runs a process called CptHost during meetings)."""
    return subprocess.run(["pgrep", "-x", "CptHost"], stdout=subprocess.DEVNULL).returncode == 0


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as data:
        for block in iter(lambda: data.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def download(url, target, sha256=None):
    """Makes sure `target` exists, downloading it from `url` with curl if --fetch was given."""
    if os.path.exists(target):
        return target
    if not FETCH:
        raise SystemExit(f"Missing raw file: {os.path.relpath(target, BENCH)}\nRun again with --fetch to download it.")
    if not url.startswith(ALLOWED_HOSTS):
        raise SystemExit(f"Refusing to download from an unexpected address: {url[:120]}")
    os.makedirs(os.path.dirname(target), exist_ok=True)
    part = target + ".part"
    from_viewer = url.startswith(VIEWER + "/")
    for attempt in range(1, 5):
        if from_viewer:
            wait_for_viewer()
        command = ["curl", "-q", "--fail", "--silent", "--show-error", "--location",
                   "--proto", "=https", "--proto-redir", "=https", "--user-agent", USER_AGENT,
                   "--retry", "0" if from_viewer else "3", "--retry-delay", "3", "--connect-timeout", "30",
                   "--speed-limit", "1024", "--speed-time", "90", "--max-time", "7200",
                   "--write-out", "%{http_code}"]
        limited = zoom_meeting_running()
        if limited:
            command += ["--limit-rate", "4M"]
        command += ["--output", part, url]
        started = time.time()
        done = subprocess.run(command, stdout=subprocess.PIPE, universal_newlines=True)
        if done.returncode == 0:
            break
        if os.path.exists(part):
            os.remove(part)
        if done.stdout.strip() == "429" and attempt < 4:         # "too many requests": wait, then try again
            print(f"The server asked us to slow down; waiting {VIEWER_PAUSE_AFTER_429 // 60} minutes.", flush=True)
            time.sleep(VIEWER_PAUSE_AFTER_429)
            continue
        raise DownloadFailed(f"curl failed (code {done.returncode}, HTTP {done.stdout.strip()}) for {url.split('?')[0]}")
    size = os.path.getsize(part)
    if sha256 and sha256_of(part) != sha256:
        os.remove(part)
        raise SystemExit(f"Checksum mismatch for {url}; the file was deleted.")
    os.replace(part, target)
    shown = url if url.startswith(VIEWER + "/rows?") else url.split("?")[0]     # drop signatures
    with open(DOWNLOAD_LOG, "a", encoding="utf-8") as log:
        log.write("\t".join([time.strftime("%Y-%m-%dT%H:%M:%S"), os.path.relpath(target, BENCH), str(size),
                             f"{time.time() - started:.1f}s", "4M limit" if limited else "no limit", shown]) + "\n")
    return target


# The dataset viewer answers "429 too many requests" after a few dozen requests in a short time
# (it happened after about 40 in one minute). So requests to it are spaced out, and after a 429
# the script waits before it tries again.
VIEWER_SECONDS_BETWEEN_REQUESTS = 8
VIEWER_PAUSE_AFTER_429 = 300
_last_viewer_request = [0.0]


def wait_for_viewer():
    pause = _last_viewer_request[0] + VIEWER_SECONDS_BETWEEN_REQUESTS - time.time()
    if pause > 0:
        time.sleep(pause)
    _last_viewer_request[0] = time.time()


class DownloadFailed(Exception):
    pass


# ----------------------------------------------------------------------------------------------
# Archives: listed first, never unpacked blindly
# ----------------------------------------------------------------------------------------------

def tar_listing(path):
    """Returns {entry name: size} for the plain files in a .tar.gz, without unpacking anything.

    The whole archive is refused if any entry has an absolute path or a ".." part.
    """
    cache = path + ".list.json"
    if os.path.exists(cache) and os.path.getmtime(cache) >= os.path.getmtime(path):
        with open(cache, encoding="utf-8") as saved:
            return json.load(saved)
    files = {}
    with tarfile.open(path, "r:gz") as archive:
        for entry in archive:
            for name in (entry.name, entry.linkname or ""):
                if name.startswith(("/", "\\")) or ".." in re.split(r"[/\\]", name) or re.match(r"^[A-Za-z]:", name):
                    raise SystemExit(f"Refusing {path}: unsafe entry {name!r}")
            if entry.isfile():
                files[entry.name] = entry.size
    with open(cache, "w", encoding="utf-8") as saved:
        json.dump(files, saved)
    return files


def tar_take(path, wanted):
    """Copies single files out of a .tar.gz. `wanted` maps an entry name to the file to write.

    The bytes are copied by this script to the path it chose itself, so nothing in the archive
    (names, links, permissions) decides where a file ends up.
    """
    missing = {name: target for name, target in wanted.items() if not os.path.exists(target)}
    if not missing:
        return
    tar_listing(path)                                            # refuses unsafe archives
    with tarfile.open(path, "r:gz") as archive:
        for entry in archive:
            if entry.name in missing and entry.isfile():
                target = missing.pop(entry.name)
                os.makedirs(os.path.dirname(target), exist_ok=True)
                with archive.extractfile(entry) as source, open(target + ".part", "wb") as out:
                    shutil.copyfileobj(source, out)
                os.replace(target + ".part", target)
                if not missing:
                    break
    if missing:
        raise SystemExit(f"{path}: entries not found: {sorted(missing)[:5]}")


# ----------------------------------------------------------------------------------------------
# Audio
# ----------------------------------------------------------------------------------------------

def to_wav(source, kind, target):
    """Converts one audio file to 16 kHz mono 16-bit WAV and returns its length in seconds.

    `kind` is the format the file is supposed to have ("wav" or "flac"). ffmpeg is told to read
    exactly that and nothing but local files, so a download cannot make it open anything else.
    """
    os.makedirs(os.path.dirname(target), exist_ok=True)
    subprocess.run([FFMPEG, "-nostdin", "-hide_banner", "-loglevel", "error", "-y",
                    "-protocol_whitelist", "file", "-f", kind, "-i", source,
                    "-map", "0:a:0", "-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
                    "-map_metadata", "-1", "-bitexact", "-f", "wav", target], check=True)
    return wav_seconds(target)


def wav_seconds(path):
    with wave.open(path) as sound:
        return sound.getnframes() / sound.getframerate()


def clip_path(folder, clip_id):
    return os.path.join(CLIPS, folder, clip_id + ".wav")


def empty_clip_folder(folder):
    """Removes the WAVs of an earlier run so the folder holds exactly the chosen clips."""
    path = os.path.join(CLIPS, folder)
    os.makedirs(path, exist_ok=True)
    for name in os.listdir(path):
        if name.endswith(".wav"):
            os.remove(os.path.join(path, name))


def shuffled(items):
    """A copy of `items` in a random order that is the same on every run."""
    items = list(items)
    random.Random(SEED).shuffle(items)
    return items


def line(clip_id, folder, text, language, tags, seconds, source, license_name, original_id, **extra):
    row = {"id": clip_id, "audio": f"clips/{folder}/{clip_id}.wav", "text": text, "language": language,
           "tags": tags, "seconds": round(seconds, 2), "source": source, "license": license_name,
           "original_id": original_id}
    row.update(extra)
    return row


def safe_name(value, pattern):
    """Values from downloaded files end up in file names and addresses: only plain ones pass."""
    if not isinstance(value, str) or not re.fullmatch(pattern, value) or ".." in value:
        raise SystemExit(f"Unexpected value in a downloaded file: {value!r}")
    return value


# ----------------------------------------------------------------------------------------------
# The Hugging Face dataset viewer: a few rows at a time
# ----------------------------------------------------------------------------------------------

AUDIO_KINDS = {"audio/wav": "wav", "audio/flac": "flac"}


def viewer_rows(folder, dataset, config, split, first, length, total, refresh=False):
    """Returns rows `first` to `first + length - 1` of a split, from data/raw/<folder>/rows/ or from the viewer."""
    name = f"{config}-{split}-{first:06d}" + ("" if length == 1 else f"-{length}rows")
    target = os.path.join(RAW, folder, "rows", name + ".json")
    if refresh and os.path.exists(target):
        os.remove(target)
    query = urllib.parse.urlencode({"dataset": dataset, "config": config, "split": split,
                                    "offset": first, "length": length})
    download(f"{VIEWER}/rows?{query}", target)
    with open(target, encoding="utf-8") as saved:
        page = json.load(saved)
    numbers = [row.get("row_idx") for row in page.get("rows", [])]
    if page.get("num_rows_total") != total or numbers != list(range(first, first + length)):
        raise SystemExit(f"{target}: not the rows that were asked for (has the dataset changed?)")
    return [row["row"] for row in page["rows"]]


def viewer_audio(folder, config, split, offset, row, fresh_row):
    """Returns (path, kind) of the audio of a row, downloading it if needed.

    The address in a row answer is signed and stops working after a while. If the download
    fails, `fresh_row()` asks for the row again and the new address is tried once.
    """
    for attempt in (1, 2):
        cell = row["audio"][0]
        kind = AUDIO_KINDS.get(cell.get("type"))
        if kind is None or not str(cell.get("src", "")).startswith(VIEWER + "/"):
            raise SystemExit(f"{folder} row {offset}: unexpected audio entry {str(cell)[:160]}")
        target = os.path.join(RAW, folder, "audio", f"{config}-{split}-{offset:06d}.{kind}")
        try:
            return download(cell["src"], target), kind
        except DownloadFailed:
            if attempt == 2:
                raise
            row = fresh_row()


def viewer_pick(folder, dataset, config, split, total, want, shortest, longest, text_field,
                make_id, distinct=None, worth_a_look=None, page=1):
    """Walks a split in a fixed shuffled order and keeps the first `want` rows that fit.

    The split is cut into pages of `page` rows in a row (one request to the viewer each; 100 is
    the most it gives). Pages are visited in shuffled order, the rows of a page are tried in
    shuffled order, and at most one row is kept per page so the clips spread over the split.
    With page=1 this is simply: rows in shuffled order.

    A row fits if its text is not empty (a text of nothing but notes such as <NO-SPEECH> counts
    as empty), its audio is `shortest` to `longest` seconds long and, when `distinct` names a
    field (the call, the speaker), no kept row has the same value yet. `worth_a_look(row)` may
    rule a row out from its other fields, to save downloading its audio. Returns a list of
    (offset, row, clip id, seconds); the converted WAV of each is already in place.
    """
    kept, seen = [], set()
    for first in shuffled(range(0, total, page)):
        if len(kept) == want:
            break
        length = min(page, total - first)
        rows = viewer_rows(folder, dataset, config, split, first, length, total)
        for index in shuffled(range(length)):
            offset, row = first + index, rows[index]
            text = row.get(text_field)
            if not isinstance(text, str) or not re.sub(r"<[^>]*>", " ", text).strip():   # empty, or only <notes>
                continue
            if distinct and row.get(distinct) in seen:
                continue
            if worth_a_look and not worth_a_look(row):
                continue

            def fresh_row(index=index, first=first, length=length):
                return viewer_rows(folder, dataset, config, split, first, length, total, refresh=True)[index]

            source, kind = viewer_audio(folder, config, split, offset, row, fresh_row)
            clip_id = make_id(offset, row)
            seconds = to_wav(source, kind, clip_path(folder, clip_id))
            if not shortest <= seconds <= longest:
                os.remove(clip_path(folder, clip_id))
                continue
            if distinct:
                seen.add(row.get(distinct))
            kept.append((offset, row, clip_id, seconds))
            break
    if len(kept) < want:
        raise SystemExit(f"{folder}: only {len(kept)} of {want} clips found")
    return kept


# ----------------------------------------------------------------------------------------------
# 1. Dictation-style messages
# ----------------------------------------------------------------------------------------------

def lemon_file(path):
    safe_name(path, r"[A-Za-z0-9._/-]+")
    return download(f"{HUB}/datasets/{LEMON_REPO}/resolve/{LEMON_REVISION}/{path}", os.path.join(RAW, "dictation", path))


def what_was_said(clip, decision):
    """The script with the confirmed corrections applied: the words the reader really spoke.

    The dataset keeps, per recording, the script as a list of words, a list of proposed edits
    (a word inserted before position `at`, or the word at `at` replaced or dropped), and which
    edits a person accepted, or a full replacement text. This follows the dataset's own
    paper/analysis/verbatim.ts.
    """
    if decision.get("override") is not None:
        return decision["override"]
    inserted, changed = {}, {}
    for number, edit in enumerate(clip["proposals"]):
        if not decision["accepted"].get(str(number)):
            continue
        if edit["type"] == "ins":
            inserted.setdefault(edit["at"], []).append(edit["words"])
        else:
            changed[edit["at"]] = edit
    words = []
    for position in range(len(clip["script"]) + 1):
        words.extend(inserted.get(position, []))
        if position == len(clip["script"]):
            break
        edit = changed.get(position)
        if edit and edit["type"] == "del":
            continue
        words.append(edit["words"] if edit and edit["type"] == "sub" else clip["script"][position])
    return " ".join(words)


def build_dictation():
    folder, source, license_name = "dictation", LEMON_REPO, "CC BY 4.0"
    lemon_file("README.md")
    with open(lemon_file("data/metadata.csv"), encoding="utf-8", newline="") as table:
        recordings = list(csv.DictReader(table))
    with open(lemon_file("data/verbatim/draft.json"), encoding="utf-8") as saved:
        drafts = {clip["id"]: clip for clip in json.load(saved)["clips"]}
    with open(lemon_file("data/verbatim/decisions.json"), encoding="utf-8") as saved:
        decisions = json.load(saved)

    empty_clip_folder(folder)
    lines, used_scripts = [], set()
    # The no-speech clips (set "nonspeech") are not taken.
    for group, tag, want in (("en-dictation", "quiet", 20), ("en-dictation-noise", "fan", 5),
                             ("en-dictation-whisper", "whisper", 5)):
        candidates = []
        for recording in sorted(recordings, key=lambda r: r["file_name"]):
            name = recording["file_name"][:-len(".wav")]
            decision = decisions.get(name)
            if recording["set"] != group or name not in drafts or not decision or not decision.get("reviewed"):
                continue
            said = what_was_said(drafts[name], decision)
            if said.strip() and float(recording["duration_s"]) >= 3:
                candidates.append((recording, said))
        # Clips under a minute first; longer ones only if there are not enough.
        short = [c for c in candidates if float(c[0]["duration_s"]) < 60]
        long = [c for c in candidates if float(c[0]["duration_s"]) >= 60]
        taken = 0
        for recording, said in shuffled(short) + shuffled(long):
            if taken == want:
                break
            if recording["script"] in used_scripts:              # the same script read in another condition
                continue
            file_name = safe_name(recording["file_name"], group + r"/[A-Za-z0-9._-]+\.wav")
            clip_id = "dict-" + os.path.basename(file_name)[:-len(".wav")]
            seconds = to_wav(lemon_file("data/" + file_name), "wav", clip_path(folder, clip_id))
            lines.append(line(clip_id, folder, said, "en", ["dictation", tag], seconds, source, license_name,
                              file_name, script=recording["script"]))
            used_scripts.add(recording["script"])
            taken += 1
        if taken < want:
            raise SystemExit(f"dictation: only {taken} of {want} {tag} clips found")
    return lines


# ----------------------------------------------------------------------------------------------
# 2. LibriSpeech test-clean and test-other, with LibriSpeech-PC text
# ----------------------------------------------------------------------------------------------

def librispeech_pc_text():
    """Returns {utterance id: punctuated and capitalized text} for the two test sets."""
    folder = os.path.join(RAW, "librispeech-pc")
    archive = download(LIBRISPEECH_PC_URL, os.path.join(folder, "manifests.tar.gz"))
    entries = tar_listing(archive)
    wanted = {}
    for subset in ("test-clean", "test-other"):
        matches = [name for name in entries if os.path.basename(name) == subset + ".json"]
        if len(matches) != 1:
            raise SystemExit(f"{archive}: expected one {subset}.json, found {matches}")
        wanted[matches[0]] = os.path.join(folder, "extracted", subset + ".json")
    tar_take(archive, wanted)
    formatted = {}
    for path in wanted.values():
        with open(path, encoding="utf-8") as manifest:
            for row in manifest:
                if row.strip():
                    item = json.loads(row)
                    utterance = os.path.splitext(os.path.basename(item["audio_filepath"]))[0]
                    formatted[utterance] = item["text"]
    return formatted


def build_librispeech():
    folder, dataset, license_name = "librispeech", "openslr/librispeech_asr", "CC BY 4.0"
    formatted = librispeech_pc_text()
    empty_clip_folder(folder)
    lines = []
    for config, total in (("clean", 2620), ("other", 2939)):
        def make_id(offset, row, config=config):
            return f"ls-{config}-" + safe_name(row["id"], r"\d+-\d+-\d+")
        for offset, row, clip_id, seconds in viewer_pick(folder, dataset, config, "test", total, 10, 3, 30,
                                                         "text", make_id):
            extra = {"text_formatted": formatted[row["id"]]} if row["id"] in formatted else {}
            lines.append(line(clip_id, folder, row["text"], "en", ["read", config], seconds,
                              f"{dataset} (test-{config})", license_name, row["id"], **extra))
    return lines


# ----------------------------------------------------------------------------------------------
# 3. FLEURS, English and Russian
# ----------------------------------------------------------------------------------------------

def build_fleurs():
    folder, license_name = "fleurs", "CC BY 4.0"
    empty_clip_folder(folder)
    lines = []
    for config, language in (("en_us", "en"), ("ru_ru", "ru")):
        raw = os.path.join(RAW, "fleurs-" + config)
        base = f"{HUB}/datasets/{FLEURS_REPO}/resolve/{FLEURS_REVISION}/data/{config}"
        table = download(f"{base}/test.tsv", os.path.join(raw, "test.tsv"))
        archive = download(f"{base}/audio/test.tar.gz", os.path.join(raw, "test.tar.gz"), sha256=FLEURS_SHA256[config])
        entries = tar_listing(archive)
        # test.tsv has no header. Columns: sentence id, file name, raw transcription (cased and
        # punctuated), normalized transcription, the same split into characters, number of
        # samples at 16 kHz, speaker gender.
        candidates = []
        with open(table, encoding="utf-8", newline="") as rows:
            for row in csv.reader(rows, delimiter="\t", quoting=csv.QUOTE_NONE):
                if len(row) != 7:
                    raise SystemExit(f"{table}: a line with {len(row)} columns instead of 7")
                sentence, file_name, text, seconds = row[0], row[1], row[2], int(row[5]) / 16000
                if text.strip() and 3 <= seconds <= 30 and f"test/{file_name}" in entries:
                    candidates.append((file_name, sentence, text))
        taken, sentences = [], set()
        for file_name, sentence, text in shuffled(sorted(candidates)):
            if len(taken) == 20:
                break
            if sentence in sentences:                            # the same sentence read by someone else
                continue
            sentences.add(sentence)
            taken.append((safe_name(file_name, r"[0-9]+\.wav"), sentence, text))
        if len(taken) < 20:
            raise SystemExit(f"fleurs {config}: only {len(taken)} of 20 clips found")
        tar_take(archive, {f"test/{name}": os.path.join(raw, "extracted", name) for name, _, _ in taken})
        for file_name, sentence, text in taken:
            clip_id = f"fleurs-{language}-" + file_name[:-len(".wav")]
            seconds = to_wav(os.path.join(raw, "extracted", file_name), "wav", clip_path(folder, clip_id))
            lines.append(line(clip_id, folder, text, language, ["read"], seconds, f"{FLEURS_REPO} ({config}, test)",
                              license_name, f"{config}/test/{file_name}", sentence_id=sentence))
    return lines


# ----------------------------------------------------------------------------------------------
# 4. Earnings22
# ----------------------------------------------------------------------------------------------

def build_earnings22():
    folder, dataset, license_name = "earnings22", "distil-whisper/earnings22", "CC BY-SA 4.0"
    empty_clip_folder(folder)

    def make_id(offset, row):
        # A call is usually a number ("4483589"), sometimes a name ("2020-03-...-Results-Call").
        return "e22-" + safe_name(row["file_id"], r"[A-Za-z0-9_.-]+") + "-" + safe_name(row["segment_id"], r"\d+")

    lines = []
    for offset, row, clip_id, seconds in viewer_pick(folder, dataset, "chunked", "test", 57391, 25, 5, 20,
                                                     "transcription", make_id, distinct="file_id",
                                                     worth_a_look=lambda row: 5 <= row["end_ts"] - row["start_ts"] <= 20):
        lines.append(line(clip_id, folder, row["transcription"], "en", ["spontaneous", "earnings"], seconds,
                          f"{dataset} (chunked, test)", license_name, f"{row['file_id']}/{row['segment_id']}",
                          call=row["file_id"], source_row=offset))
    return lines


# ----------------------------------------------------------------------------------------------
# 5. EdAcc
# ----------------------------------------------------------------------------------------------

def build_edacc():
    folder, dataset, license_name = "edacc", "edinburghcstr/edacc", "CC BY-SA 4.0"
    empty_clip_folder(folder)

    def make_id(offset, row):
        speaker = safe_name(row["speaker"], r"EDACC-C\d+-[A-Z]")
        return f"edacc-{speaker[len('EDACC-'):].lower()}-{offset:04d}"

    lines = []
    # The rows do not say how long the audio is, and most are a few words only. Rows of fewer than
    # 10 words (almost never 5 seconds long) or more than 120 are skipped without downloading.
    # So are rows the dataset marks as not to be scored.
    def worth_a_look(row):
        return 10 <= len(row["text"].split()) <= 120 and "IGNORE_TIME_SEGMENT_IN_SCORING" not in row["text"]

    for offset, row, clip_id, seconds in viewer_pick(folder, dataset, "default", "test", 9289, 15, 5, 30,
                                                     "text", make_id, distinct="speaker", page=100,
                                                     worth_a_look=worth_a_look):
        lines.append(line(clip_id, folder, row["text"], "en", ["accented", "conversation"], seconds,
                          f"{dataset} (test)", license_name, f"test/{offset}",
                          speaker=row["speaker"], accent=row["accent"], source_row=offset))
    return lines


# ----------------------------------------------------------------------------------------------
# Writing the manifest and SOURCES.md
# ----------------------------------------------------------------------------------------------

SETS = {"dictation": build_dictation, "librispeech": build_librispeech, "fleurs": build_fleurs,
        "earnings22": build_earnings22, "edacc": build_edacc}

SOURCES = """# Where the clips come from

The clips listed in `manifest.jsonl` are taken from public speech datasets. The audio itself is
not stored in this repository; `tools/build_clips.py --fetch` downloads the originals into
`data/raw/` and rebuilds the same clips (every random choice starts from the seed 2026). The
audio is only converted to 16 kHz mono 16-bit WAV. The reference texts are copied unchanged,
except for the dictation set, where the section below says how `text` is put together.

| Set | Clips | Dataset | Licence |
| --- | --- | --- | --- |
| `clips/dictation/` | {dictation} | Streaming Dictation ASR (hey-lemon) | CC BY 4.0 |
| `clips/librispeech/` | {librispeech} | LibriSpeech test-clean and test-other, with LibriSpeech-PC text | CC BY 4.0 |
| `clips/fleurs/` | {fleurs} | FLEURS, English (en_us) and Russian (ru_ru) test splits | CC BY 4.0 |
| `clips/earnings22/` | {earnings22} | Earnings-22, chunked version | CC BY-SA 4.0 |
| `clips/edacc/` | {edacc} | The Edinburgh International Accents of English Corpus (EdAcc) | CC BY-SA 4.0 |

{total} clips in all.

## Streaming Dictation ASR

- Clips: {dictation} ({dictation_detail}).
- From: https://huggingface.co/datasets/hey-lemon/streaming-dictation-asr at revision `{lemon_revision}`.
- Licence: CC BY 4.0, https://creativecommons.org/licenses/by/4.0/
- Attribution: Harras Mansoor, Muhammad Wisal, Hassan Bhatti and Masood Shakir, "Beyond Word
  Error Rate: A Failure Taxonomy of Streaming Dictation ASR", 2026, https://arxiv.org/abs/2611.16919
- Changes: `text` is what the reader really said, put together from the dataset's
  `data/verbatim/draft.json` and `decisions.json` in the same way as the dataset's own
  `paper/analysis/verbatim.ts`. The script the reader was given is kept in the field `script`.
  The dataset's no-speech clips are not used.

## LibriSpeech and LibriSpeech-PC

- Clips: {librispeech} ({librispeech_detail}).
- Audio and `text` from: https://huggingface.co/datasets/openslr/librispeech_asr (configs `clean`
  and `other`, split `test`), a copy of https://www.openslr.org/12 (test-clean and test-other).
- `text_formatted` from: LibriSpeech-PC, https://www.openslr.org/145 (`manifests.tar.gz`).
- Licence: CC BY 4.0 for both, https://creativecommons.org/licenses/by/4.0/
- Attribution: Vassil Panayotov, Guoguo Chen, Daniel Povey and Sanjeev Khudanpur, "Librispeech:
  an ASR corpus based on public domain audio books", ICASSP 2015. A. Meister, M. Novikov,
  N. Karpov, E. Bakhturina, V. Lavrukhin and B. Ginsburg, "LibriSpeech-PC: Benchmark for
  Evaluation of Punctuation and Capitalization Capabilities of end-to-end ASR Models", 2023,
  https://arxiv.org/abs/2310.02943 (made available by NVIDIA Corporation).
- Changes: FLAC converted to WAV.

## FLEURS

- Clips: {fleurs} ({fleurs_detail}).
- From: https://huggingface.co/datasets/google/fleurs at revision `{fleurs_revision}`
  (`data/en_us/` and `data/ru_ru/`: `test.tsv` and `audio/test.tar.gz`).
- Licence: CC BY 4.0, https://creativecommons.org/licenses/by/4.0/
- Attribution: Alexis Conneau, Min Ma, Simran Khanuja, Yu Zhang, Vera Axelrod, Siddharth Dalmia,
  Jason Riesa, Clara Rivera and Ankur Bapna, "FLEURS: Few-shot Learning Evaluation of Universal
  Representations of Speech", 2022, https://arxiv.org/abs/2205.12446
- Changes: none to the text; `text` is the raw (cased, punctuated) transcription.

## Earnings-22

- Clips: {earnings22} ({earnings22_detail}).
- From: https://huggingface.co/datasets/distil-whisper/earnings22 (config `chunked`, split `test`),
  a cut-up copy of Earnings-22 by Rev.com, https://github.com/revdotcom/speech-datasets
- Licence: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/ (the licence of the
  original Earnings-22 release; the Hugging Face copy does not state one itself).
- Attribution: Miguel Del Rio, Peter Ha, Quinten McNamara, Corey Miller and Shipra Chandra,
  "Earnings-22: A Practical Benchmark for Accents in the Wild", 2022, https://arxiv.org/abs/2203.15591
- Changes: none to the text. Under this licence, these clips and their texts may only be
  passed on under the same licence.

## EdAcc

- Clips: {edacc} ({edacc_detail}).
- From: https://huggingface.co/datasets/edinburghcstr/edacc (split `test`).
- Licence: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/
- Attribution: Ramon Sanabria, Nikolay Bogoychev, Nina Markl, Andrea Carmantini, Ondrej Klejch
  and Peter Bell, "The Edinburgh International Accents of English Corpus: Towards the
  Democratization of English ASR", ICASSP 2023.
- Changes: audio resampled to 16 kHz; none to the text. Under this licence, these clips and
  their texts may only be passed on under the same licence.
"""


def write_sources(lines):
    def of(folder, tag=None, language=None):
        return [row for row in lines if row["audio"].startswith(f"clips/{folder}/")
                and (tag is None or tag in row["tags"]) and (language is None or row["language"] == language)]

    values = {
        "total": len(lines), "lemon_revision": LEMON_REVISION, "fleurs_revision": FLEURS_REVISION,
        "dictation_detail": f"{len(of('dictation', tag='quiet'))} quiet, {len(of('dictation', tag='fan'))} with a "
                            f"fan running, {len(of('dictation', tag='whisper'))} whispered",
        "librispeech_detail": f"{len(of('librispeech', tag='clean'))} from test-clean, "
                              f"{len(of('librispeech', tag='other'))} from test-other",
        "fleurs_detail": f"{len(of('fleurs', language='en'))} English, {len(of('fleurs', language='ru'))} Russian",
        "earnings22_detail": f"from {len({row['call'] for row in of('earnings22')})} different calls",
        "edacc_detail": f"from {len({row['speaker'] for row in of('edacc')})} different speakers",
    }
    for folder in SETS:
        values[folder] = len(of(folder))
    text = SOURCES
    for key, value in values.items():
        text = text.replace("{" + key + "}", str(value))
    with open(os.path.join(CLIPS, "SOURCES.md"), "w", encoding="utf-8") as out:
        out.write(text)


def main():
    global FETCH
    parser = argparse.ArgumentParser(description="Builds the real test clip set (see the top of this file).")
    parser.add_argument("--fetch", action="store_true", help="download raw files that are missing")
    parser.add_argument("--only", help="comma-separated sets to build, for trying things; writes no manifest")
    args = parser.parse_args()
    FETCH = args.fetch
    os.nice(10)                                                  # stay out of the way of other work
    os.makedirs(RAW, exist_ok=True)

    names = args.only.split(",") if args.only else list(SETS)
    lines = []
    for name in names:
        try:
            built = SETS[name]()
        except DownloadFailed as problem:
            raise SystemExit(f"{name}: {problem}\nWhat was downloaded so far is kept; run the same command again to go on.")
        minutes = sum(row["seconds"] for row in built) / 60
        print(f"{name}: {len(built)} clips, {minutes:.1f} minutes")
        lines.extend(built)
    ids = [row["id"] for row in lines]
    if len(ids) != len(set(ids)):
        raise SystemExit("Two clips got the same id.")
    if args.only:
        print("Partial run: manifest.jsonl and SOURCES.md were not written.")
        return
    with open(os.path.join(CLIPS, "manifest.jsonl"), "w", encoding="utf-8") as out:
        for row in lines:
            out.write(json.dumps(row, ensure_ascii=False) + "\n")
    write_sources(lines)
    print(f"Wrote {len(lines)} clips to clips/manifest.jsonl and clips/SOURCES.md.")


if __name__ == "__main__":
    main()
