#!/usr/bin/env python3
"""Compares the phonemizer gem with Python's phonemizer (espeak backend).

Both call espeak-ng, so this checks what the gem does around it. Two parts:

1. Same punctuation rule: the text is cut here where the gem cuts it, and
   Python transcribes the pieces. The two should then agree, so a difference
   may be a bug.
2. Python's own rule: it leaves hyphens and symbols such as = or & to
   espeak-ng, and pronounces words together across quotes and brackets. The gem
   does not: these differences come from that choice. With --join-hyphens, the
   gem keeps most hyphens in their word too (its option hyphens: :join).

Without a file: the sentences of fr.txt and en.txt, plain, with a phone
separator, and with it and joined hyphens. Exits with status 1 if part 1 finds a difference. With a UTF-8 text
file: counts, and the most frequent differences. Blank lines separate the
utterances if the file has any (a book), otherwise each line is one (a list
of words).

    python3 compare/compare.py
    python3 compare/compare.py -l fr-fr novel.txt --save differences.tsv
    python3 compare/compare.py --gem phonemizer_ffi    # the gem next to this one
"""
import argparse
import json
import logging
import re
import subprocess
import sys
import unicodedata
from collections import Counter
from difflib import SequenceMatcher
from pathlib import Path

from phonemizer.backend import EspeakBackend
from phonemizer.separator import Separator

HERE = Path(__file__).resolve().parent
RUBY = """
require 'json'
job = JSON.parse($stdin.read)
require job['gem']
puts JSON.generate(Phonemizer.phonemize(job['texts'], language: job['language'],
                                        phone_sep: job['phone_sep'], strip_stress: !job['stress'],
                                        hyphens: job['join'] ? :join : :split))
"""
# The gem's PUNCT and PUNCT_JOIN. MARK is Ruby's [[:punct:]] without
# apostrophes: the Unicode punctuation, plus nine ASCII symbols. Not given to Python as its
# punctuation_marks: phonemizer 3.6.0 also cuts at every space when they are a
# pattern (which loses the liaisons), and spares decimal numbers when they are
# a string.
MARK = "[" + "".join(
    re.escape(c) for c in map(chr, range(sys.maxunicode + 1))
    if (unicodedata.category(c).startswith("P") or c in "$+<=>^`|~") and c not in "'’‘") + "]"
NUMBER_MARK = r"(?<=[0-9])[.,](?=[0-9])|(?:(?<=[0-9])|(?<=[0-9][ \u00a0\u202f]))[%$]|\$(?=[0-9])"
LETTER = r"[^\W\d_]"
WORD_HYPHEN = (rf"(?:(?<={LETTER})|(?<=[\u0300-\u036f]))-(?={LETTER})"
               r"(?!(?<=[sxzSXZ]-)(?i:[aeiouyhàâäéèêëîïôöùûüœæ]))")
PUNCT = re.compile(f"((?:(?!{NUMBER_MARK}){MARK})+)")
PUNCT_JOIN = re.compile(f"((?:(?!{NUMBER_MARK}|{WORD_HYPHEN}){MARK})+)")
QUIET = logging.getLogger("compare")
QUIET.addHandler(logging.NullHandler())
QUIET.propagate = False


def ruby(texts, gem, language, phone_sep, stress, join):
    job = {"texts": texts, "gem": gem, "language": language, "phone_sep": phone_sep, "stress": stress,
           "join": join}
    run = subprocess.run(["ruby", "-I", str(HERE.parent.parent / gem / "lib"), "-e", RUBY],
                         input=json.dumps(job), stdout=subprocess.PIPE, text=True, encoding="utf-8", check=True)
    return json.loads(run.stdout)


def python(texts, language, phone_sep, stress, rule):
    """rule: the pattern to cut the texts with, None for Python's own rule."""
    options = {"punctuation_marks": ""} if rule else {"preserve_punctuation": True}
    backend = EspeakBackend(language, with_stress=stress, language_switch="remove-flags", logger=QUIET, **options)

    def phonemize(items):
        lines = backend.phonemize(items, separator=Separator(phone=phone_sep, word=" "), strip=True)
        if len(lines) != len(items):
            sys.exit(f"Python gave {len(lines)} results for {len(items)} texts: cannot compare")
        if not phone_sep:
            return lines
        # Python leaves a separator at the edges of a word whose language tag it removed.
        return [" ".join(word.strip(phone_sep) for word in line.split()) for line in lines]

    if not rule:
        return phonemize(texts)
    # Pieces are at the even places, the punctuation between them at the odd ones.
    cut = [rule.split(text) for text in texts]
    pieces = list({part.strip() for parts in cut for part in parts[::2] if part.strip()})
    ipa = dict(zip(pieces, phonemize(pieces)))
    for parts in cut:
        for i in range(0, len(parts), 2):
            core = parts[i].strip()
            parts[i] = parts[i].replace(core, ipa[core]) if core else parts[i]
    return ["".join(parts) for parts in cut]


