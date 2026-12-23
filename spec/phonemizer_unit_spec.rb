# frozen_string_literal: true

RSpec.describe Phonemizer do
  describe 'LANG_SWITCH' do
    it 'matches simple language tags' do
      expect('(fr)').to match(Phonemizer.const_get(:LANG_SWITCH))
      expect('(en)').to match(Phonemizer.const_get(:LANG_SWITCH))
    end

    it 'matches regional tags' do
      expect('(pt-br)').to match(Phonemizer.const_get(:LANG_SWITCH))
      expect('(en-us)').to match(Phonemizer.const_get(:LANG_SWITCH))
    end

    it 'does not match non-tag parentheses' do
      expect('(1)').not_to match(Phonemizer.const_get(:LANG_SWITCH))
      expect('(toolongtag)').not_to match(Phonemizer.const_get(:LANG_SWITCH))
    end
  end

  describe 'PUNCT' do
    it 'matches ordinary punctuation' do
      expect(',').to match(Phonemizer.const_get(:PUNCT))
      expect('...').to match(Phonemizer.const_get(:PUNCT))
      expect('?!').to match(Phonemizer.const_get(:PUNCT))
    end

    it 'does NOT match apostrophes (they stay inside elided words)' do
      expect("'").not_to match(Phonemizer.const_get(:PUNCT))
      expect('’').not_to match(Phonemizer.const_get(:PUNCT))
      expect('‘').not_to match(Phonemizer.const_get(:PUNCT))
    end
  end

  describe '.split_punctuation' do
    it 'splits a word with no punctuation into a single chunk' do
      expect(described_class.send(:split_punctuation, 'tableau')).to eq(['tableau'])
    end

    it 'keeps punctuation as its own chunks' do
      expect(described_class.send(:split_punctuation, 'bonjour,'))
        .to eq(['bonjour', ','])
    end

    it 'handles leading and trailing punctuation' do
      expect(described_class.send(:split_punctuation, '(go)'))
        .to eq(['(', 'go', ')'])
    end

    it 'never yields empty chunks' do
      expect(described_class.send(:split_punctuation, '...')).to eq(['...'])
    end

    it 'keeps a multi-word chunk whole so cross-word liaison can happen' do
      # A space is not punctuation: "les amis" stays one chunk, so espeak-ng
      # sees both words together and emits the liaison ("le-z amˈi").
      expect(described_class.send(:split_punctuation, 'les amis')).to eq(['les amis'])
    end

    it 'drops the whitespace around the utterance, not the whitespace next to punctuation' do
      expect(described_class.send(:split_punctuation, '  bonjour, comment ')).to eq(['bonjour', ',', ' comment'])
    end

    it 'keeps a decimal mark, % and $ with their number' do
      ['3,14', '1,234.56', '12 %', "12\u00A0%", '12%', '$5.50', '5 $'].each do |text|
        expect(described_class.send(:split_punctuation, text)).to eq([text])
      end
      expect(described_class.send(:split_punctuation, '(12 %).')).to eq(['(', '12 %', ').'])
    end

    it 'cuts at these marks elsewhere, and at the other symbols' do
      expect(described_class.send(:split_punctuation, '12, 13.')).to eq(['12', ',', ' 13', '.'])
      expect(described_class.send(:split_punctuation, 'le % de')).to eq(['le ', '%', ' de'])
      expect(described_class.send(:split_punctuation, '1914-1918')).to eq(%w[1914 - 1918])
      expect(described_class.send(:split_punctuation, '2+2=4')).to eq(%w[2 + 2 = 4])
    end

    it 'cuts at hyphens, or keeps those between two letters with :join' do
      expect(described_class.send(:split_punctuation, 'peut-être')).to eq(%w[peut - être])
      expect(described_class.send(:split_punctuation, 'peut-être', :join)).to eq(['peut-être'])
      expect(described_class.send(:split_punctuation, '1914-1918 - a--b', :join))
        .to eq(['1914', '-', '1918 ', '-', ' a', '--', 'b'])
    end

    it 'still cuts with :join after s, x or z before a vowel or an h (no liaison: arcs-en-ciel)' do
      expect(described_class.send(:split_punctuation, 'arcs-en-ciel', :join)).to eq(%w[arcs - en-ciel])
      expect(described_class.send(:split_punctuation, 'PORCS-ÉPICS', :join)).to eq(%w[PORCS - ÉPICS])
      expect(described_class.send(:split_punctuation, 'gentils-hommes', :join)).to eq(%w[gentils - hommes])
      expect(described_class.send(:split_punctuation, 'as-tu', :join)).to eq(['as-tu'])
    end
  end

  describe '.stitch' do
    # ipa_map: chunk piece -> raw IPA. We feed it directly, so no espeak.
    let(:map) { { 'bonjour' => 'bɔ̃ʒuʁ', 'comment' => 'kɔmɑ̃' } }

    def stitch(parts, ipa_map, **opts)
      described_class.send(:stitch, parts, ipa_map, **opts)
    end

    it 'reassembles words and punctuation in order' do
      parts = ['bonjour', ',', 'comment']
      expect(stitch(parts, map, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove))
        .to eq('bɔ̃ʒuʁ,kɔmɑ̃')
    end

    it 'passes punctuation through verbatim' do
      parts = ['bonjour', '...']
      result = stitch(parts, map, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to end_with('...')
    end

    it 'strips language-switch tags when :remove' do
      m = { 'wifi' => 'vi (fr) fi' }
      result = stitch(['wifi'], m, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('vi fi') # no doubled separator where the tag was
    end

    it 'keeps language-switch tags when :keep' do
      m = { 'wifi' => 'vi (fr) fi' }
      result = stitch(['wifi'], m, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :keep)
      expect(result).to eq('vi (fr) fi')
    end

    it 'keeps the liaison consonant and strips the liaison hyphen when strip_stress' do
      # espeak-ng emits "le-z amˈi" for "les amis": the - marks the liaison
      # (final s of "les" pronounced [z] before the vowel of "amis").
      m = { 'les amis' => 'le-z amˈi' }
      result = stitch(['les amis'], m, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('lez ami')
    end

    it 'leaves stress marks and the liaison hyphen in place when not stripping' do
      m = { 'les amis' => 'le-z amˈi' }
      result = stitch(['les amis'], m, phone_sep: '', word_sep: ' ', strip_stress: false, language_switch: :remove)
      expect(result).to eq('le-z amˈi')
    end

    it 'treats a single space as a word boundary when phone_sep is empty' do
      m = { 'les amis' => 'le ami' }
      result = stitch(['les amis'], m, phone_sep: '', word_sep: ' _ ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('le _ ami')
    end

    it 'restores whitespace next to punctuation as word_sep' do
      parts = ['bonjour', ',', ' comment']
      result = stitch(parts, map, phone_sep: '', word_sep: '_', strip_stress: true, language_switch: :remove)
      expect(result).to eq('bɔ̃ʒuʁ,_kɔmɑ̃')
    end

    it 'turns whitespace-only parts between punctuation into word_sep' do
      result = stitch([',', ' ', '.'], {}, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq(', .')
    end

    it 'strips the liaison hyphen in separator mode and keeps a user "-" separator' do
      # \x01 between phones, a space between words
      m = { 'les amis' => "l\x01e-\x01z a\x01m\x01ˈi" }
      result = stitch(['les amis'], m, phone_sep: '-', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('l-e-z a-m-i')
    end

    it 'drops a removed language tag without leaving empty phones (separator mode)' do
      m = { 'le wifi' => "l\x01ə- (en)\x01w\x01ˈaɪ\x01f\x01aɪ\x01(fr)" }
      result = stitch(['le wifi'], m, phone_sep: '|', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('l|ə w|aɪ|f|aɪ')
    end

    it 'supports multi-character phone separators' do
      m = { 'ami' => "a\x01m\x01ˈi" }
      result = stitch(['ami'], m, phone_sep: ' . ', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('a . m . i')
    end

    it 'maps the \x01 sentinel to phone_sep and a space to word_sep' do
      m = { 'les amis' => "l\x01e a\x01m\x01i" }
      result = stitch(['les amis'], m, phone_sep: '-', word_sep: ' ', strip_stress: true, language_switch: :remove)
      expect(result).to eq('l-e a-m-i')
    end

    it 'raises instead of silently emitting an empty string for a missing mapping' do
      expect do
        stitch(['unknown'], {}, phone_sep: '', word_sep: ' ', strip_stress: true, language_switch: :remove)
      end.to raise_error(Phonemizer::Error, /no transcription/)
    end
  end

  describe 'input shape' do
    # Stub the batch path so we assert shape handling without espeak.
    before do
      allow(described_class).to receive(:phonemize_batch)
        .and_return(['IPA'])
    end

    it 'returns a String for String input' do
      result = described_class.phonemize('manger')
      expect(result).to be_a(String)
    end

    it 'returns an Array for Array input' do
      result = described_class.phonemize(['manger'])
      expect(result).to be_an(Array)
    end

    it 'rejects an unknown language_switch' do
      expect { described_class.phonemize('manger', language_switch: :bogus) }
        .to raise_error(ArgumentError, /language_switch/)
    end

    it 'rejects an unknown hyphens mode' do
      expect { described_class.phonemize('manger', hyphens: :bogus) }.to raise_error(ArgumentError, /hyphens/)
    end

    it 'rejects a nil or empty language instead of using espeak-ng’s default voice' do
      [nil, '', ' '].each do |language|
        expect { described_class.phonemize('manger', language:) }
          .to raise_error(ArgumentError, /language must name an espeak-ng voice/)
      end
    end
  end

  # espeak-ng stubbed: it returns the text it was given, so these specs see
  # what reaches it.
  describe 'options and text' do
    let(:sent) { [] }

    before do
      allow(described_class).to receive(:espeak) do |text, language, *flags|
        sent << [text, language, *flags]
        text
      end
    end

    it 'takes a Symbol language as the voice name' do
      described_class.phonemize('chat', language: :fr)
      expect(sent).to eq([%w[chat fr]])
    end

    it 'reads nil separators as empty ones' do
      expect(described_class.phonemize('les amis', phone_sep: nil, word_sep: nil)).to eq('lesamis')
    end

    it 'turns the whitespace next to punctuation into word_sep, not the whitespace around the text' do
      expect(described_class.phonemize(['  la , le  ', 'oui !', ' , non'], word_sep: '_'))
        .to eq(['la_,_le', 'oui_!', ',_non'])
    end

    it 'converts a string in another encoding to UTF-8' do
      result = described_class.phonemize('café'.encode(Encoding::ISO_8859_1))
      expect(sent).to eq([%w[café en-us]])
      expect(result).to eq('café')
      expect(result.encoding).to eq(Encoding::UTF_8)
    end

    it 'reads US-ASCII and binary strings as UTF-8 bytes (files read under LANG=C)' do
      described_class.phonemize(['café'.b, 'cœur'.dup.force_encoding(Encoding::US_ASCII)])
      expect(sent.map(&:first)).to contain_exactly('café', 'cœur')
    end

    it 'rejects bytes that are not UTF-8' do
      expect { described_class.phonemize("caf\xE9".dup.force_encoding(Encoding::UTF_8)) }
        .to raise_error(ArgumentError, /not valid UTF-8/)
    end

    it 'rejects text that cannot be converted to UTF-8' do
      expect { described_class.phonemize("\x81".dup.force_encoding(Encoding::Windows_1252)) }
        .to raise_error(ArgumentError, /cannot be converted to UTF-8/)
    end

    it 'rejects a NUL byte, at which espeak-ng would stop reading' do
      expect { described_class.phonemize("cha\0teau") }.to raise_error(ArgumentError, /NUL/)
      expect { described_class.espeak_raw("cha\0teau", 'fr') }.to raise_error(ArgumentError, /NUL/)
      expect(sent).to be_empty
    end
  end

  describe 'workers validation' do
    it 'rejects zero or negative workers instead of returning empty output' do
      expect { described_class.phonemize('x', workers: 0) }.to raise_error(ArgumentError)
      expect { described_class.phonemize('x', workers: -1) }.to raise_error(ArgumentError)
    end
  end

  describe 'worker threads' do
    it 'raises the first espeak-ng error once every thread has ended, printing nothing' do
      allow(described_class).to receive(:espeak) do |piece, *|
        raise Phonemizer::Error, 'boom' if piece == 'c'

        sleep 0.01
        "ipa_#{piece}"
      end
      threads = Thread.list.size
      expect do
        expect { described_class.phonemize(%w[a b c d e f g h], workers: 4) }
          .to raise_error(Phonemizer::Error, 'boom')
      end.not_to output.to_stderr_from_any_process
      expect(Thread.list.size).to eq(threads)
    end

    it 'hands out no further piece after a failure' do
      calls = []
      allow(described_class).to receive(:espeak) do |piece, *|
        calls << piece
        raise Phonemizer::Error, 'boom'
      end
      expect { described_class.phonemize(%w[a b c], workers: 1) }.to raise_error(Phonemizer::Error)
      expect(calls).to eq(%w[a])
    end
  end

  describe '.espeak_raw' do
    let(:ok) { instance_double(Process::Status, success?: true) }
    let(:espeak) { ['espeak-ng', '-q', '--ipa', '-v', 'fr'] }

    it 'calls espeak-ng without --sep when no phone_sep is given' do
      expect(Open3).to receive(:capture3).with(*espeak, '--stdin', stdin_data: "les amis\n")
                                         .and_return(["le-z amˈi\n", '', ok])
      expect(described_class.espeak_raw('les amis', 'fr')).to eq('le-z amˈi')
    end

    it 'passes a single-byte phone_sep to espeak-ng as --sep=<char>' do
      expect(Open3).to receive(:capture3).with(*espeak, '--sep=-', '--stdin', stdin_data: "les amis\n")
                                         .and_return(["l-e--z a-m-ˈi\n", '', ok])
      expect(described_class.espeak_raw('les amis', 'fr', phone_sep: '-')).to eq('l-e--z a-m-ˈi')
    end

    it 'passes a longer phone_sep through the sentinel, substituted afterwards' do
      expect(Open3).to receive(:capture3).with(*espeak, "--sep=\x01", '--stdin', stdin_data: "ami\n")
                                         .and_return(["a\x01m\x01ˈi\n", '', ok])
      expect(described_class.espeak_raw('ami', 'fr', phone_sep: ' | ')).to eq('a | m | ˈi')
    end

    it 'joins the clauses espeak-ng prints on separate lines with a space, as phonemizer_ffi does' do
      allow(Open3).to receive(:capture3).and_return(["le- paʁfˈœ̃\nle- kulˈœʁz\n", '', ok])
      expect(described_class.espeak_raw('Les parfums, les couleurs', 'fr')).to eq('le- paʁfˈœ̃ le- kulˈœʁz')
    end

    it 'reads the output as UTF-8 whatever the locale' do
      allow(Open3).to receive(:capture3).and_return(["ʃa\n".b.force_encoding(Encoding::US_ASCII), '', ok])
      out = described_class.espeak_raw('chat', 'fr')
      expect(out).to eq('ʃa')
      expect(out.encoding).to eq(Encoding::UTF_8)
    end
  end

  describe '.espeak_raw without espeak-ng' do
    it 'raises Phonemizer::Error with an install hint' do
      allow(Open3).to receive(:capture3).and_raise(Errno::ENOENT)
      expect { described_class.espeak_raw('x', 'en-us') }
        .to raise_error(Phonemizer::Error, /espeak-ng not found/)
    end
  end

  describe 'public API surface' do
    it 'exposes only the documented entry points, as phonemizer_ffi does' do
      expect(described_class.singleton_methods(false)).to contain_exactly(:phonemize, :espeak_raw, :clear_cache,
                                                                          :main)
    end

    it 'exposes only the documented constants, as phonemizer_ffi does' do
      expect(described_class.constants).to contain_exactly(:VERSION, :Error, :DEFAULT_LANGUAGE, :DEFAULT_WORKERS,
                                                           :MAX_CACHE_SIZE)
      expect { Phonemizer::IPA_CACHE }.to raise_error(NameError, /private constant/)
    end
  end

  describe 'cache' do
    # Fake espeak-ng so the cache logic is exercised without it. One worker,
    # so that calls come in order.
    let(:calls) { [] }

    before do
      allow(described_class).to receive(:espeak) do |piece, *|
        calls << piece
        "ipa_#{piece}"
      end
    end

    def phonemize(words, **opts)
      described_class.phonemize(words, language: 'xx', workers: 1, **opts)
    end

    it 'serves repeated pieces from the cache' do
      phonemize(%w[a b])
      phonemize(%w[b a])
      expect(calls).to eq(%w[a b])
    end

    it 'shares raw entries across different non-empty phone_sep values' do
      phonemize('a', phone_sep: ' ')
      phonemize('a', phone_sep: '|')
      expect(calls).to eq(%w[a])
    end

    it 'keeps contiguous and separator modes apart (espeak-ng is called differently)' do
      phonemize('a')
      phonemize('a', phone_sep: '-')
      expect(calls).to eq(%w[a a])
    end

    it 'never blanks a batch when the cache is evicted mid-run' do
      stub_const('Phonemizer::MAX_CACHE_SIZE', 3)
      expect(phonemize(%w[a b])).to eq(%w[ipa_a ipa_b])
      expect(phonemize(%w[c d])).to eq(%w[ipa_c ipa_d])
    end

    it 'returns every word of a batch larger than the cache itself' do
      stub_const('Phonemizer::MAX_CACHE_SIZE', 3)
      words = %w[a b c d e f]
      expect(phonemize(words)).to eq(words.map { |w| "ipa_#{w}" })
    end

    it 'never grows beyond MAX_CACHE_SIZE' do
      stub_const('Phonemizer::MAX_CACHE_SIZE', 3)
      phonemize(%w[a b])
      phonemize(%w[c d e f g])
      expect(Phonemizer.const_get(:IPA_CACHE).size).to be <= 3
    end
  end

  describe '.clear_cache' do
    it 'empties the cache and returns nil' do
      allow(described_class).to receive(:espeak).and_return('ipa')
      described_class.phonemize('a')
      expect(described_class.clear_cache).to be_nil
      expect(Phonemizer.const_get(:IPA_CACHE)).to be_empty
    end
  end
end
