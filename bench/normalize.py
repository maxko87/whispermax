"""Text clean-up applied to both the reference text and the engine's answer before comparing them.

Why: "It's 3 PM." and "it is three p.m." are the same spoken words. Without clean-up an engine
would be charged four mistakes for a difference in writing style, not in hearing.

Three functions:

  normalize(text, language)   picks one of the two below from the clip's language code
  normalize_english(text)     English, modelled on the English normalizer published with Whisper
  normalize_basic(text)       every other language: lower case, no punctuation, single spaces

Both return lower-case words separated by single spaces.


What normalize_english does, in order
-------------------------------------
 1. Lower case; accents removed (café -> cafe); curly apostrophes made straight.
 2. Notes about sounds removed: anything in [square] or <angle> brackets, and round brackets that
    hold music, applause, laughs, laughter, silence, inaudible, noise, coughs or sighs. Other
    text in round brackets is kept.
 3. "&" becomes "and".
 4. Number writing is made plain:
      1,000 -> 1000 (a comma followed by exactly three digits)
      $5 -> 5 dollars       $3.50 -> 3 dollars 50 cents       $3.5 million -> 3.5 million dollars
      the same for € (euros, cents) and £ (pounds, pence); 5% -> 5 percent; 50¢ -> 50 cents
      p.m. -> pm (single letters with full stops are joined)      3pm -> 3 pm
 5. Contractions are written out:
      n't -> not (don't -> do not), 're -> are, 've -> have, 'll -> will, 'm -> am
      'd -> would, or had before been, better, gone, done
      's -> is, or has before been or got, but only after it, that, there, here, what, who,
            where, how, when, why, he, she. After any other word the apostrophe is just
            dropped (the dog's bowl -> the dogs bowl), because it usually marks ownership.
      won't -> will not, can't and cannot -> can not, shan't -> shall not, let's -> let us,
      y'all -> you all, gonna -> going to, wanna -> want to, gotta -> got to, gimme -> give me,
      lemme -> let me, kinda -> kind of, sorta -> sort of
    and a few spellings are made the same: ok -> okay, alright -> all right, mr -> mister,
    mrs -> missus, ms -> miss, dr -> doctor, vs -> versus.
 6. All other punctuation and symbols become spaces (twenty-five -> twenty five, 9:30 -> 9 30).
 7. Filler sounds are dropped: um, uh, uhm, erm, hm, hmm, mhm, mm and stretched forms (ummm).
 8. Numbers written as words become digits:
      three -> 3, twenty five -> 25, one hundred and five -> 105, twelve hundred -> 1200,
      two thousand three hundred forty five -> 2345, a thousand -> 1000, 3.5 million -> 3500000
      three point one four -> 3.14 (and 3.50 -> 3.5)
      first -> 1st, third -> 3rd, twelfth -> 12th, twenty first -> 21st, two thousandth -> 2000th
      "oh" between numbers is a zero: one oh one -> 101
 9. Whole numbers that stand next to each other are glued into one: this is how years, clock
    times and digit strings end up equal however they were written:
      nineteen ninety nine -> 19 99 -> 1999        twenty twenty six -> 2026
      three thirty -> 3 30 -> 330, the same as 3:30
      one two three -> 123, the same as "1 2 3" and "123"
10. After a number, dollar/euro/pound/cent become plural (one dollar -> 1 dollars, same as $1),
    and "3 dollars and 50 cents" loses its "and".

What it does NOT handle (these count as mistakes if the two sides write them differently)
----------------------------------------------------------------------------------------
  - "second": on its own it stays a word, since it is usually a unit of time or an ordinary
    adjective, and "2nd" is turned into "second" to match. Right after twenty..ninety, hundred
    or thousand it is read as an ordinal (twenty second -> 22nd), so "a twenty second pause"
    will not match "a 20 second pause".
  - Fractions and halves: 1/2, one half, two thirds, two and a half, half past three.
  - Prices said without units: "three fifty" for $3.50 becomes 350.
  - Clock words: three o'clock versus 3:00, quarter past, noon.
  - Decades and plurals: the nineties versus the 90s, hundreds, thousands.
  - Short forms: 5k, 2M, 10x, 5 mm versus five millimeters, No. 5, negative numbers (-5 becomes 5).
  - Numbers with two full stops (1.2.3), ".5" without a leading zero, "point five" on its own.
  - Roman numerals, phone or card numbers said in pairs ("double five").
  - British versus American spelling (colour, color), e-mail versus email, and any spelling
    variant not listed in step 5.
  - Contractions written without the apostrophe (dont, im), 's after a noun ("the dog's
    barking" stays "the dogs barking"), and "it's" versus "its" (counted as a mistake).
  - Because whole numbers are glued together, a list such as "1, 2, 3" becomes the single word
    123. Both sides are treated the same, but a wrong digit then costs one word, not one of three.
  - "mm" is always treated as a filler sound, also when it means millimeters, and "uh-huh"
    loses its "uh" and is left as "huh".

What normalize_basic does
-------------------------
Unicode compatibility forms are unified (full-width letters, ligatures), case is folded in a
Unicode-aware way, apostrophes inside a word are dropped, every character that is not a letter,
a digit or a combining mark becomes a space, and spaces are collapsed. For Russian ("ru"),
normalize() also writes "ё" as "е". Numbers, contractions and fillers are left alone, and
languages written without spaces (Chinese, Japanese, Thai) are not split into words, so for
those only the character error rate is meaningful.
"""