def differences(text, ours, theirs):
    """The words where the two differ: (source, ours, theirs). The source is
    only known when the text has as many words as our output."""
    source, a, b = text.split(), ours.split(), theirs.split()
    found = []
    for tag, i, j, k, m in SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
        if tag != "equal":
            words = " ".join(source[i:j]) if len(source) == len(a) else "?"
            found.append((words, " ".join(a[i:j]), " ".join(b[k:m])))
    return found


def hyphen_only(mine, their):
    """Same sounds, but the gem prints the hyphen of the source."""
    return re.sub(r"[-|]", "", mine) == re.sub(r"[-|]", "", their)


def report(title, texts, ours, theirs, limit):
    found = [(text, d) for text, a, b in zip(texts, ours, theirs) for d in differences(text, a, b)]
    words = sum(len(a.split()) for a in ours)
    wrong = sum(len(mine.split()) for _, (_, mine, _) in found)
    print(f"  {title}: {words - wrong} of {words} words the same "
          f"({(words - wrong) / max(words, 1):.2%}), {len(found)} differences")
    hyphens = sum(hyphen_only(mine, their) for _, (_, mine, their) in found)
    if hyphens:
        print(f"  {hyphens} of them only by a hyphen that the gem prints; the {len(found) - hyphens} others:")
    counts = Counter(d for _, d in found if not hyphen_only(*d[1:]))
    for (source, mine, their), count in counts.most_common(limit):
        print(f"  {count:6}  {source}\n            gem:    {mine}\n            Python: {their}")
    return found


def read_texts(path):
    text = path.read_text(encoding="utf-8-sig").strip()
    parts = re.split(r"\n\s*\n", text)
    if len(parts) == 1:
        parts = text.splitlines()
    return [" ".join(part.split()) for part in parts if part.strip()]


def main():
    parser = argparse.ArgumentParser(description="Compares the phonemizer gem with Python's phonemizer.")
    parser.add_argument("file", nargs="?", type=Path, help="UTF-8 text (default: fr.txt and en.txt)")
    parser.add_argument("-l", "--language", help="espeak voice, needed with a file (fr-fr, en-us...)")
    parser.add_argument("-n", "--limit", type=int, default=20, help="differences to show (default: 20)")
    parser.add_argument("--gem", choices=["phonemizer", "phonemizer_ffi"], default="phonemizer")
    parser.add_argument("--stress", action="store_true", help="keep the stress marks (espeak-ng's CLI, "
                        "used by phonemizer, does not stress lone words like its library)")
    parser.add_argument("--join-hyphens", action="store_true", help="use the gem's option hyphens: :join")
    parser.add_argument("--save", type=Path, help="write every difference to this file (tab-separated)")
    args = parser.parse_args()
    if args.file and not args.language:
        parser.error("a file needs a language, for instance -l fr-fr")
    if args.language and not args.file:
        parser.error("-l only applies to a file")

    if args.file:
        jobs = [(args.file, args.language, "", args.join_hyphens)]
    else:
        jobs = [(HERE / name, language, sep, join or args.join_hyphens)
                for name, language in (("fr.txt", "fr-fr"), ("en.txt", "en-us"))
                for sep, join in (("", False), ("|", False), ("|", True))]
    print(f"{args.gem} / Python phonemizer, espeak-ng {'.'.join(map(str, EspeakBackend.version()))}")
    rows, failed = [], False
    for path, language, sep, join in jobs:
        texts = read_texts(path)
        print(f"\n{path.name} ({language}, {len(texts)} texts{', phone separator ' + sep if sep else ''}"
              f"{', joined hyphens' if join else ''})")
        ours = ruby(texts, args.gem, language, sep, args.stress, join)
        for title, rule in (("Same punctuation rule", PUNCT_JOIN if join else PUNCT), ("Python's own rule", None)):
            found = report(title, texts, ours, python(texts, language, sep, args.stress, rule), args.limit)
            failed |= bool(found and rule)
            rows += [(title, language, *d, text) for text, d in found]
    if args.save:
        lines = ["\t".join(row) for row in [("rule", "language", "source", "gem", "python", "text"), *rows]]
        args.save.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"\n{len(rows)} differences written to {args.save}")
    return 1 if failed and not args.file else 0


if __name__ == "__main__":
    sys.exit(main())
