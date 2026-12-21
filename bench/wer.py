"""Counts the mistakes between a reference text and what an engine wrote.

Word error rate (WER) = (substitutions + deletions + insertions) / words in the reference.
  substitution: a wrong word in place of a reference word
  deletion:     a reference word the engine left out
  insertion:    a word the engine added
Character error rate (CER) is the same idea counted in single characters, spaces included.

The counts come from the cheapest way to turn the reference into the engine's text using those
three kinds of edit (the classic edit-distance method). Texts are expected to be cleaned with
normalize.py first; nothing here changes case or punctuation.

For a set of clips, the rate is all mistakes divided by all reference words, so a long clip
weighs more than a short one. The 95 percent confidence interval comes from a bootstrap: draw
as many clips as there are, at random with repeats, work out the rate, do that 1000 times, and
report the range that holds the middle 95 percent of those rates. The random draws start from a
fixed seed, so the same data always gives the same interval.

Try it:  python3 wer.py "the reference text" "what the engine wrote" [language]
"""

import random
import sys

SEED = 2026       # fixed start for the random draws
SAMPLES = 1000    # how many times the clips are redrawn


def align(reference, hypothesis):
    """Lines up two sequences (lists of words, or strings for characters) with the fewest edits.

    Returns a list of steps (kind, reference item, hypothesis item), where kind is
    "=" same, "S" substitution, "D" deletion (hypothesis item is None) or
    "I" insertion (reference item is None).
    When several line-ups cost the same, a substitution is preferred over a deletion plus an
    insertion, and a deletion over an insertion. The total number of mistakes never depends
    on that choice; only the split between the three kinds can.
    """
    # The part both share at the start and at the end never needs an edit. Setting it aside
    # first saves most of the work when the engine was nearly right.
    start = 0
    while start < len(reference) and start < len(hypothesis) and reference[start] == hypothesis[start]:
        start += 1
    end = 0
    while (end < len(reference) - start and end < len(hypothesis) - start
           and reference[-1 - end] == hypothesis[-1 - end]):
        end += 1
    ref = reference[start:len(reference) - end]
    hyp = hypothesis[start:len(hypothesis) - end]

    # cost[i][j] = fewest edits that turn the first i reference items into the first j hypothesis items.
    cost = [[0] * (len(hyp) + 1) for _ in range(len(ref) + 1)]
    for i in range(1, len(ref) + 1):
        cost[i][0] = i
    for j in range(1, len(hyp) + 1):
        cost[0][j] = j
    for i in range(1, len(ref) + 1):
        for j in range(1, len(hyp) + 1):
            cost[i][j] = min(cost[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]),   # same or substitution
                             cost[i - 1][j] + 1,                               # deletion
                             cost[i][j - 1] + 1)                               # insertion

    # Walk back from the end of the table to read off which edits were used.
    middle = []
    i, j = len(ref), len(hyp)
    while i > 0 or j > 0:
        if i > 0 and j > 0 and cost[i][j] == cost[i - 1][j - 1] + (ref[i - 1] != hyp[j - 1]):
            middle.append(("=" if ref[i - 1] == hyp[j - 1] else "S", ref[i - 1], hyp[j - 1]))
            i, j = i - 1, j - 1
        elif i > 0 and cost[i][j] == cost[i - 1][j] + 1:
            middle.append(("D", ref[i - 1], None))
            i -= 1
        else:
            middle.append(("I", None, hyp[j - 1]))
            j -= 1
    middle.reverse()

    same_start = [("=", item, item) for item in reference[:start]]
    same_end = [("=", item, item) for item in reference[len(reference) - end:]]
    return same_start + middle + same_end


def rate(errors, total):
    """errors / total. With nothing to compare against: 0.0 if there were no errors, else None."""
    if total:
        return errors / total
    return None if errors else 0.0


def score_clip(reference, hypothesis):
    """Scores one clip. Both arguments are normalized text (words separated by single spaces).

    "wer" and "cer" are None when the reference is empty but the engine wrote something: the
    rate cannot be worked out for that clip alone, yet the added words still count in
    corpus_rate().
    """
    ref_words, hyp_words = reference.split(), hypothesis.split()
    kinds = [kind for kind, _, _ in align(ref_words, hyp_words)]
    ref_chars, hyp_chars = " ".join(ref_words), " ".join(hyp_words)
    char_errors = sum(kind != "=" for kind, _, _ in align(ref_chars, hyp_chars))
    word_errors = len(kinds) - kinds.count("=")
    return {
        "ref_words": len(ref_words),
        "substitutions": kinds.count("S"),
        "deletions": kinds.count("D"),
        "insertions": kinds.count("I"),
        "word_errors": word_errors,
        "wer": rate(word_errors, len(ref_words)),
        "ref_chars": len(ref_chars),
        "char_errors": char_errors,
        "cer": rate(char_errors, len(ref_chars)),
    }


def corpus_rate(scores, unit="word"):
    """The rate over many clips: all errors divided by all reference words (or characters).

    `scores` is a list of score_clip() results; `unit` is "word" for WER or "char" for CER.
    """
    return rate(sum(s[unit + "_errors"] for s in scores), sum(s["ref_" + unit + "s"] for s in scores))


def bootstrap_ci(scores, unit="word", samples=SAMPLES, seed=SEED, level=0.95):
    """Returns (low, high): the range that likely holds the true rate, or None with no clips."""
    pairs = [(s[unit + "_errors"], s["ref_" + unit + "s"]) for s in scores]
    draw = random.Random(seed)
    rates = []
    for _ in range(samples if pairs else 0):
        picked = draw.choices(pairs, k=len(pairs))
        total = sum(words for _, words in picked)
        if total:
            rates.append(sum(errors for errors, _ in picked) / total)
    if not rates:
        return None
    tail = (1 - level) / 2
    return percentile(rates, tail), percentile(rates, 1 - tail)


def percentile(values, fraction):
    """The value below which `fraction` of the values fall (0.5 is the median). None if empty.

    When the spot falls between two values, the answer is taken proportionally between them.
    """
    ordered = sorted(values)
    if not ordered:
        return None
    spot = fraction * (len(ordered) - 1)
    low = int(spot)
    high = min(low + 1, len(ordered) - 1)
    return ordered[low] + (ordered[high] - ordered[low]) * (spot - low)


if __name__ == "__main__":
    # Shows how two texts are cleaned, lined up and scored. Handy for checking a surprising result.
    from normalize import normalize
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    language = sys.argv[3] if len(sys.argv) > 3 else "en"
    reference, hypothesis = normalize(sys.argv[1], language), normalize(sys.argv[2], language)
    print("reference: ", reference)
    print("hypothesis:", hypothesis)
    for kind, ref_word, hyp_word in align(reference.split(), hypothesis.split()):
        if kind != "=":
            print(f"  {kind}  {ref_word or '-'}  ->  {hyp_word or '-'}")
    print(score_clip(reference, hypothesis))