import re
import unicodedata
from decimal import Decimal


def normalize(text, language="en"):
    """Cleans text with the normalizer that fits a language code such as "en" or "ru"."""
    language = language.lower()
    if language.startswith("en"):
        return normalize_english(text)
    text = normalize_basic(text)
    if language.startswith("ru"):
        text = text.replace("ё", "е")
    return text


def normalize_basic(text):
    """Lower case, no punctuation, single spaces. Works for any language written with spaces."""
    text = unicodedata.normalize("NFKC", text).casefold()
    # An apostrophe inside a word is dropped so the word stays in one piece.
    text = re.sub(r"(?<=\w)['’‘ʼ](?=\w)", "", text)
    # Keep letters (L), digits (N) and combining marks (M); everything else becomes a space.
    kept = [c if unicodedata.category(c)[0] in "LNM" else " " for c in text]
    return " ".join("".join(kept).split())


# ---------------------------------------------------------------------------------------------
# English
# ---------------------------------------------------------------------------------------------

SOUND_NOTES = re.compile(
    r"\[[^\]]*\]|<[^>]*>|"
    r"\([^)]*\b(?:music|applause|laughs?|laughter|silence|inaudible|noise|coughs?|sighs?)\b[^)]*\)")
FILLER = re.compile(r"u+h+m*|u+m+|e+r+m+|h+m+|m+h+m+|mm+")
MONEY = re.compile(r"([$€£])\s?([0-9]+(?:\.[0-9]+)?)(?:\s?(hundred|thousand|million|billion|trillion)\b)?")
MONEY_UNITS = {"$": ("dollars", "cents"), "€": ("euros", "cents"), "£": ("pounds", "pence")}
SYMBOL_WORDS = {"%": "percent", "$": "dollars", "€": "euros", "£": "pounds", "¢": "cents"}
PLURAL_UNITS = {"dollar": "dollars", "euro": "euros", "pound": "pounds", "cent": "cents"}

# A word: a number with one decimal point, or letters and digits with apostrophes inside.
WORD = re.compile(r"[0-9]+\.[0-9]+|[^\W_]+(?:'[^\W_]+)*")
NUMBER = re.compile(r"[0-9]+(?:\.[0-9]+)?")
WHOLE = re.compile(r"[0-9]+")

# Whole words that are rewritten: contractions that follow no rule, and spelling variants.
REWRITES = {
    "won't": "will not", "can't": "can not", "cannot": "can not", "shan't": "shall not",
    "ain't": "aint", "let's": "let us", "y'all": "you all",
    "gonna": "going to", "wanna": "want to", "gotta": "got to", "gimme": "give me",
    "lemme": "let me", "kinda": "kind of", "sorta": "sort of",
    "ok": "okay", "alright": "all right", "mr": "mister", "mrs": "missus", "ms": "miss",
    "dr": "doctor", "vs": "versus",
}
ENDINGS = {"re": "are", "ve": "have", "ll": "will", "m": "am"}
S_MEANS_IS = {"it", "that", "there", "here", "what", "who", "where", "how", "when", "why", "he", "she"}

# Number words.
SMALL = {word: value for value, word in enumerate(
    "zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen "
    "fifteen sixteen seventeen eighteen nineteen".split())}
TENS = {word: 10 * value for value, word in enumerate(
    "twenty thirty forty fifty sixty seventy eighty ninety".split(), 2)}
