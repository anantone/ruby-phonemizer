phonemizer
============

[![Gem Version](https://img.shields.io/gem/v/phonemizer.svg)](https://rubygems.org/gems/phonemizer)
[![MIT License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Documentation](https://img.shields.io/badge/docs-rubydoc.info-blue.svg)](https://rubydoc.info/gems/phonemizer)

A minimal Ruby wrapper around [espeak-ng](https://github.com/espeak-ng/espeak-ng) for simple word-to-IPA phonemization, with caching and parallelism. Supports [these languages](https://github.com/espeak-ng/espeak-ng/blob/master/docs/languages.md).

> **Phonemizing a large batch?** Each word here costs one fork+exec of the `espeak-ng` CLI. For big lexicons, see [`phonemizer_ffi`](https://rubygems.org/gems/phonemizer_ffi) — a drop-in replacement with the same `Phonemizer.phonemize` API that calls `libespeak-ng` in-process via FFI instead (no process spawned per word), typically ~40x faster on batches. The output is the same, punctuation included (before 1.0.0, phonemizer_ffi dropped the space next to punctuation, `həloʊ,wɜːld` for `hello, world`, and left a liaison hyphen with `phone_sep`). With `strip_stress: false`, stress marks can differ on a few words: espeak-ng's CLI and its library don't stress them alike.


Requirements
----------------------------------------------------------------

- Ruby 3.3+
- **espeak-ng** command-line tool must be installed (tested with espeak-ng 1.52):
  ```bash
  apt install espeak-ng     # Debian/Ubuntu
  brew install espeak-ng    # macOS
  ```


Installation
----------------------------------------------------------------

Add to your Gemfile:

```ruby
gem "phonemizer"
```

Or install directly:

```bash
gem install phonemizer
```


Usage
----------------------------------------------------------------

```ruby
require "phonemizer"

# Single word
Phonemizer.phonemize("manger", language: "fr-fr")
# => "mɑ̃ʒe"

# Batch - pass an Array, get an Array back (same order)
Phonemizer.phonemize(["docteur", "tableau", "pastille"], language: "fr-fr")
# => ["dɔktœʁ", "tablo", "pastij"]
```


Options
----------------------------------------------------------------

```ruby
Phonemizer.phonemize(
  "les amis",
  language:        "fr-fr",    # espeak voice (default "en-us")
  phone_sep:       "",         # separator between phones ("" = contiguous)
  word_sep:        " ",        # separator between words in one utterance
  strip_stress:    true,       # remove stress marks and liaison hyphens
  language_switch: :remove,    # :remove or :keep, for inline (fr)/(en) tags
  hyphens:         :split,     # :split or :join, for compounds (see Hyphens)
  workers:         DEFAULT_WORKERS  # parallel espeak-ng calls (default: CPUs - 1)
)
```

Separate each phone explicitly:

```ruby
Phonemizer.phonemize("tableau", language: "fr-fr", phone_sep: " ")
# => "t a b l o"
```

Keep the language-switch markers espeak emits mid-utterance:

```ruby
Phonemizer.phonemize("le célèbre Schwarzenegger", language: "fr-fr", language_switch: :keep)
# => "lə selɛbʁ (en)ʃwɔːzənɛɡə(fr)"
```

Bad options raise `ArgumentError`: an empty or `nil` `language` (espeak-ng would silently use its default voice), a `language_switch` other than `:remove` or `:keep`, a `hyphens` other than `:split` or `:join`, `workers` that is not a positive Integer. `nil` separators count as empty ones, and a Symbol language as its name.


Text encoding
----------------------------------------------------------------

Text is read as UTF-8, whatever the system's locale:

- strings in another encoding (ISO-8859-1…) are converted to UTF-8;
- US-ASCII and binary strings are read as UTF-8 bytes (a file read under `LANG=C` comes out as US-ASCII);
- bytes that are not UTF-8, and the NUL byte (at which espeak-ng would stop reading), raise `ArgumentError`;
- `nil` and other objects in a word list are read through `to_s`.

The output is always UTF-8.


Command line
----------------------------------------------------------------

The `phonemize` executable exposes the same options as flags (it is the same as phonemizer_ffi's `phonemize_ffi`, plus `-j`). Pass text as arguments, a file to phonemize line by line, or pipe lines on stdin:

```bash
phonemize "hello world"
phonemize -l fr-fr "les amis"
phonemize -l fr-fr --file words.txt > words.ipa
phonemize -l fr-fr words.txt > words.ipa
cat words.txt | phonemize -l fr-fr
```

Input, in order of precedence: `--file PATH`; a single argument naming an existing file; text arguments, joined as one utterance; stdin when it is not a terminal. With a file or stdin, each line is stripped and blank lines are skipped, one line of IPA per remaining line. Files and stdin are read as UTF-8 whatever the locale, and a line that is not UTF-8 is reported by its number. A single argument that happens to name a file is read as that file: use `--file` to be explicit. Errors go to stderr, with exit status 1 and no backtrace.

```bash
phonemize --help
# Usage: phonemize [options] [text | file]   (no argument: read lines from stdin)
#     -l, --language LANG           espeak voice (default: en-us)
#     -p, --phone-sep SEP           separator between phones (default: none)
#     -w, --word-sep SEP            separator between words (default: space)
#     -s, --[no-]strip-stress       strip stress marks and liaison hyphens (default: yes)
#     -k, --keep-language-switch    keep inline (en)/(fr) language tags (default: remove)
#         --join-hyphens            read a compound as one word (default: its parts apart)
#     -j, --workers N               parallel espeak-ng calls (default: CPUs - 1)
#     -f, --file PATH               phonemize PATH line by line
#     -v, --version                 show version
#     -h, --help                    show this help
```

```bash
phonemize -l fr-fr -p " " tableau
# => t a b l o
```


Punctuation
----------------------------------------------------------------

Punctuation is preserved verbatim and never sent to espeak, so whole sentences pass through cleanly:

```ruby
Phonemizer.phonemize("Bonjour, comment ça va ?", language: "fr-fr")
# => "bɔ̃ʒuʁ, kɔmɑ̃ sa va ?"
```

Apostrophes are kept inside the word on purpose, so elisions stay intact and liaison consonants aren't lost:

```ruby
Phonemizer.phonemize("aujourd'hui", language: "fr-fr")
# => "oʒuʁdyi"
```

The marks of a number are read with it: a decimal point or comma, `%` and `$` after a number, `$` before one. Elsewhere they are punctuation, like all other symbols (`=`, `&`, `#`…), a range (`1914-1918`) or a time (`10:30`). A list of numbers without spaces (`1,2,3`) is read as a decimal.

```ruby
Phonemizer.phonemize("3,14 (ou 12 %)", language: "fr-fr")
# => "tʁwa viʁɡyl katɔʁz (u duz puʁsɑ̃)"
```

### Hyphens

By default the parts of a compound are transcribed apart, and the hyphen is kept. With `hyphens: :join`, a hyphen between two letters stays in the word, which espeak-ng reads whole:

```ruby
Phonemizer.phonemize("peut-être", language: "fr-fr")                  # => "pø-ɛtʁ"
Phonemizer.phonemize("peut-être", language: "fr-fr", hyphens: :join)  # => "pøtɛtʁ"
```

A hyphen after `s`, `x` or `z` and before a vowel or an `h` is always a cut, so that « arcs-en-ciel » gets no false liaison (`aʁkzɑ̃sjɛl`). The other side of it: « États-Unis » or « dix-huit » do not get theirs. Write a space instead of the hyphen where there is a liaison.


Caching
----------------------------------------------------------------

The espeak-ng transcription of each piece of text is cached per `(piece, language, separator mode)`, as in phonemizer_ffi: useful when the same forms recur across a large lexicon. The formatting (stress marks, separators, language tags) is redone on each call, so calls that differ only in those options share the cache.

The cache holds at most `Phonemizer::MAX_CACHE_SIZE` (50,000) entries; a batch that would overflow it empties it first, which never loses any of that batch's results. Call `clear_cache` to free memory or start fresh (for instance after upgrading espeak-ng); it returns `nil`:

```ruby
Phonemizer.clear_cache
```


Thread Safety
----------------------------------------------------------------

This gem is **thread-safe**: every access to the cache goes through an internal process-wide mutex. The espeak-ng calls themselves are separate processes and run in parallel, up to `workers` per call. Two threads asking for the same new word at the same moment may both call espeak-ng for it; they get the same result.

If an espeak-ng call fails, the error (`Phonemizer::Error`) reaches the caller once the batch's other calls have stopped; nothing is printed on the way.


API Reference
----------------------------------------------------------------

### `Phonemizer.phonemize(words, **options)`

Phonemize text to IPA. Returns a String for String input, Array for Array input.

**Arguments:**
- `words` — String or Array of Strings (see [Text encoding](#text-encoding))
- `language` — espeak voice (default: `"en-us"`)
- `phone_sep` — separator between phones (default: `""`)
- `word_sep` — separator between words in multi-word input (default: `" "`)
- `strip_stress` — remove stress marks ˈ ˌ and liaison hyphens (default: `true`)
- `language_switch` — `:remove` or `:keep` for inline language tags (default: `:remove`)
- `hyphens` — `:split` or `:join` for compounds, see [Hyphens](#hyphens) (default: `:split`)
- `workers` — max parallel espeak-ng calls, a positive Integer (default: `Phonemizer::DEFAULT_WORKERS`, CPU count - 1, min 1)

Raises `ArgumentError` for a bad option or text (see [Options](#options) and [Text encoding](#text-encoding)), `Phonemizer::Error` (a `RuntimeError`) when espeak-ng is missing or fails, for instance on an unknown voice.

### `Phonemizer.espeak_raw(text, language, phone_sep: nil)`

Low-level: one espeak-ng call, uncached. Returns the raw IPA as espeak-ng prints it (stress marks, liaison hyphens and language tags intact), stripped of surrounding whitespace, its clauses (espeak-ng prints one per line) joined with a space. The same as phonemizer_ffi's, stress marks aside.

**Arguments:**
- `text` — text to phonemize
- `language` — espeak voice
- `phone_sep` — when non-empty, passed to espeak-ng like `--sep=<char>`: phones are separated by it and words by a space. A separator longer than one byte goes through a sentinel character, substituted afterwards.

Raises like `phonemize`.

### `Phonemizer.clear_cache`

Clear the internal phonemization cache. Returns `nil`.

### `Phonemizer.main(argv = ARGV)`

The `phonemize` executable (see [Command line](#command-line)). Exits the process.

### Constants

`Phonemizer::VERSION`, `Phonemizer::Error` (see above), `Phonemizer::DEFAULT_LANGUAGE` (`"en-us"`), `Phonemizer::DEFAULT_WORKERS` (CPU count - 1, min 1) and `Phonemizer::MAX_CACHE_SIZE` (50,000), as in phonemizer_ffi. The gem's other constants are private.


Reading from a File
----------------------------------------------------------------

On the command line, pass a file with `--file` (or as the only argument) — the executable phonemizes it line by line (see [Command line](#command-line)):

```bash
phonemize -l fr-fr --file words.txt > words.ipa
```

In Ruby, `phonemize` accepts any Array of Strings and returns an Array in the same order, so a wordlist is a one-liner when you want the result in memory:

```ruby
lines = File.readlines("words.txt", chomp: true).reject(&:empty?)
ipa = Phonemizer.phonemize(lines, language: "fr-fr") # Array of IPA strings, same order
```


Development
----------------------------------------------------------------

```bash
bundle install
bundle exec rake              # specs + rubocop
bundle exec rspec             # specs only
bundle exec rake yard         # docs into doc/
bundle exec rake other_rubies # before a release: specs under the other installed Rubies (rbenv)
```

The integration specs need espeak-ng on the PATH; without it they are skipped.


Comparison with Python
----------------------------------------------------------------

`compare/compare.py` compares this gem with Python's [phonemizer](https://pypi.org/project/phonemizer/) 3.6.0, which calls espeak-ng too (`pip install phonemizer`):

```bash
python3 compare/compare.py                                  # the sentences of compare/fr.txt and en.txt
python3 compare/compare.py -l fr-fr novel.txt               # counts and the most frequent differences
python3 compare/compare.py -l fr-fr novel.txt --save d.tsv  # also writes every difference to a file
python3 compare/compare.py --gem phonemizer_ffi             # phonemizer_ffi, checked out next to this gem
python3 compare/compare.py -l fr-fr novel.txt --join-hyphens  # with hyphens: :join
```

It makes two comparisons:

- **With the same punctuation rule**, the text is cut where this gem cuts it. The two must then agree, and do on *Les Châtiments* (Victor Hugo, 51,850 words). Only `--stress` shows differences, on lone words such as `the`, which espeak-ng's CLI stresses and its library does not.
- **With Python's own rule**, hyphens and symbols such as `=` or `&` go to espeak-ng, whereas this gem keeps them out of it. On the same book there are 501 differences, nearly all on hyphens, and 23 with `hyphens: :join`.


Contributing
----------------------------------------------------------------

Bug reports and pull requests are welcome on [GitHub](https://github.com/anantone/ruby-phonemizer).


License
----------------------------------------------------------------

MIT
