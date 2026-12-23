# words.lzma

About 290,000 English words and names, used to mend words that do not exist (see `Sources/WhisperMaxCore/MadeUpWords.swift`).

- Most come from [wordfreq](https://github.com/rspeer/wordfreq) by Robyn Speer, whose word lists are under
  [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/). This list is an adaptation of them and is under the
  same license. The rest of WhisperMax is MIT licensed.
- About 1,000 names of tools, medicines, companies and dishes were added.

One word a line, sorted. Each line starts with a letter for how many letters the word shares with the word before
("C" is two), then the rest of the word, then a digit from 0 (rare) to 9 (common) if WhisperMax may write it, then its
capitals if they are unusual. Compressed with LZMA.