SCALES = {"thousand": 10**3, "million": 10**6, "billion": 10**9, "trillion": 10**12}
DIGIT_WORDS = {word: value for word, value in SMALL.items() if value < 10}
DIGIT_WORDS["oh"] = 0

# Ordinal word -> the plain number word it comes from: "fifth" -> "five", "twentieth" -> "twenty".
ORDINALS = {"first": "one", "second": "two", "third": "three", "fifth": "five", "eighth": "eight",
            "ninth": "nine", "twelfth": "twelve"}
for _word in list(SMALL) + ["hundred"] + list(SCALES):
    if _word not in ORDINALS.values():
        ORDINALS[_word + "th"] = _word            # fourth, sixth, tenth, hundredth, thousandth
for _word in TENS:
    ORDINALS[_word[:-1] + "ieth"] = _word         # twentieth, thirtieth


def normalize_english(text):
    """Returns English text as lower-case words with numbers as digits. See the top of this file."""
    text = unicodedata.normalize("NFKC", text).lower()
    text = re.sub("[’‘ʼ]", "'", text)
    text = "".join(c for c in unicodedata.normalize("NFD", text) if not unicodedata.combining(c))
    text = SOUND_NOTES.sub(" ", text)
    text = text.replace("&", " and ")
    text = re.sub(r"(?<=[0-9]),(?=[0-9]{3}(?![0-9]))", "", text)                  # 1,000 -> 1000
    text = MONEY.sub(_money, text)                                                # $5 -> 5 dollars
    for symbol, word in SYMBOL_WORDS.items():
        text = text.replace(symbol, f" {word} ")                                  # 5% -> 5 percent
    text = re.sub(r"(?<![a-z])(?:[a-z]\.){2,}", lambda m: m.group().replace(".", ""), text)  # p.m. -> pm
    text = re.sub(r"([0-9])([ap]m)\b", r"\1 \2", text)                            # 3pm -> 3 pm

    # Cutting the text into words here is also what throws away the remaining punctuation.
    pieces = WORD.findall(text)
    words = []
    for i, piece in enumerate(pieces):
        words += _expand(piece, pieces[i + 1] if i + 1 < len(pieces) else "")
    words = [word for word in words if not FILLER.fullmatch(word)]
    return " ".join(_tidy_units(_numbers(words)))


def _money(match):
    """Writes a price with its unit as a word after the number: $3.50 -> 3 dollars 50 cents."""
    symbol, amount, scale = match.groups()
    unit, small_unit = MONEY_UNITS[symbol]
    whole, _, cents = amount.partition(".")
    if scale:                                         # $3.5 million -> 3.5 million dollars
        return f" {amount} {scale} {unit} "
    if len(cents) != 2:                               # $5 -> 5 dollars
        return f" {amount} {unit} "
    parts = []
    if int(whole) or not int(cents):
        parts.append(f"{whole} {unit}")
    if int(cents):
        parts.append(f"{int(cents)} {small_unit}")
    return " " + " ".join(parts) + " "


def _expand(word, following):
    """Writes out one contraction. Returns a list of words. `following` is the next word."""
    if word in REWRITES:
        return REWRITES[word].split()
    stem, apostrophe, ending = word.rpartition("'")
    if not apostrophe:
        return [word]
    if ending == "t" and stem.endswith("n") and len(stem) > 1:          # don't -> do not
        return _expand(stem[:-1], "") + ["not"]
    if ending in ENDINGS:                                               # we'll -> we will
        return _expand(stem, "") + [ENDINGS[ending]]
    if ending == "d":                                                   # i'd -> i would
        return _expand(stem, "") + ["had" if following in ("been", "better", "gone", "done") else "would"]
    if ending == "s" and stem in S_MEANS_IS:                            # it's -> it is
        return [stem, "has" if following in ("been", "got") else "is"]
    return [word.replace("'", "")]                                      # dog's -> dogs


def _numbers(words):
    """Rewrites number words as digits, then glues neighbouring whole numbers together."""
    out = []
    i = 0
    while i < len(words):
        following = words[i + 1] if i + 1 < len(words) else ""
        number = _read_number(words, i)
        if (words[i] == "oh" and out and WHOLE.fullmatch(out[-1])
                and (following in DIGIT_WORDS or WHOLE.fullmatch(following))):
            out.append("0")                                             # one oh one -> 1 0 1
            i += 1
        elif number:
            out.append(number[0])
            i += number[1]
        else:
            out.append("second" if words[i] == "2nd" else words[i])
            i += 1
    glued = []
    for word in out:
        if glued and WHOLE.fullmatch(word) and WHOLE.fullmatch(glued[-1]):
            glued[-1] += word                                           # 19 99 -> 1999
        else:
            glued.append(word)
    return glued


