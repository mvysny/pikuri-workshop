# frozen_string_literal: true

require 'stringio'
require 'tmpdir'

RSpec.describe Pikuri::Extractors::Documents do
  # Fresh instance per example so the memoized environment probes
  # (container runtime / image built / host CLIs) can't leak between
  # examples. Pinned to podman so no example depends on the host's PATH.
  let(:documents) { described_class.new(runtime: 'podman') }

  # Stubbing the subprocess seam, docker_stub-shaped but covering both
  # front doors: +spawn_plans+ feeds the probe/build calls
  # (`podman info`, `podman image inspect`, `pandoc --version`, ...),
  # +run_plans+ feeds the conversions. A spawn plan is
  # +[exit_status, output]+ or +:enoent+; a run plan is
  # +[exit_status, stderr, payload]+ — +payload+ is written to the
  # +stdout:+ file, exactly what a real converter would do.
  let(:spawn_calls) { [] }
  let(:spawn_plans) { [] }
  let(:run_calls)   { [] }
  let(:run_plans)   { [] }

  before do
    status_class = Struct.new(:exitstatus) do
      def success?
        exitstatus.zero?
      end
    end
    result_class = Struct.new(:output, :status)

    spawn_calls_ref = spawn_calls
    spawn_plans_ref = spawn_plans
    run_calls_ref   = run_calls
    run_plans_ref   = run_plans

    fake_proc_class = Class.new do
      define_method(:initialize) { |exit_status, output| @exit_status = exit_status; @output = output }
      define_method(:wait) { result_class.new(@output, status_class.new(@exit_status)) }
    end

    Pikuri::Subprocess.singleton_class.send(:alias_method, :__orig_spawn, :spawn)
    Pikuri::Subprocess.define_singleton_method(:spawn) do |*argv, **_kw|
      spawn_calls_ref << argv
      plan = spawn_plans_ref.shift
      raise "unplanned Subprocess.spawn: #{argv.inspect}" if plan.nil?
      raise Errno::ENOENT, argv.first if plan == :enoent

      exit_status, output = plan
      fake_proc_class.new(exit_status, output)
    end

    Pikuri::Subprocess.singleton_class.send(:alias_method, :__orig_run, :run)
    Pikuri::Subprocess.define_singleton_method(:run) do |*argv, stdin_data:, stdout:, chdir:, env: {}| # rubocop:disable Lint/UnusedBlockArgument
      # Mirror production: an IO source is streamed (here: read), a
      # String written as-is. Record both the raw source (for the
      # no-buffering identity assertion) and the bytes.
      run_calls_ref << { argv: argv, stdin_source: stdin_data,
                         stdin: stdin_data.respond_to?(:read) ? stdin_data.read : stdin_data }
      plan = run_plans_ref.shift
      raise "unplanned Subprocess.run: #{argv.inspect}" if plan.nil?

      exit_status, stderr, payload = plan
      stdout.write(payload || '')
      result_class.new(stderr || '', status_class.new(exit_status))
    end
  end

  after do
    Pikuri::Subprocess.singleton_class.send(:alias_method, :spawn, :__orig_spawn)
    Pikuri::Subprocess.singleton_class.send(:remove_method, :__orig_spawn)
    Pikuri::Subprocess.singleton_class.send(:alias_method, :run, :__orig_run)
    Pikuri::Subprocess.singleton_class.send(:remove_method, :__orig_run)
    Pikuri::Extractor.registry.delete(documents)
  end

  # Realistic leading bytes: ODF/EPUB mandate the uncompressed
  # `mimetype` first zip entry (30-byte local file header, then the
  # name, then the stored content); OOXML entry names are in cleartext,
  # in any order: Word puts `[Content_Types].xml` first, LibreOffice last.
  def zip_sample(*names)
    names.map { |name| "PK\x03\x04".b + ("\x00" * 26) + name + ("\xAA".b * 40) }.join
  end

  let(:odt_sample)  { "PK\x03\x04#{"\x00" * 26}mimetypeapplication/vnd.oasis.opendocument.textPK\x03\x04rest".b }
  let(:epub_sample) { "PK\x03\x04#{"\x00" * 26}mimetypeapplication/epub+zipPK\x03\x04rest".b }
  let(:docx_sample) { zip_sample('[Content_Types].xml', '_rels/.rels', 'word/document.xml') }
  let(:pptx_sample) { zip_sample('[Content_Types].xml', '_rels/.rels', 'ppt/presentation.xml') }
  let(:xlsx_sample) { zip_sample('[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml') }
  let(:rtf_sample)  { '{\rtf1\ansi Hello.}'.b }
  let(:pdf_sample)  { "%PDF-1.4\nfake pdf body".b }
  let(:csv_sample)  { "Date,What,Amount\n2027-01-15,Rent,1234.50\n" }
  let(:ole2_sample) { "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1#{"\x00" * 64}".b }

  # Spawn plans for the happy container arm: `podman info` answers,
  # the image is already built.
  def plan_container!
    spawn_plans.concat([[0, ''], [0, '']])
  end

  # Spawn plans for "no container runtime at all".
  def plan_no_runtime!
    spawn_plans << :enoent
  end

  describe '#matches?' do
    it 'claims every known content-type, sample notwithstanding' do
      described_class::CONTENT_TYPES.each_key do |ct|
        assert documents.matches?(sample: +'', content_type: ct), "expected to claim #{ct}"
      end
    end

    it 'claims ODT / EPUB / OOXML / RTF / PDF by byte sniff with no content-type' do
      [odt_sample, epub_sample, docx_sample, pptx_sample, xlsx_sample, rtf_sample, pdf_sample].each do |sample|
        assert documents.matches?(sample: sample, content_type: nil)
      end
    end

    # `zip -0 a.epub mimetype` without `-X` puts 28 bytes of times and owner
    # between the entry's name and its content.
    { 'odt' => 'application/vnd.oasis.opendocument.text', 'epub' => 'application/epub+zip' }.each do |format, type|
      it "claims an #{format} whose mimetype entry has an extra field, or isn't first, and names the format" do
        extra = "UT\x09\x00\x03#{"\xAA" * 8}ux\x0B\x00\x01#{"\xAA" * 10}".b
        entry = "PK\x03\x04#{"\x00" * 26}mimetype".b + extra + type
        [entry, zip_sample('META-INF/a.xml') + entry].each do |sample|
          assert documents.matches?(sample: sample, content_type: nil)
          assert_equal format, documents.send(:sniff, sample)
        end
      end
    end

    it 'rejects a spreadsheet or presentation of OpenDocument, which nothing here converts' do
      %w[spreadsheet presentation].each do |kind|
        sample = "PK\x03\x04#{"\x00" * 26}mimetypeapplication/vnd.oasis.opendocument.#{kind}".b
        refute documents.matches?(sample: sample, content_type: nil), "claimed a #{kind}"
      end
    end

    it 'rejects plain text, plain zips, OLE2, and OOXML zips with no recognisable entry names' do
      refute documents.matches?(sample: "just some text\n", content_type: nil)
      refute documents.matches?(sample: "PK\x03\x04#{"\x00" * 60}".b, content_type: nil)
      refute documents.matches?(sample: ole2_sample, content_type: nil)
      refute documents.matches?(sample: zip_sample('[Content_Types].xml', '_rels/.rels'), content_type: nil)
      refute documents.matches?(sample: +'', content_type: 'text/plain')
    end

    # Entry orders as LibreOffice 26.2 writes them. In its XLSX even
    # `_rels/.rels` can sit past the sample, behind the first sheet.
    {
      'docx' => %w[_rels/.rels docProps/core.xml docProps/app.xml word/_rels/document.xml.rels word/document.xml],
      'xlsx' => %w[xl/_rels/workbook.xml.rels xl/workbook.xml xl/theme/theme1.xml xl/styles.xml],
      'pptx' => %w[_rels/.rels docProps/core.xml docProps/app.xml ppt/_rels/presentation.xml.rels ppt/presentation.xml]
    }.each do |format, names|
      it "claims a #{format} whose [Content_Types].xml is past the sample, and names the format" do
        sample = zip_sample(*names)
        assert documents.matches?(sample: sample, content_type: nil)

        plan_container!
        run_plans << [0, '', 'md']
        documents.extract(StringIO.new(sample))
        assert_equal format, run_calls.fetch(0)[:argv].last
      end
    end

    it 'goes by the first part, so a spreadsheet embedded in a DOCX leaves it a DOCX' do
      plan_container!
      run_plans << [0, '', 'md']
      documents.extract(StringIO.new(zip_sample('word/document.xml', 'xl/workbook.xml')))
      assert_equal 'docx', run_calls.fetch(0)[:argv].last
    end

    it 'rejects a zip that has word/ only inside a longer name, or as a folder of other files' do
      [%w[[Content_Types].xml password/list.xml], %w[_rels/.rels lib/word/a.xml], %w[word/ word/notes.txt]].each do |names|
        refute documents.matches?(sample: zip_sample(*names), content_type: nil), "claimed #{names}"
      end
    end
  end

  describe '#register' do
    it 'inserts before the terminal Passthrough entry' do
      documents.register
      registry = Pikuri::Extractor.registry
      assert_equal Pikuri::Extractor::Passthrough, registry.last
      assert_equal documents, registry[-2]
    end

    it 'is idempotent and returns self' do
      assert_equal documents, documents.register
      before_count = Pikuri::Extractor.registry.length
      documents.register
      assert_equal before_count, Pikuri::Extractor.registry.length
    end
  end

  describe '#extract — container arm' do
    it 'pipes the bytes through the networkless one-shot container and returns its stdout' do
      plan_container!
      run_plans << [0, '', "# Title\n\nbody\n"]

      markdown = documents.extract(StringIO.new(docx_sample))

      assert_equal "# Title\n\nbody\n", markdown
      call = run_calls.fetch(0)
      assert_equal 'timeout', call[:argv].first # bounded, per the Subprocess convention
      assert_includes call[:argv], 'podman'
      assert_includes call[:argv], '--network=none'
      assert_includes call[:argv], '--read-only'
      assert_includes call[:argv], described_class::IMAGE
      assert_equal 'docx', call[:argv].last
      assert_equal docx_sample, call[:stdin]
    end

    it 'streams the source io into the converter rather than buffering it as a String' do
      plan_container!
      run_plans << [0, '', 'md']
      io = StringIO.new(docx_sample)

      documents.extract(io)

      call = run_calls.fetch(0)
      assert_same io, call[:stdin_source] # the io itself, rewound after the sniff
      assert_equal docx_sample, call[:stdin]
    end

    it 'builds the image first when it is missing' do
      spawn_plans.concat([[0, ''], [1, ''], [0, 'built']]) # info ok, inspect missing, build ok
      run_plans << [0, '', 'md']

      documents.extract(StringIO.new(odt_sample))

      build = spawn_calls.find { |argv| argv[1] == 'build' }
      assert_equal ['podman', 'build', '-t', described_class::IMAGE, described_class::DOCKER_DIR], build
    end

    it 'probes the runtime and the image once across conversions' do
      plan_container!
      run_plans.concat([[0, '', 'one'], [0, '', 'two']])

      documents.extract(StringIO.new(odt_sample))
      documents.extract(StringIO.new(docx_sample))

      assert_equal 2, spawn_calls.length # info + inspect, never re-probed
    end

    it 'falls back to markitdown auto-detection when the sniff is blind (legacy XLS via content-type)' do
      plan_container!
      run_plans << [0, '', '|a|b|']

      documents.extract(StringIO.new(ole2_sample))

      assert_equal described_class::AUTO, run_calls.fetch(0)[:argv].last
    end

    it 'maps a failed conversion to Extractor::Error carrying the stderr tail' do
      plan_container!
      run_plans << [2, "pandoc: Could not read ODT\nmore detail", nil]

      error = assert_raises(Pikuri::Extractor::Error) { documents.extract(StringIO.new(odt_sample)) }
      assert_includes error.message, 'exit 2'
      assert_includes error.message, 'Could not read ODT'
    end

    it 'raises on a failed image build' do
      spawn_plans.concat([[0, ''], [1, ''], [1, 'pip blew up']])

      error = assert_raises(Pikuri::Extractor::Error) { documents.extract(StringIO.new(odt_sample)) }
      assert_includes error.message, 'podman build'
      assert_includes error.message, 'pip blew up'
    end
  end

  describe 'the container runtime' do
    it 'drives docker for every probe, build and run when told to' do
      documents = described_class.new(runtime: 'docker')
      spawn_plans.concat([[0, ''], [1, ''], [0, 'built']])
      run_plans << [0, '', 'md']

      documents.extract(StringIO.new(odt_sample))

      assert_equal %w[docker docker docker], spawn_calls.map(&:first)
      assert_includes run_calls.fetch(0)[:argv], 'docker'
      refute_includes run_calls.fetch(0)[:argv], 'podman'
    end

    describe '.runtime' do
      around do |example|
        Dir.mktmpdir do |dir|
          @bin_dir = dir
          old_path = ENV.fetch('PATH', nil)
          ENV['PATH'] = dir
          example.run
        ensure
          ENV['PATH'] = old_path
        end
      end

      def fake_bin(name)
        path = File.join(@bin_dir, name)
        File.write(path, "#!/bin/sh\n")
        File.chmod(0o755, path)
      end

      it 'prefers podman when both are on PATH' do
        fake_bin('docker')
        fake_bin('podman')
        assert_equal 'podman', described_class.runtime
      end

      it 'takes docker when podman is missing' do
        fake_bin('docker')
        assert_equal 'docker', described_class.runtime
      end

      it 'names docker when neither is on PATH' do
        assert_equal 'docker', described_class.runtime
      end
    end
  end

  describe '#extract — host arm' do
    it 'uses host pandoc when the runtime is absent' do
      plan_no_runtime!
      spawn_plans << [0, 'pandoc 3.x'] # pandoc --version
      run_plans << [0, '', 'converted']

      assert_equal 'converted', documents.extract(StringIO.new(odt_sample))
      argv = run_calls.fetch(0)[:argv]
      assert_includes argv, 'pandoc'
      assert_equal %w[-f odt -t gfm], argv[argv.index('-f'), 4]
    end

    it 'falls through to host markitdown for formats pandoc also serves' do
      plan_no_runtime!
      spawn_plans << :enoent      # pandoc --version → absent
      spawn_plans << [0, '0.1.6'] # markitdown --version
      run_plans << [0, '', 'converted']

      documents.extract(StringIO.new(docx_sample))

      argv = run_calls.fetch(0)[:argv]
      assert_includes argv, 'markitdown'
      assert_equal %w[-x docx], argv[argv.index('-x'), 2]
    end

    it 'raises a recoverable error naming the install options when no arm is available' do
      plan_no_runtime!
      spawn_plans << :enoent # pandoc --version → absent; odt has no other host converter

      error = assert_raises(Pikuri::Extractor::Error) { documents.extract(StringIO.new(odt_sample)) }
      assert_includes error.message, 'install podman or docker'
      assert_includes error.message, 'pandoc'
    end
  end

  describe "#extract — a host's own converter" do
    let(:documents) { described_class.new(converter: %w[/app/bin/convert --quiet]) }

    it 'runs it with the format tag last, probing for no container and no CLI' do
      run_plans.concat([[0, '', 'one'], [0, '', 'two']])

      assert_equal 'one', documents.extract(StringIO.new(pptx_sample))
      assert_equal 'two', documents.extract(StringIO.new(docx_sample))

      assert_empty spawn_calls
      assert_equal %w[/app/bin/convert --quiet pptx], run_calls.fetch(0)[:argv].last(3)
      assert_equal 'timeout', run_calls.fetch(0)[:argv].first
      assert_equal pptx_sample, run_calls.fetch(0)[:stdin]
      assert_equal 'docx', run_calls.fetch(1)[:argv].last
    end

    it 'answers a format it refuses with its reason' do
      run_plans << [64, "can't read .pptx", nil]

      error = assert_raises(Pikuri::Extractor::Error) { documents.extract(StringIO.new(pptx_sample)) }
      assert_includes error.message, "can't read .pptx"
    end

    it 'claims a DOCX with and without its content type' do
      docx_type = described_class::CONTENT_TYPES.key('docx')
      assert documents.matches?(sample: docx_sample, content_type: docx_type)
      assert documents.matches?(sample: docx_sample, content_type: nil)
    end

    it 'claims nothing by the content type alone, neither a CSV labelled as Excel nor an old .xls' do
      described_class::CONTENT_TYPES.each_key do |ct|
        refute documents.matches?(sample: csv_sample, content_type: ct), "claimed a CSV as #{ct}"
        refute documents.matches?(sample: ole2_sample, content_type: ct), "claimed an OLE2 file as #{ct}"
      end
    end

    it 'leaves a CSV labelled as Excel Unsupported, and readable as text without the label' do
      documents.register
      assert_raises(Pikuri::Extractor::Unsupported) do
        Pikuri::Extractor.extract(StringIO.new(csv_sample), content_type: 'application/vnd.ms-excel')
      end
      assert_equal csv_sample, Pikuri::Extractor.extract(StringIO.new(csv_sample), content_type: nil)
      assert_empty run_calls
    end

    it 'refuses unrecognised bytes instead of handing the converter the auto format' do
      assert_raises(Pikuri::Extractor::Unsupported) { documents.extract(StringIO.new(ole2_sample)) }
      assert_raises(Pikuri::Extractor::Unsupported) { documents.extract_lines(StringIO.new(ole2_sample)).to_a }
      assert_empty run_calls
    end

    it 'has no image to build' do
      assert_nil documents.ensure_image!
      assert_empty spawn_calls
    end
  end

  describe '#extract — the PDF arm' do
    it 'dispatches the pdf format tag and rebuilds --- Page N --- markers from \f separators' do
      plan_container!
      # pdftotext-shaped stdout: page 1 (two lines), page 2 blank,
      # page 3 — a \f terminating each page.
      run_plans << [0, '', "Alpha one\nAlpha two\n\f\fGamma text\n\f"]

      markdown = documents.extract(StringIO.new(pdf_sample))

      assert_equal "--- Page 1 ---\nAlpha one\nAlpha two\n--- Page 3 ---\nGamma text", markdown
      call = run_calls.fetch(0)
      assert_equal 'pdf', call[:argv].last
      assert_equal pdf_sample, call[:stdin]
    end

    it 'extracts a text-free (scanned) PDF to the empty String' do
      plan_container!
      run_plans << [0, '', "\f\f"]

      assert_equal '', documents.extract(StringIO.new(pdf_sample))
    end

    it 'streams marker-headed lines through extract_lines' do
      plan_container!
      run_plans << [0, '', "one\ntwo\n\fthree\n\f"]

      lines = documents.extract_lines(StringIO.new(pdf_sample)).to_a

      assert_equal ['--- Page 1 ---', 'one', 'two', '--- Page 2 ---', 'three'], lines
    end

    it 'uses host pdftotext when the runtime is absent, probing with -v (poppler rejects --version)' do
      plan_no_runtime!
      spawn_plans << [0, 'pdftotext version 26.01.0'] # pdftotext -v
      run_plans << [0, '', "text\n\f"]

      assert_equal "--- Page 1 ---\ntext", documents.extract(StringIO.new(pdf_sample))
      assert_includes spawn_calls, %w[pdftotext -v]
      assert_equal %w[pdftotext -q -enc UTF-8 - -], run_calls.fetch(0)[:argv] - ['timeout', '--signal=TERM', '--kill-after=5s', described_class::CONVERT_TIMEOUT]
    end
  end

  describe '#extract_lines' do
    it 'converts once on first consumption and yields chomped lines off the Tempfile' do
      plan_container!
      run_plans << [0, '', "alpha\nbeta\ngamma\n"]

      lines = documents.extract_lines(StringIO.new(odt_sample))
      assert_empty run_calls # lazy: nothing converted yet

      assert_equal %w[alpha beta gamma], lines.to_a
      assert_equal 1, run_calls.length
    end
  end

  describe '#ensure_image!' do
    it 'raises when the runtime is unavailable' do
      plan_no_runtime!
      assert_raises(Pikuri::Extractor::Error) { documents.ensure_image! }
    end

    it 'builds the missing image' do
      spawn_plans.concat([[0, ''], [1, ''], [0, 'built']])
      documents.ensure_image!
      assert(spawn_calls.any? { |argv| argv[1] == 'build' })
    end
  end

  describe 'through the registry' do
    it 'routes Extractor.extract for a local ODT (nil content-type) end to end' do
      documents.register
      plan_container!
      run_plans << [0, '', "# Doc\n\ntext\n"]

      assert_equal "# Doc\n\ntext\n", Pikuri::Extractor.extract(StringIO.new(odt_sample), content_type: nil)
    end

    it 'windows extract_paged through the lazy line stream with the :document kind' do
      documents.register
      plan_container!
      run_plans << [0, '', "one\ntwo\nthree\nfour\n"]

      page = Pikuri::Extractor.extract_paged(StringIO.new(docx_sample), content_type: nil,
                                                                        offset: 2, limit: 2)
      assert_equal %w[two three], page.lines
      assert_equal 2, page.start_line
      assert_equal :document, page.kind
      assert page.more
    end
  end
end
