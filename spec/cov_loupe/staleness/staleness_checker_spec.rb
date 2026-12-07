# frozen_string_literal: true

require 'tmpdir'
require 'fileutils'

RSpec.describe CovLoupe::StalenessChecker do
  # Runs the project check over every entry in a coverage map, as CoverageModel does.
  def project_staleness(checker, coverage_map)
    checker.check_project_with_lines!(coverage_map, coverage_files: coverage_map.keys)
  end

  let(:tmpdir) { Dir.mktmpdir('scmcp-stale') }

  after { FileUtils.remove_entry(tmpdir) if tmpdir && File.directory?(tmpdir) }

  def write_file(path, lines)
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, 'w') { |f| lines.each { |l| f.puts(l) } }
  end

  shared_examples 'a staleness check' do |
    description:,
    file_lines:,
    coverage_lines:,
    timestamp:,
    expected_details:,
    expected_stale_status:,
    expected_error:
  |
    it description do
      file = File.join(tmpdir, 'lib', 'test.rb')
      write_file(file, file_lines) if file_lines

      ts = if timestamp == :past
        now = Time.now
        past = Time.at(now.to_i - 3600)
        File.utime(past, past, file)
        now
      else
        timestamp
      end

      checker = described_class.new(root: tmpdir, coverage_file: nil, mode: 'error',
        file_globs: nil, timestamp: ts)

      details = checker.send(:compute_file_staleness_details, file, coverage_lines)

      expected_details.each do |key, value|
        if value == :any
          expect(details).to have_key(key)
        else
          expect(details[key]).to eq(value)
        end
      end

      expect(checker.file_staleness_status(file, coverage_lines)).to eq(expected_stale_status)

      if expected_error
        expect { checker.check_file!(file, coverage_lines) }.to raise_error(expected_error)
      else
        expect { checker.check_file!(file, coverage_lines) }.not_to raise_error
      end
    end
  end

  context 'when computing file staleness details' do
    it_behaves_like 'a staleness check',
      description:           'detects newer file vs coverage timestamp',
      file_lines:            %w[a b],
      coverage_lines:        [1, 1],
      timestamp:             Time.at(Time.now.to_i - 3600),
      expected_details:      {
        exists:             true,
        cov_len:            2,
        src_len:            2,
        newer:              true,
        len_mismatch:       false,
        file_mtime:         :any,
        coverage_timestamp: :any,
      },
      expected_stale_status: 'newer',
      expected_error:        CovLoupe::CoverageDataStaleError

    it_behaves_like 'a staleness check',
      description:           'detects length mismatch between source and coverage',
      file_lines:            %w[a b c d],
      coverage_lines:        [1, 1],
      timestamp:             Time.now,
      expected_details:      {
        exists:             true,
        cov_len:            2,
        src_len:            4,
        newer:              false,
        len_mismatch:       true,
        file_mtime:         :any,
        coverage_timestamp: :any,
      },
      expected_stale_status: 'length_mismatch',
      expected_error:        CovLoupe::CoverageDataStaleError

    it_behaves_like 'a staleness check',
      description:           'treats missing file as stale',
      file_lines:            nil,
      coverage_lines:        [1, 1, 1],
      timestamp:             Time.now,
      expected_details:      {
        exists:             false,
        newer:              false,
        len_mismatch:       true,
        file_mtime:         nil,
        coverage_timestamp: :any,
      },
      expected_stale_status: 'deleted',
      expected_error:        CovLoupe::CoverageDataStaleError

    it_behaves_like 'a staleness check',
      description:           'is not stale when timestamps and lengths match',
      file_lines:            %w[a b c],
      coverage_lines:        [1, 0, nil],
      timestamp:             :past,
      expected_details:      {
        exists:             true,
        newer:              false,
        len_mismatch:       false,
        file_mtime:         :any,
        coverage_timestamp: :any,
      },
      expected_stale_status: 'ok',
      expected_error:        nil

    it_behaves_like 'a staleness check',
      description:           'ignores timestamp check when coverage timestamp is 0 (missing/invalid)',
      file_lines:            %w[a b],
      coverage_lines:        [1, 1],
      timestamp:             0,
      expected_details:      {
        exists:             true,
        cov_len:            2,
        src_len:            2,
        newer:              false,
        len_mismatch:       false,
        file_mtime:         :any,
        coverage_timestamp: 0,
      },
      expected_stale_status: 'ok',
      expected_error:        nil
  end

  context 'when file stat calls raise errors' do
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: 'error',
        file_globs: nil, timestamp: Time.now)
    end

    [
      {
        method:      :file?,
        error_class: Errno::EACCES,
        error_msg:   'Permission denied',
      },
      {
        method:      :mtime,
        error_class: Errno::EACCES,
        error_msg:   'Permission denied',
      },
    ].each do |tc|
      it "returns 'unreadable' and raises FileError when File.#{tc[:method]} fails" do
        file = File.join(tmpdir, 'lib', 'test.rb')
        write_file(file, %w[a b])
        coverage_lines = [1, 1]

        allow(File).to receive(tc[:method]).and_call_original
        allow(File).to receive(tc[:method]).with(file)
          .and_raise(tc[:error_class].new(tc[:error_msg]))

        details = checker.send(:compute_file_staleness_details, file, coverage_lines)
        expect(details[:read_error]).to be true
        expect(checker.file_staleness_status(file, coverage_lines)).to eq('unreadable')
        expect { checker.check_file!(file, coverage_lines) }
          .to raise_error(CovLoupe::FileError, /Error reading file/)
      end
    end
  end

  context 'when handling safe_count_lines edge cases' do
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: 'off', timestamp: Time.now)
    end

    it 'returns 0 for non-existent file' do
      file = File.join(tmpdir, 'nonexistent.rb')
      expect(checker.send(:safe_count_lines, file)).to eq(0)
    end

    [
      { error: Errno::EACCES.new('Permission denied'), desc: 'permission denied (EACCES)' },
      { error: Errno::EPERM.new('Operation not permitted'), desc: 'permission denied (EPERM)' },
      { error: IOError.new('IO error'), desc: 'IO errors' },
    ].each do |tc|
      it "returns :read_error on #{tc[:desc]}" do
        file = File.join(tmpdir, 'test.rb')
        File.write(file, "line1\nline2\n")

        allow(File).to receive(:binread).with(file).and_raise(tc[:error])

        expect(checker.send(:safe_count_lines, file)).to eq(:read_error)
      end
    end

    [
      { desc: 'file with final newline', content: "a\nb\n", expected: 2 },
      { desc: 'file without final newline', content: "a\nb", expected: 2 },
      { desc: 'three-line file without final newline', content: "line1\nline2\nline3", expected: 3 },
      { desc: 'single-line file without newline', content: 'a', expected: 1 },
      { desc: 'single-line file with newline', content: "a\n", expected: 1 },
      { desc: 'CRLF file with trailing CRLF', content: "a\r\nb\r\n", expected: 2 },
      { desc: 'CRLF file without trailing CRLF', content: "a\r\nb", expected: 2 },
      { desc: 'empty file', content: '', expected: 0 },
      { desc: 'file with only a newline', content: "\n", expected: 1 },
      { desc: 'file with trailing blank line', content: "a\n\n", expected: 2 },
      { desc: 'file with multiple trailing blank lines', content: "a\n\n\n", expected: 3 },
    ].each do |tc|
      it "counts #{tc[:expected]} lines for #{tc[:desc]}" do
        file = File.join(tmpdir, 'sample.rb')
        File.binwrite(file, tc[:content])
        expect(checker.send(:safe_count_lines, file)).to eq(tc[:expected])
      end
    end

    it 'counts lines of non-ASCII source without trailing newline under US_ASCII external encoding' do
      file = File.join(tmpdir, 'non_ascii.rb')
      File.binwrite(file, "x = 'café'\ny = 1")
      count = with_default_encodings(external: Encoding::US_ASCII) do
        checker.send(:safe_count_lines, file)
      end
      expect(count).to eq(2)
    end

    it 'matches SimpleCov 1.x coverage array length for file without trailing newline' do
      file = File.join(tmpdir, 'no_trailing_newline.rb')
      File.binwrite(file, "line1\nline2\nline3")

      # SimpleCov 1.x coverage.json emits one entry per logical line (3 entries here)
      coverage_lines = [1, 0, nil]

      details = checker.send(:compute_file_staleness_details, file, coverage_lines)
      expect(details[:len_mismatch]).to be(false)
      expect(details[:src_len]).to eq(3)
      expect(details[:cov_len]).to eq(3)
      expect(checker.file_staleness_status(file, coverage_lines)).to eq('ok')
    end

    it 'still detects genuine line-count mismatch for file without trailing newline' do
      file = File.join(tmpdir, 'mismatched_no_newline.rb')
      File.binwrite(file, "line1\nline2\nline3")

      [
        [1, 0],
        [1, 0, 1, nil],
      ].each do |coverage_lines|
        details = checker.send(:compute_file_staleness_details, file, coverage_lines)
        expect(details[:len_mismatch]).to be(true)
        expect(details[:src_len]).to eq(3)
        expect(details[:cov_len]).to eq(coverage_lines.length)
        expect(checker.file_staleness_status(file, coverage_lines)).to eq('length_mismatch')
      end
    end
  end

  context 'when rel has path prefix mismatches' do
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: 'off', timestamp: Time.now)
    end

    it 'returns relative path for files within project root' do
      file_inside = File.join(tmpdir, 'lib', 'test.rb')
      expect(checker.send(:rel, file_inside)).to eq('lib/test.rb')
    end

    it 'handles ArgumentError when path prefixes differ (absolute vs relative)' do
      # Test the specific ArgumentError scenario: absolute path vs relative root
      # This simulates the bug scenario where coverage data has absolute paths
      # but the root is somehow processed as relative (edge case)
      checker_with_relative_root = described_class.new(root: '.', coverage_file: nil, mode: 'off',
        timestamp: Time.now)

      # Override the @root to simulate the edge case where it's still relative
      checker_with_relative_root.instance_variable_set(:@root, './subdir')

      file_absolute = '/opt/shared_libs/utils/validation.rb'

      # This should trigger the ArgumentError rescue and return the absolute path
      expect(checker_with_relative_root.send(:rel, file_absolute))
        .to eq('/opt/shared_libs/utils/validation.rb')
    end

    it 'handles relative file paths with absolute root' do
      file_relative = './lib/test.rb'

      # This should work fine (both are converted to absolute internally)
      expect { checker.send(:rel, file_relative) }.not_to raise_error
    end

    it 'works with check_file! when rel encounters ArgumentError' do
      # Test the specific case where rel() would crash with ArgumentError
      # Instead of testing the full check_file! flow, just test that rel() works

      checker_with_edge_case = described_class.new(root: '.', coverage_file: nil, mode: 'off',
        timestamp: Time.now)
      checker_with_edge_case.instance_variable_set(:@root, './subdir')

      file_outside = '/opt/company_gem/lib/core.rb'

      # This should trigger the ArgumentError and return the absolute path
      # instead of crashing with ArgumentError
      result = checker_with_edge_case.send(:rel, file_outside)
      expect(result).to eq('/opt/company_gem/lib/core.rb')

      # Verify it doesn't raise ArgumentError
      expect { checker_with_edge_case.send(:rel, file_outside) }.not_to raise_error
    end

    it 'keeps files outside the project root absolute' do
      # Use a sibling path to ensure both live on the same drive/volume
      file_outside = File.expand_path('../external_file.rb', tmpdir)

      expect(checker.send(:rel, file_outside)).to eq(file_outside)
    end

    it 'reports a stale file outside the project root by its absolute path' do
      Dir.mktmpdir('cov_loupe_outside') do |dir|
        file_outside = File.join(dir, 'out.rb')
        File.write(file_outside, "a = 1\n")
        error_checker = described_class.new(root: tmpdir, coverage_file: nil, mode: 'error',
          timestamp: Time.now)

        # Two coverage entries for a one-line file is a length mismatch
        expect { error_checker.check_file!(file_outside, [1, 0]) }
          .to raise_error(CovLoupe::CoverageDataStaleError) { |e| expect(e.file_path).to eq(file_outside) }
      end
    end

    it 'allows project-level staleness checks to handle coverage outside root' do
      future_time = Time.at(Time.now.to_i + 3600)
      checker_with_relative_root = described_class.new(root: '.', coverage_file: nil, mode: 'error',
        timestamp: future_time)
      checker_with_relative_root.instance_variable_set(:@root, './subdir')

      external_dir = Dir.mktmpdir('scmcp-outside')

      begin
        external_file = File.join(external_dir, 'shared.rb')
        File.write(external_file, "puts 'hi'\n")

        coverage_map = { external_file => [1] }

        expect { project_staleness(checker_with_relative_root, coverage_map) }.not_to raise_error
      ensure
        FileUtils.remove_entry(external_dir) if external_dir && File.directory?(external_dir)
      end
    end
  end

  context 'when checking project-level files not in coverage data' do
    it 'raises error listing files matching the file globs that are not in coverage data' do
      globbed_root = Dir.mktmpdir('globbed')
      begin
        file = File.join(globbed_root, 'lib', 'uncovered.rb')
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, "puts 'hello'\n")

        checker = described_class.new(root: globbed_root, coverage_file: nil, mode: :error,
          file_globs: ['lib/**/*.rb'], timestamp: Time.now.to_i)

        expect do
          project_staleness(checker, {})
        end.to raise_error(CovLoupe::CoverageDataProjectStaleError) { |error|
          expect(error.not_in_coverage_files).to include('lib/uncovered.rb')
        }
      ensure
        FileUtils.remove_entry(globbed_root)
      end
    end

    it 'reports a file matched by overlapping file globs only once' do
      write_file(File.join(tmpdir, 'lib', 'uncovered.rb'), ['puts 1'])

      checker = described_class.new(root: tmpdir, coverage_file: nil, mode: :off,
        file_globs: ['lib/**/*.rb', 'lib/*.rb'], timestamp: Time.now.to_i)

      expect(project_staleness(checker, {})[:not_in_coverage_files]).to eq(['lib/uncovered.rb'])
    end

    it 'does not report files as newer when timestamp is 0 in project check' do
      file = File.join(tmpdir, 'test.rb')
      write_file(file, %w[a b])
      coverage_map = { file => [1, 1] }

      checker = described_class.new(root: tmpdir, coverage_file: nil, mode: :error,
        timestamp: 0)

      details = project_staleness(checker, coverage_map)
      expect(details[:newer_files]).to be_empty
      expect(details[:timestamp_status]).to eq('missing')
    end
  end

  context 'when handling file permission errors in project checks' do
    let(:test_file) { File.join(tmpdir, 'test.rb') }
    let(:checker_mode) { :off }
    let(:checker_timestamp) { Time.now.to_i }
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: checker_mode,
        timestamp: checker_timestamp)
    end

    # Examples stub File.file? for one path; every other call must reach the real method.
    before { allow(File).to receive(:file?).and_call_original }

    def create_test_file(path, content)
      File.write(path, content)
    end

    it 'handles File.file? errors gracefully in compute_newer_and_deleted_files' do
      file1 = File.join(tmpdir, 'accessible.rb')
      file2 = File.join(tmpdir, 'unreadable.rb')
      create_test_file(file1, "puts 'ok'\n")
      create_test_file(file2, "puts 'denied'\n")

      coverage_map = { file1 => [1], file2 => [1] }

      allow(File).to receive(:file?).with(file2).and_raise(Errno::EACCES.new('Permission denied'))

      details = project_staleness(checker, coverage_map)
      expect(details[:unreadable_files]).to include('unreadable.rb')
    end

    it 'reports a file once when both the project and per-file checks find it unreadable' do
      create_test_file(test_file, "puts 'test'\n")
      allow(File).to receive(:file?).with(test_file).and_raise(Errno::EACCES.new('Permission denied'))

      details = checker.check_project_with_lines!({ test_file => [1] }, coverage_files: [test_file])
      expect(details[:unreadable_files]).to eq(['test.rb'])
    end

    it 'handles File.mtime errors gracefully in compute_newer_and_deleted_files' do
      create_test_file(test_file, "puts 'test'\n")
      coverage_map = { test_file => [1] }
      checker_with_valid_timestamp = described_class.new(
        root: tmpdir, coverage_file: nil, mode: :off, timestamp: Time.at(100)
      )

      allow(File).to receive(:mtime).with(test_file)
        .and_raise(Errno::EPERM.new('Operation not permitted'))

      details = project_staleness(checker_with_valid_timestamp, coverage_map)
      expect(details[:unreadable_files]).to include('test.rb')
    end

    # ProjectTotalsBuilder relies on this: totals have no without_coverage unreadable count.
    it 'lists an unreadable glob-matched file absent from coverage as not in coverage, not unreadable' do
      covered = File.join(tmpdir, 'covered.rb')
      [covered, test_file].each { |path| create_test_file(path, "x\n") }
      %i[binread mtime].each do |method|
        allow(File).to receive(method).and_call_original
        allow(File).to receive(method).with(test_file).and_raise(Errno::EACCES.new('Permission denied'))
      end
      globbing = described_class.new(root: tmpdir, coverage_file: nil, file_globs: ['*.rb'],
        timestamp: Time.at(100))

      details = globbing.check_project_with_lines!({ covered => [1] }, coverage_files: [covered])
      expect(details).to include(not_in_coverage_files: ['test.rb'], unreadable_files: [])
    end

    it 'reports unreadable files with read errors in check_project_with_lines!' do
      create_test_file(test_file, "line1\nline2\n")
      coverage_map = { test_file => [1, 1] }

      allow(File).to receive(:binread).with(test_file)
        .and_raise(Errno::EACCES.new('Permission denied'))

      details = checker.check_project_with_lines!(coverage_map, coverage_files: [test_file])
      expect(details[:unreadable_files]).to include('test.rb')
      expect(details[:file_statuses][test_file]).to eq('unreadable')
    end

    it 'raises error in error mode when unreadable files are present' do
      create_test_file(test_file, "line1\nline2\n")
      coverage_map = { test_file => [1, 1] }
      error_checker = described_class.new(root: tmpdir, coverage_file: nil, mode: :error,
        timestamp: Time.now.to_i)

      allow(File).to receive(:binread).with(test_file)
        .and_raise(Errno::EACCES.new('Permission denied'))

      expect do
        error_checker.check_project_with_lines!(coverage_map, coverage_files: [test_file])
      end.to raise_error(CovLoupe::CoverageDataProjectStaleError) { |error|
        expect(error.unreadable_files).to include('test.rb')
      }
    end
  end

  context 'when the file mtime is at the coverage timestamp boundary' do
    # Coverage is written after the tests finish, so a file saved in the same second as
    # the coverage timestamp must not be reported as newer; one saved a second later must be.
    let(:file) { File.join(tmpdir, 'lib', 'boundary.rb') }
    let(:timestamp) { Time.at(1_700_000_000) }
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: :off, timestamp: timestamp)
    end

    # Two lines, matching the [1, 1] coverage below, so no length mismatch hides 'newer'.
    before do
      write_file(file, %w[a b])
    end

    [
      { desc: 'is not newer when mtime equals the timestamp', offset: 0, newer: false },
      { desc: 'is newer when mtime is one second after the timestamp', offset: 1, newer: true },
    ].each do |tc|
      it "the file check #{tc[:desc]}" do
        mtime = Time.at(timestamp.to_i + tc[:offset])
        File.utime(mtime, mtime, file)

        details = checker.send(:compute_file_staleness_details, file, [1, 1])

        expect(details[:newer]).to be(tc[:newer])
      end

      it "the project check #{tc[:desc]}" do
        mtime = Time.at(timestamp.to_i + tc[:offset])
        File.utime(mtime, mtime, file)

        details = project_staleness(checker, { file => [1, 1] })

        expect(details[:newer_files]).to eq(tc[:newer] ? ['lib/boundary.rb'] : [])
      end
    end
  end

  context 'when a file has more than one problem' do
    # The source file was written now, long after the coverage timestamp of 100, so it
    # is also newer than the coverage.
    let(:file) { File.join(tmpdir, 'lib', 'both.rb') }
    let(:checker) do
      described_class.new(root: tmpdir, coverage_file: nil, mode: :off, timestamp: Time.at(100))
    end

    # Two lines, matching the [1, 1] coverage below, so no length mismatch hides 'newer'.
    before do
      write_file(file, %w[a b])
    end

    it 'reports a newer file that cannot be read only as unreadable' do
      allow(File).to receive(:binread).and_call_original
      allow(File).to receive(:binread).with(file).and_raise(Errno::EACCES.new('Permission denied'))

      details = checker.check_project_with_lines!({ file => [1, 1] }, coverage_files: [file])

      aggregate_failures do
        expect(details[:unreadable_files]).to eq(['lib/both.rb'])
        expect(details[:newer_files]).to eq([])
        expect(details[:file_statuses][file]).to eq('unreadable')
      end
    end

    it 'reports a newer file with a wrong line count only as a length mismatch' do
      details = checker.check_project_with_lines!({ file => [1, 1, 1] }, coverage_files: [file])

      aggregate_failures do
        expect(details[:length_mismatch_files]).to eq(['lib/both.rb'])
        expect(details[:newer_files]).to eq([])
        expect(details[:file_statuses][file]).to eq('length_mismatch')
      end
    end

    it 'reports a deleted file as deleted, not also as a length mismatch' do
      gone = File.join(tmpdir, 'lib', 'gone.rb')

      details = checker.check_project_with_lines!({ gone => [1, 1, 1] }, coverage_files: [gone])

      aggregate_failures do
        expect(details[:deleted_files]).to eq(['lib/gone.rb'])
        expect(details[:length_mismatch_files]).to eq([])
        expect(details[:file_statuses][gone]).to eq('deleted')
      end
    end
  end

  context 'when performing additional checks' do
    it 'flags deleted files present only in coverage' do
      checker = described_class.new(root: tmpdir, coverage_file: nil,
        mode: :error, timestamp: Time.now.to_i)
      coverage_map = {
        File.join(tmpdir, 'lib', 'does_not_exist_anymore.rb') => [1],
      }
      expect do
        project_staleness(checker, coverage_map)
      end.to raise_error(CovLoupe::CoverageDataProjectStaleError)
    end

    it 'does not raise for empty file_globs when nothing else is stale' do
      checker = described_class.new(root: tmpdir, coverage_file: nil,
        mode: :error,
        file_globs: [], timestamp: Time.now.to_i)
      expect do
        project_staleness(checker, {})
      end.not_to raise_error
    end
  end
end
