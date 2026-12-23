# frozen_string_literal: true

# The phonemize executable's code: Phonemizer.main and its helpers.
module Phonemizer
  module_function

  # Command-line entry point used by the phonemize executable (the same as
  # phonemizer_ffi's). Input, in order of precedence: --file PATH; a single
  # argument naming an existing regular file; text arguments (joined as one
  # utterance); stdin (one utterance per line) when it is not a TTY. Files
  # and stdin are read as UTF-8 whatever the locale. Errors are reported on
  # stderr with exit status 1, without a backtrace.
  def main(argv = ARGV)
    options = { language: DEFAULT_LANGUAGE, phone_sep: '', word_sep: ' ', strip_stress: true,
                language_switch: :remove, workers: DEFAULT_WORKERS }
    file = nil
    parser = cli_parser(options) { |path| file = path }
    parser.parse!(argv)

    if (text = cli_input(argv, file))
      cli_batch(text, options)
    elsif argv.empty?
      warn parser
      exit 1
    else
      puts phonemize(argv.join(' '), **options)
    end
  rescue OptionParser::ParseError, Error, ArgumentError, EncodingError, SystemCallError => e
    warn "#{File.basename($PROGRAM_NAME)}: #{e.message}"
    exit 1
  end

  # The text to read line by line, as UTF-8: the --file, stdin when it is
  # not a terminal, or a single argument naming an existing regular file.
  # nil otherwise (text arguments, or nothing to read).
  def cli_input(argv, file)
    if file
      File.read(file, encoding: Encoding::UTF_8)
    elsif argv.empty?
      $stdin.read.force_encoding(Encoding::UTF_8) unless $stdin.tty?
    elsif argv.size == 1 && File.file?(argv[0])
      File.read(argv[0], encoding: Encoding::UTF_8)
    end
  end

  # Phonemizes text line by line (blank lines skipped, lines stripped).
  # A line that is not UTF-8 is refused with its number.
  def cli_batch(text, options)
    lines = text.lines
    bad = lines.index { |line| !line.valid_encoding? }
    raise ArgumentError, "line #{bad + 1} is not valid UTF-8" if bad

    lines = lines.map(&:strip).reject(&:empty?)
    phonemize(lines, **options).each { |line| puts line } unless lines.empty?
  end

  def cli_parser(options, &on_file)
    require 'optparse'

    OptionParser.new do |o|
      o.banner = "Usage: #{File.basename($PROGRAM_NAME)} [options] [text | file]   " \
                 '(no argument: read lines from stdin)'
      o.on('-l', '--language LANG',
           "espeak voice (default: #{DEFAULT_LANGUAGE})") { |v| options[:language] = v }
      o.on('-p', '--phone-sep SEP',
           'separator between phones (default: none)') { |v| options[:phone_sep] = v }
      o.on('-w', '--word-sep SEP',
           'separator between words in one utterance (default: space)') { |v| options[:word_sep] = v }
      o.on('-s', '--[no-]strip-stress',
           'strip stress marks and liaison hyphens (default: yes)') { |v| options[:strip_stress] = v }
      o.on('-k', '--keep-language-switch',
           'keep inline (en)/(fr) language tags (default: remove)') { options[:language_switch] = :keep }
      o.on('--join-hyphens',
           'read a compound as one word (default: its parts apart)') { options[:hyphens] = :join }
      o.on('-j', '--workers N', Integer,
           "parallel espeak-ng calls (default: #{DEFAULT_WORKERS})") { |v| options[:workers] = v }
      o.on('-f', '--file PATH', 'phonemize PATH line by line', &on_file)
      o.on('-v', '--version', 'show version') do
        puts VERSION
        exit
      end
      o.on('-h', '--help', 'show this help') do
        puts o
        exit
      end
    end
  end

  private_class_method :cli_input, :cli_batch, :cli_parser
end
