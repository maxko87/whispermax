# Where the clips come from

The clips listed in `manifest.jsonl` are taken from public speech datasets. The audio itself is
not stored in this repository; `tools/build_clips.py --fetch` downloads the originals into
`data/raw/` and rebuilds the same clips (every random choice starts from the seed 2026). The
audio is only converted to 16 kHz mono 16-bit WAV. The reference texts are copied unchanged,
except for the dictation set, where the section below says how `text` is put together.

| Set | Clips | Dataset | Licence |
| --- | --- | --- | --- |
| `clips/dictation/` | 30 | Streaming Dictation ASR (hey-lemon) | CC BY 4.0 |
| `clips/librispeech/` | 20 | LibriSpeech test-clean and test-other, with LibriSpeech-PC text | CC BY 4.0 |
| `clips/fleurs/` | 40 | FLEURS, English (en_us) and Russian (ru_ru) test splits | CC BY 4.0 |
| `clips/earnings22/` | 25 | Earnings-22, chunked version | CC BY-SA 4.0 |
| `clips/edacc/` | 15 | The Edinburgh International Accents of English Corpus (EdAcc) | CC BY-SA 4.0 |

130 clips in all.

## Streaming Dictation ASR

- Clips: 30 (20 quiet, 5 with a fan running, 5 whispered).
- From: https://huggingface.co/datasets/hey-lemon/streaming-dictation-asr at revision `1aa347ee84acd5f8c83e8d0e23532c2e170062b6`.
- Licence: CC BY 4.0, https://creativecommons.org/licenses/by/4.0/
- Attribution: Harras Mansoor, Muhammad Wisal, Hassan Bhatti and Masood Shakir, "Beyond Word
  Error Rate: A Failure Taxonomy of Streaming Dictation ASR", 2026, https://arxiv.org/abs/2611.16919
- Changes: `text` is what the reader really said, put together from the dataset's
  `data/verbatim/draft.json` and `decisions.json` in the same way as the dataset's own
  `paper/analysis/verbatim.ts`. The script the reader was given is kept in the field `script`.
  The dataset's no-speech clips are not used.

## LibriSpeech and LibriSpeech-PC

- Clips: 20 (10 from test-clean, 10 from test-other).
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

- Clips: 40 (20 English, 20 Russian).
- From: https://huggingface.co/datasets/google/fleurs at revision `70bb2e84b976b7e960aa89f1c648e09c59f894dd`
  (`data/en_us/` and `data/ru_ru/`: `test.tsv` and `audio/test.tar.gz`).
- Licence: CC BY 4.0, https://creativecommons.org/licenses/by/4.0/
- Attribution: Alexis Conneau, Min Ma, Simran Khanuja, Yu Zhang, Vera Axelrod, Siddharth Dalmia,
  Jason Riesa, Clara Rivera and Ankur Bapna, "FLEURS: Few-shot Learning Evaluation of Universal
  Representations of Speech", 2022, https://arxiv.org/abs/2205.12446
- Changes: none to the text; `text` is the raw (cased, punctuated) transcription.

## Earnings-22

- Clips: 25 (from 25 different calls).
- From: https://huggingface.co/datasets/distil-whisper/earnings22 (config `chunked`, split `test`),
  a cut-up copy of Earnings-22 by Rev.com, https://github.com/revdotcom/speech-datasets
- Licence: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/ (the licence of the
  original Earnings-22 release; the Hugging Face copy does not state one itself).
- Attribution: Miguel Del Rio, Peter Ha, Quinten McNamara, Corey Miller and Shipra Chandra,
  "Earnings-22: A Practical Benchmark for Accents in the Wild", 2022, https://arxiv.org/abs/2203.15591
- Changes: none to the text. Under this licence, these clips and their texts may only be
  passed on under the same licence.

## EdAcc

- Clips: 15 (from 15 different speakers).
- From: https://huggingface.co/datasets/edinburghcstr/edacc (split `test`).
- Licence: CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/
- Attribution: Ramon Sanabria, Nikolay Bogoychev, Nina Markl, Andrea Carmantini, Ondrej Klejch
  and Peter Bell, "The Edinburgh International Accents of English Corpus: Towards the
  Democratization of English ASR", ICASSP 2023.
- Changes: audio resampled to 16 kHz; none to the text. Under this licence, these clips and
  their texts may only be passed on under the same licence.
