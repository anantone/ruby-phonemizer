# Changelog

## 1.1.0 - 2026-12-23

- **The marks of a number are read with it**: a decimal point or comma, `%` and `$` after a number, `$` before one. `3,14` gives `tʁwa viʁɡyl katɔʁz` (was `tʁwa,katɔʁz`) and `12 %` gives `duz puʁsɑ̃` (was `duz %`). Elsewhere these marks stay punctuation, as do the other symbols, ranges and times.
- **New option `hyphens:`** (`--join-hyphens` on the command line). `:split`, the default, transcribes the parts of a compound apart, as before; `:join` has espeak-ng read it whole: `pøtɛtʁ` for « peut-être » instead of `pø-ɛtʁ`. A hyphen after s, x or z and before a vowel or an h stays a cut, so that « arcs-en-ciel » gets no false liaison.
- With `phone_sep`, phones are asked of espeak-ng with the `\x01` separator, as in phonemizer_ffi, instead of spaces: an empty phone (in `state-of-the-art` read whole) no longer cuts the word in two.
- `compare/compare.py` compares the gem with Python's phonemizer.

## 1.0.0 - 2026-12-07

Aligned on phonemizer_ffi, its in-process twin: same public API, same `espeak_raw`, same option checks, same executable (plus `-j`), bounded cache, thread-safe.

### Breaking changes

`Phonemizer.phonemize` called with valid text and options is unaffected: byte-identical output, checked on French, English and German lines and words with six option sets. Code that relied on internals, on loose inputs or on `espeak_raw` with a separator must be adapted:

- Internal helpers (`phonemize_batch`, `stitch`, `split_punctuation`, `format_ipa`, `transcribe_all`, `check_workers!`) are now private; the public API is `phonemize`, `espeak_raw`, `clear_cache` and `main`, as in phonemizer_ffi. `phonemize_batch` was documented: pass an Array to `phonemize` instead, which does the same.
- Internal constants are now private (`private_constant`): `IPA_CACHE`, `CACHE_LOCK`, `PUNCT`, `LANG_SWITCH`, `LANGUAGE_SWITCH_MODES`, `SEP_CHAR`. The public ones are `VERSION`, `Error`, `DEFAULT_LANGUAGE`, `DEFAULT_WORKERS` and `MAX_CACHE_SIZE`, as in phonemizer_ffi.
- `espeak_raw` with a `phone_sep` passes it to espeak-ng like `--sep=<char>` again (phones separated by it, words by a space; a separator longer than one byte goes through a sentinel), as phonemizer_ffi does and as 0.5.2 did; 0.5.3 had called espeak-ng with a bare `--sep` whatever the separator. Its output is now stripped (no trailing newline), and the clauses espeak-ng prints on separate lines are joined with a space, as in phonemizer_ffi.
- Refused with `ArgumentError` instead of being used silently or failing deep inside: a `nil` or empty `language` (espeak-ng used its default voice), a `language_switch` other than `:remove` or `:keep` (it kept the tags), a NUL byte in the text (espeak-ng stopped reading there), bytes that are not UTF-8.
- `clear_cache` returns `nil` (it returned the new empty Hash).
- No more `WARNING: espeak-ng returned no output` on stderr: a library does not print.

### Fixes

- Works outside a UTF-8 locale (`LANG=C`: cron, a service, a bare container). espeak-ng's output was read in the locale's encoding, so the first non-ASCII phone raised `invalid byte sequence in US-ASCII`, in the library and the executable alike. Text in another encoding is converted to UTF-8, US-ASCII and binary strings are read as UTF-8 bytes.
- When an espeak-ng call failed (unknown voice, espeak-ng missing), each worker thread printed its backtrace on stderr before the error reached the caller, and the other threads went on calling espeak-ng. Now the error is raised once all threads have stopped, and nothing is printed.
- `phone_sep: nil` raised `NoMethodError`, and a Symbol `language` a `TypeError`: they now mean `""` and the voice of that name, as in phonemizer_ffi.
- Whitespace at either end of the text no longer becomes a word separator (since 0.5.3, `"hello "` gave `"həloʊ "` and `" , hello"` gave `" , həloʊ"`); whitespace next to punctuation inside the text still does. As in phonemizer_ffi.

### Changes

