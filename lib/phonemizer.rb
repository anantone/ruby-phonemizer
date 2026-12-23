# frozen_string_literal: true

require_relative 'phonemizer/version'
require 'open3'
require 'etc'

# A minimal wrap of espeak-ng for simple uses (calls the espeak-ng CLI
# directly). Its in-process twin, the phonemizer_ffi gem, has the same API.
#
#   apt install espeak-ng        # or brew install espeak-ng
#
# Text is UTF-8: input strings are read as UTF-8 whatever the locale (see
# #utf8) and espeak-ng's output is read as UTF-8 too.
#
# Thread safety: every access to the transcription cache goes through
# CACHE_LOCK, so Phonemizer may be called from several threads. espeak-ng
# calls are separate processes and run in parallel (+workers+ per batch).
#
# Backend contract (verified against espeak-ng 1.52):
#   espeak-ng -q --ipa -v <lang> --stdin
#   espeak-ng merges ALL of stdin into one text and prints the IPA with
#   words space-separated on one line, in input order. Newlines do NOT
#   isolate utterances, so each piece is sent in its own call (its own
#   stdin line) to guarantee per-word isolation. A piece is usually one
#   word, but a multi-word chunk inside one input element (no internal
#   punctuation) stays whole — words within it DO influence each other
#   (liaisons, pronounced final consonants).
module Phonemizer
  module_function

  DEFAULT_LANGUAGE = 'en-us'
  DEFAULT_WORKERS  = [Etc.nprocessors - 1, 1].max

  # espeak emits parenthesized language tags on language switches, e.g.
  # (en) / (fr) / (pt-br); the pattern covers any tag espeak may emit.
  LANG_SWITCH = /\((?:[a-z]{2,3}(?:-[a-z0-9]+)*)\)/

  # Marks of a number, which espeak-ng reads with it: a decimal point or
  # comma (3,14), % and $ after a number, spaced or not (12 %), $ before one
  # ($5). Elsewhere they are punctuation. The other symbols (=, <, #…) always
  # are: espeak-ng skips some of them without a word.
  NUMBER_MARK = /(?<=\d)[.,](?=\d)|(?<=\d|\d[ \u00A0\u202F])[%$]|\$(?=\d)/

  # Hyphens that stay in the word with hyphens: :join, those between two
  # letters (peut-être -> pøtɛtʁ). Except after s, x or z before a vowel or an
  # h: espeak-ng would make a liaison there, wrong after a noun (arcs-en-ciel
  # -> aʁkzɑ̃sjɛl). The scansion gem relies on it: it leaves a hyphen there to
  # mean "no liaison", and writes a space where there is one (États Unis).
  # (Capitals listed: up to Ruby 3.4, (?i:) misses the accented ones here.)
  VOWEL_OR_H = 'aeiouyhàâäéèêëîïôöùûüœæAEIOUYHÀÂÄÉÈÊËÎÏÔÖÙÛÜŒÆ'
  WORD_HYPHEN = /(?<=[\p{L}\p{M}])-(?=\p{L})(?!(?<=[sxzSXZ]-)[#{VOWEL_OR_H}])/

  # Characters espeak would try to pronounce; we split them out instead.
  # Apostrophes are EXCLUDED on purpose: they must stay inside the word
  # they elide (aujourd'hui, l'instar). Splitting on them transcribes the
  # halves separately and drops liaison consonants (oʒuʁdɥi -> oʒuʁ + yi).
  # Marks of a number (NUMBER_MARK) stay with it too.
  MARK = /[[:punct:]&&[^'’‘]]/
  PUNCT = /((?:(?!#{NUMBER_MARK})#{MARK})+)/
  PUNCT_JOIN = /((?:(?!#{NUMBER_MARK}|#{WORD_HYPHEN})#{MARK})+)/

  # A part cut out by PUNCT, as opposed to a piece that keeps a mark (3,14).
  ONLY_PUNCT = /\A#{MARK}+\z/

  HYPHEN_MODES = %i[split join].freeze

  LANGUAGE_SWITCH_MODES = %i[remove keep].freeze

  # Separator asked of espeak-ng between phones, then substituted: it never
  # occurs in IPA output. (#espeak_raw passes a one-byte phone_sep as is.)
  SEP_CHAR = "\x01"

  # Raised when espeak-ng is missing or fails. Subclasses RuntimeError so
  # existing `rescue RuntimeError` callers keep working.
  class Error < RuntimeError; end

  # Transcription cache keyed on [piece, language, separator mode] -> raw
  # IPA, as in phonemizer_ffi. Only the espeak-ng call is cached: the
  # formatting (stress stripping, separators, language tags) is cheap and
  # redone on each call, so calls that differ only in formatting options
  # share entries.
  #
  # Bounded: it never holds more than MAX_CACHE_SIZE entries. When a batch
  # would overflow it, it is wiped wholesale first. A batch's results come
  # from a batch-local map, never re-read from the cache, so an eviction can
  # never blank out a batch's output.
  #
  # Only ever accessed with CACHE_LOCK held.
  IPA_CACHE = {} # rubocop:disable Style/MutableConstant
  MAX_CACHE_SIZE = 50_000
  CACHE_LOCK = Mutex.new

  # ---------------------------------------------------------------- public API

  # Words: a String (one utterance) or Array of words; nil and other objects
  # are read through to_s.
  # Returns a String (or Array of Strings, matching the input shape).
  #
  # Options:
  #   language:        espeak voice, default "en-us"
  #   phone_sep:       inserted between phones, default "" (mɑ̃ʒe)
  #   word_sep:        joins multiword utterances,  default " "
  #   strip_stress:    remove ˈ ˌ from output,     default true
  #   language_switch: :remove (default) or :keep
  #   hyphens:         :split (default) transcribes the parts of a compound
  #                    apart, :join as one word (see WORD_HYPHEN)
  #   workers:         espeak-ng calls in flight, default DEFAULT_WORKERS
  #
  # Raises ArgumentError for an empty language, an unknown language_switch
  # or hyphens, workers that are not a positive Integer, text that is not UTF-8 or holds
  # a NUL byte; Phonemizer::Error when espeak-ng fails (e.g. unknown voice).
  def phonemize(words, language: DEFAULT_LANGUAGE, phone_sep: '',
                word_sep: ' ', strip_stress: true, language_switch: :remove,
                hyphens: :split, workers: DEFAULT_WORKERS)
    validate_language_switch!(language_switch)
    validate_hyphens!(hyphens)
    check_workers!(workers)
    options = { language: voice(language), phone_sep: phone_sep.to_s, word_sep: word_sep.to_s,
                strip_stress:, language_switch:, hyphens:, workers: }

    if words.is_a?(Array)
      phonemize_batch(words, **options)
    else
      phonemize_batch([words], **options).first
    end
  end

  # Clears the process-wide transcription cache. Useful between unrelated
  # batches (to free memory) or after an espeak-ng upgrade (stale entries).
  # Returns nil.
  def clear_cache
    CACHE_LOCK.synchronize { IPA_CACHE.clear }
    nil
  end

  # Raw transcription of one utterance, as espeak-ng prints it: stress
  # marks, liaison hyphens and language tags intact, surrounding whitespace
  # stripped. espeak-ng prints each clause (text up to a comma, a period…)
  # on its own line: the clauses are joined with a space, as
  # phonemizer_ffi does. Bypasses the cache.
  #
  # A phone_sep is passed to espeak-ng like --sep=<char>: a single-byte
  # separator as is, a longer one through the SEP_CHAR sentinel, substituted
  # afterwards. espeak-ng then separates phones with it and words with a
  # space (as phonemizer_ffi does).
  def espeak_raw(text, language, phone_sep: nil)
    sep = phone_sep.to_s
    text = utf8(text)
    language = voice(language)

    raw = if sep.empty?
            espeak(text, language)
          elsif sep.bytesize == 1
            espeak(text, language, "--sep=#{sep}")
          else
            espeak(text, language, "--sep=#{SEP_CHAR}").gsub(SEP_CHAR, sep)
          end
    raw.gsub(/ *\n */, ' ')
  end

  # ---------------------------------------------------------------- pipeline

  # Phonemizes a whole batch: split punctuation out of every unique word,
  # transcribe every unique clean piece once (cache-backed, +workers+
  # espeak-ng processes in parallel), then stitch each word back together
  # from a batch-local piece -> IPA map.
  def phonemize_batch(words, language:, phone_sep:, word_sep:,
                      strip_stress:, language_switch:, hyphens:, workers:)
    words = words.map { |w| utf8(w) }
    chunks_by_word = words.uniq.to_h { |w| [w, split_punctuation(w, hyphens)] }
    # Pieces are sent stripped: the whitespace around a piece (e.g. the
    # space in "hello, world") is restored as word_sep by #stitch.
    pieces = chunks_by_word.values.flatten.grep_v(ONLY_PUNCT).map(&:strip).reject(&:empty?).uniq
    ipa_map = transcribe_pieces(pieces, language, !phone_sep.empty?, workers:)

    words.map do |w|
      stitch(chunks_by_word[w], ipa_map, phone_sep:, word_sep:, strip_stress:,
                                         language_switch:)
    end
  end

  # pieces -> { piece => raw IPA }. Cache hits first, then one espeak-ng call
  # per missing piece. The returned map is batch-local, so evicting the
  # shared cache cannot lose anything this batch needs.
  def transcribe_pieces(pieces, language, separated, workers:)
    ipa_map = {}
    pending = CACHE_LOCK.synchronize do
      pieces.each_with_object([]) do |piece, todo|
        key = [piece, language, separated]
        IPA_CACHE.key?(key) ? ipa_map[piece] = IPA_CACHE[key] : todo << piece
      end
    end
    return ipa_map if pending.empty?

    fresh = transcribe_all(pending, language, separated, workers:)
    CACHE_LOCK.synchronize do
      IPA_CACHE.clear if IPA_CACHE.size + fresh.size > MAX_CACHE_SIZE
      fresh.each do |piece, ipa|
        IPA_CACHE[[piece, language, separated]] = ipa if IPA_CACHE.size < MAX_CACHE_SIZE
      end
    end
    ipa_map.merge(fresh)
  end

  # One espeak-ng call per piece (per-line isolation), drained by up to
  # +workers+ threads. In separator mode espeak-ng separates phones with
  # SEP_CHAR and words with a space (see #format_ipa). After a failed call the other threads stop at their
  # current piece, and the first error is raised once all have ended,
  # without a thread printing it on the way.
  def transcribe_all(pieces, language, separated, workers:)
    queue = Queue.new
    pieces.each { |p| queue << p }
    queue.close
    flags = separated ? ["--sep=#{SEP_CHAR}"] : []

    results = Array.new([workers, pieces.size].min) { {} }
    threads = results.map do |result|
      Thread.new do
        Thread.current.report_on_exception = false
        while (piece = queue.pop)
          result[piece] = espeak(piece, language, *flags)
        end
      rescue StandardError
        queue.clear
        raise
      end
    end
    wait_for(threads)
    results.reduce({}, :merge!)
  end

  # Joins every thread, then raises the first error one of them raised.
  def wait_for(threads)
    failure = nil
    threads.each do |thread|
      thread.join
    rescue StandardError => e
      failure ||= e
    end
    raise failure if failure
  end

  # One espeak-ng call. Returns its output read as UTF-8 (whatever the
  # locale), stripped.
  def espeak(text, language, *flags)
    args = ['espeak-ng', '-q', '--ipa', '-v', language, *flags, '--stdin']
    # NB: text + "\n", not text << "\n" — << would mutate the caller's string
    out, err, status = begin
      Open3.capture3(*args, stdin_data: "#{text}\n")
    rescue Errno::ENOENT
      raise Error, 'espeak-ng not found on PATH ' \
                   '(apt install espeak-ng / brew install espeak-ng)'
    end

    unless status.success?
      raise Error, "espeak-ng failed (#{status.exitstatus}): #{String.new(err, encoding: Encoding::UTF_8).scrub.strip}"
    end

    String.new(out, encoding: Encoding::UTF_8).strip
  end

  # utterance -> [piece, punct, piece, punct, ...]. The whitespace around
  # the whole utterance is dropped; the whitespace next to punctuation stays
  # in the pieces, for #stitch.
  # hyphens: :join keeps those of WORD_HYPHEN in the pieces.
  def split_punctuation(word, hyphens = :split)
    word.strip.split(hyphens == :join ? PUNCT_JOIN : PUNCT).reject(&:empty?)
  end

  # Reassemble one utterance: punctuation back in place, separators applied.
  # ipa_map maps each (stripped) chunk piece to its raw IPA. Whitespace
  # around a piece — a word boundary next to punctuation — becomes word_sep.
  def stitch(parts, ipa_map, phone_sep:, word_sep:, strip_stress:,
             language_switch:)
    parts.map do |part|
      next part if ONLY_PUNCT.match?(part) # punctuation: verbatim

      core = part.strip
      next word_sep if core.empty? # whitespace between two punctuation runs

      raw = ipa_map.fetch(core) { raise Error, "internal: no transcription for #{core.inspect}" }
      lead  = part.match?(/\A\s/) ? word_sep : ''
      trail = part.match?(/\s\z/) ? word_sep : ''
      lead + format_ipa(raw, phone_sep:, word_sep:, strip_stress:, language_switch:) + trail
    end.join
  end

  # Raw espeak-ng output for one piece -> final string.
  #
  # Contiguous mode (phone_sep ""): words are separated by whitespace.
  # Separator mode: phones are separated by SEP_CHAR and words by a space
  # (see #transcribe_all). A bare --sep would not do: with spaces between
  # phones, an empty phone (state-of-the-art) looks like the end of a word.
  # Working on tokens rather than substituting characters keeps a removed
  # tag or stress mark from leaving an empty phone or a spurious boundary.
  # With strip_stress, the "-" espeak-ng emits as a liaison marker (e.g.
  # "les amis" -> "le-z ami") is dropped in both modes: a user-chosen "-"
  # phone separator is only inserted afterwards, so it always survives.
  def format_ipa(raw, phone_sep:, word_sep:, strip_stress:, language_switch:)
    raw = raw.gsub(LANG_SWITCH, '') if language_switch == :remove
    clean = ->(tok) { strip_stress ? tok.delete('ˈˌ-') : tok }

    if phone_sep.empty?
      raw.split.map(&clean).reject(&:empty?).join(word_sep)
    else
      raw.split.filter_map do |word|
        phones = word.split(SEP_CHAR).map(&clean).reject(&:empty?)
        phones.join(phone_sep) unless phones.empty?
      end.join(word_sep)
    end
  end

  # ---------------------------------------------------------------- input

  # Text as UTF-8: nil and other objects through to_s; US-ASCII and binary
  # strings, which say nothing of the characters beyond ASCII (files read
  # under LANG=C, binary reads), are read as UTF-8 bytes; strings in another
  # encoding are converted. Raises ArgumentError for bytes that are not
  # UTF-8 and for a NUL byte, at which espeak-ng would stop reading.
  def utf8(text)
    text = text.to_s
    text = case text.encoding
           when Encoding::UTF_8 then text
           when Encoding::US_ASCII, Encoding::BINARY then String.new(text, encoding: Encoding::UTF_8)
           else text.encode(Encoding::UTF_8)
           end
    raise ArgumentError, "text is not valid UTF-8: #{text.b.inspect[0, 60]}" unless text.valid_encoding?
    raise ArgumentError, "text contains a NUL byte: #{text.inspect[0, 60]}" if text.include?("\0")

    text
  rescue EncodingError => e
    raise ArgumentError, "text cannot be converted to UTF-8 (#{e.message})"
  end

  # The espeak-ng voice name: a String or a Symbol, never empty (espeak-ng
  # would silently use its default voice).
  def voice(language)
    name = language.to_s
    return name unless name.strip.empty?

    raise ArgumentError, "language must name an espeak-ng voice, got #{language.inspect}"
  end

  def validate_hyphens!(hyphens)
    return if HYPHEN_MODES.include?(hyphens)

    raise ArgumentError, "hyphens must be :split or :join, got #{hyphens.inspect}"
  end

  def validate_language_switch!(language_switch)
    return if LANGUAGE_SWITCH_MODES.include?(language_switch)

    raise ArgumentError,
          "language_switch must be :remove or :keep, got #{language_switch.inspect}"
  end

  def check_workers!(workers)
    return if workers.is_a?(Integer) && workers.positive?

    raise ArgumentError, "workers must be a positive Integer (got #{workers.inspect})"
  end

  # Internals: callable from inside the module, not part of the public API.
  # The public constants are VERSION, Error, DEFAULT_LANGUAGE, DEFAULT_WORKERS
  # and MAX_CACHE_SIZE, as in phonemizer_ffi.
  private_class_method :phonemize_batch, :transcribe_pieces, :transcribe_all, :wait_for,
                       :espeak, :split_punctuation, :stitch, :format_ipa, :utf8, :voice,
                       :validate_language_switch!, :validate_hyphens!, :check_workers!
  private_constant :LANG_SWITCH, :NUMBER_MARK, :VOWEL_OR_H, :WORD_HYPHEN, :MARK, :PUNCT, :PUNCT_JOIN, :ONLY_PUNCT,
                   :HYPHEN_MODES, :LANGUAGE_SWITCH_MODES, :SEP_CHAR, :IPA_CACHE, :CACHE_LOCK
end

require_relative 'phonemizer/cli'