def _read_number(words, i):
    """Tries to read one number that starts at words[i].

    Returns (the number in digits, how many words it used), or None when no number starts there.
    A number is built the way it is spoken: "two thousand three hundred forty five" is
    2 x 1000, then 3 x 100 + 40 + 5. A word that cannot continue the number ends it, so
    "nineteen ninety nine" comes out as two numbers, 19 and 99; the caller glues them.
    """
    total = Decimal(0)   # finished parts, such as "two thousand"
    group = None         # the part still being built, such as "three hundred forty"
    last = ""            # the kind of word taken last
    ending = ""          # "st", "nd", "rd" or "th" once an ordinal word has closed the number
    j = i
    while j < len(words) and not ending:
        word = words[j]
        base = ORDINALS.get(word, word)                   # "fifth" counts as "five"
        following = words[j + 1] if j + 1 < len(words) else ""
        so_far = total + (group or 0)
        if NUMBER.fullmatch(word) and not last:           # digits can only start a number
            group, kind = Decimal(word), "digits"
        elif word in ("a", "an") and not last and (following == "hundred" or following in SCALES):
            group, kind = Decimal(1), "one"               # a hundred, a thousand
        elif base in SMALL or base in TENS:
            value = SMALL[base] if base in SMALL else TENS[base]
            kind = "tens" if base in TENS else "teen" if value >= 10 else "one" if value else "zero"
            if word == "second" and not last:
                break                                     # "the second time" is not a number
            if not last:
                group = Decimal(value)
            elif kind != "zero" and (last in ("hundred", "scale") or (last == "tens" and kind == "one")):
                group = (group or 0) + value              # three hundred FORTY, forty FIVE
            else:
                break
        elif (base == "hundred" and last in ("digits", "one", "teen", "tens")
              and group % 1 == 0 and 0 < group < 100):
            group, kind = group * 100, "hundred"
        elif base in SCALES and group is not None:
            total, group, kind = total + group * SCALES[base], None, "scale"
        elif word == "and" and last in ("hundred", "scale") and _counts_up(following):
            j += 1                                        # one hundred AND five
            continue
        elif word == "point" and last not in ("", "decimal") and so_far % 1 == 0 and following in DIGIT_WORDS:
            digits = ""
            j += 1
            while j < len(words) and words[j] in DIGIT_WORDS:
                digits += str(DIGIT_WORDS[words[j]])
                j += 1
            total, group, last = Decimal(0), Decimal(f"{int(so_far)}.{digits}"), "decimal"
            continue
        else:
            break
        if word in ORDINALS:
            ending = _ordinal_ending(int(total + (group or 0)))
        last = kind
        j += 1

    used = j - i
    if not used:
        return None
    if used == 1 and last == "digits" and "." not in words[i]:
        return words[i], 1                                # keep "05" as written, for 9:05
    return _plain(total + (group or 0)) + ending, used


def _counts_up(word):
    """True for a number word from one to ninety-nine's building blocks: five, fifth, forty."""
    base = ORDINALS.get(word, word)
    return bool(SMALL.get(base)) or base in TENS


def _ordinal_ending(number):
    if number % 100 in (11, 12, 13):
        return "th"
    return {1: "st", 2: "nd", 3: "rd"}.get(number % 10, "th")


def _plain(value):
    """Writes a number without an exponent and without useless zeros: 3.50 -> 3.5, 2.0 -> 2."""
    text = format(value, "f")
    return text.rstrip("0").rstrip(".") if "." in text else text


def _tidy_units(words):
    """Makes money units after a number read the same: 1 dollar -> 1 dollars."""
    out = []
    for i, word in enumerate(words):
        if out and NUMBER.fullmatch(out[-1]):
            word = PLURAL_UNITS.get(word, word)
        if (word == "and" and out and out[-1] in ("dollars", "euros", "pounds") and i + 2 < len(words)
                and NUMBER.fullmatch(words[i + 1]) and words[i + 2] in ("cent", "cents", "pence")):
            continue                                      # 3 dollars and 50 cents
        out.append(word)
    return out