- Cache: what is cached is espeak-ng's transcription of each piece, keyed on `(piece, language, separator mode)`, so calls that differ only in formatting share it; at most `MAX_CACHE_SIZE` (50,000) entries, emptied when a batch would overflow it, without losing that batch's results. Every access goes through `CACHE_LOCK`: the gem is now thread-safe (the README said it was not).
- Executable: its code moves to `Phonemizer.main` (`lib/phonemizer/cli.rb`), as in phonemizer_ffi; new `-f/--file PATH` and `-v/--version`; lines read from a file or stdin are stripped; files and stdin are read as UTF-8; a line that is not UTF-8 is reported by its number; a missing `--file`, an unreadable file and bad text are reported on stderr with exit status 1, without a backtrace; `bin/phonemize` runs from a checkout without `-Ilib`.
- README: the punctuation example showed the output from before 0.5.3; espeak-ng version tested (1.52); sections on text encoding and development.
- Development: `rake` runs the specs and RuboCop, as in phonemizer_ffi.
- Minimum Ruby is now 3.3 (was 3.1). Ruby 3.1 and 3.2 are end-of-life and the suite was only run on Ruby 3.4 and 4.0; it now runs on 3.3, 3.4 and 4.0 with the same results. Version 0.5.3 stays installable on Ruby 3.1 and 3.2.
- `rake other_rubies`: runs the specs under the other rbenv Rubies the gemspec accepts (the newest of each minor version) and fails when the gemspec's minimum Ruby is not installed. For use before a release, after the specs under the current Ruby.
- Development: RuboCop joins the development dependencies, so `bundle exec rubocop` works. `.rubocop.yml` keeps only the settings this gem needs (the others had come from another project), with comments in English; the Metrics limits are unchanged.

## 0.5.3 - 2026-11-26

- Fix `phone_sep:`: espeak-ng is now called with a bare `--sep` and the separator is inserted by `stitch`. Passing `--sep=<char>` made espeak-ng use that char between phones but a single space between words, so word boundaries were lost (`"l-e--z-a-m-i"` for `les amis`) and language-tag removal left empty phones (`"l-ə---w-aɪ-f-aɪ-"`). Multi-character separators now work. With `strip_stress`, the espeak liaison `-` is dropped in separator mode too; a user-chosen `-` separator is unaffected
- Fix lost word boundaries next to punctuation: `"hello, world"` now gives `"həloʊ, wɜːld"` (was `"həloʊ,wɜːld"`); whitespace around punctuation becomes `word_sep`
- Removing a language tag no longer leaves a doubled separator (`"vi fi"`, was `"vi  fi"`)
- `workers:` must be a positive Integer; `0` used to return empty strings silently, now raises `ArgumentError`
- New `Phonemizer::Error` (subclass of `RuntimeError`) for espeak-ng failures; a missing espeak-ng binary raises it with an install hint instead of a raw `Errno::ENOENT`
- `phonemize` executable: shebang moved to line 1 (it was after the magic comment, so `./bin/phonemize` didn't run and `gem build` warned); reads lines from stdin when given no argument (prints usage if stdin is a terminal); a file is only detected when it is the single argument; invalid options and errors print to stderr and exit 1

## 0.5.2 - 2026-11-25

- RuboCop: `.rubocop.yml` added (TargetRubyVersion 3.1, NewCops disabled, single quotes, Metrics limits raised to the current state, BlockLength not applied to spec/); autocorrections applied; 0 offenses, specs unchanged

## 0.5.1 - 2026-11-24

- RDoc: document the remaining public methods (`clear_cache`, `phonemize_batch` with `@param`/`@return`); add an `rdoc` task to the Rakefile (`rake rdoc` generates the HTML docs, README as home page) and `rdoc` as a development dependency
- YARD support for rubydoc.info: `.yardopts` file (markdown markup, README as front page), `rake yard` task in the Rakefile (aliased as `rake doc`, generates `doc/`); `yard` and `kramdown` added as development dependencies; gemspec metadata (`source_code_uri`, `changelog_uri`, `bug_tracker_uri`, `documentation_uri`) pointing at the GitHub repo and `https://rubydoc.info/gems/phonemizer`; documentation link added to the README. Documentation-only change

## 0.5.0 - 2026-11-18

- Add option flags to the `phonemize` executable — `-l/--language`, `-p/--phone-sep`, `-w/--word-sep`, `-s/--[no-]strip-stress`, `-k/--keep-language-switch`, `-j/--workers`, `-h/--help` — forwarded as keyword options to `Phonemizer.phonemize`; document command-line usage in README
- Bump version to 0.5.0

## 0.4.1 - 2026-11-18

- Add file handling to the `phonemize` executable: a file path argument is phonemized line by line (747f019 "Add file handling for phonemization input")
- Bump version to 0.4.1

## 0.4.0 - 2026-11-17

- Fix `phonemize` executable: `require "phonemizer"` and call `Phonemizer.phonemize` so the bin actually loads (fef5376 "Fix executable")
- Bump version to 0.4.0

## 0.3.0 - 2026-11-17

- Add `phonemize` executable (`bin/phonemize`), registered via `spec.executables` in the gemspec (46e6b24 "Add executable")
- Bump version to 0.3.0

## 0.2.0 - 2026-11-17

- Bump version to 0.2.0 (e44dbf1)
- Add `workers:` option to `Phonemizer.phonemize` to cap parallel espeak-ng calls (default `DEFAULT_WORKERS`, CPU count - 1); memoize cache keys and skip copying the input array when it already holds strings (e44dbf1 "Small improvements")
- Rubocop cleanup across lib, specs, Rakefile and gemspec; README links to the espeak-ng supported languages list (1c4d814 "Rubocop and supported languages")
- Document Ruby 3.1+ requirement in README (1632080 "Small improvements")

## 0.1.0 - 2026-11-15

Initial release.
