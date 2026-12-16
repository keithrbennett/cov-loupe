# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require 'cov_loupe/scripts/release_start_next'

RSpec.describe CovLoupe::Scripts::ReleaseStartNext do
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/cov_loupe/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }
  let(:files) { [version_file, notes_file] }

  before do
    version_file.dirname.mkpath
    version_file.write("module CovLoupe\n  VERSION = '7.0.1' unless defined?(CovLoupe::VERSION)\nend\n")
    notes_file.write("# Release Notes\n\n## v7.0.1\n\n* Café\n")
  end

  after { root.rmtree }

  def start_next
    capture_io(swallow_exit: true) { described_class.new(root: root).call }
  end

  def rejected_start_next
    before = files.map(&:binread)
    result, _out, err = start_next
    expect(result).to be_a(SystemExit)
    expect(files.map(&:binread)).to eq(before)
    err
  end

  it 'bumps VERSION to the next patch prerelease and inserts an unreleased heading' do
    _result, out, err = start_next

    expect(version_file.read)
      .to eq("module CovLoupe\n  VERSION = '7.0.2.pre' unless defined?(CovLoupe::VERSION)\nend\n")
    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("# Release Notes\n\n## v7.0.2 (Unreleased)\n\n## v7.0.1\n\n* Café\n")
    expect(out).to include('7.0.2.pre', "git commit -m 'Start development on 7.0.2.pre'")
    expect(err).to be_empty
  end

  it 'preserves CRLF line endings' do
    files.each { |file| file.binwrite(file.binread.gsub("\n", "\r\n")) }
    start_next
    expect(notes_file.binread).to include("## v7.0.2 (Unreleased)\r\n\r\n## v7.0.1\r\n")
    expect(files.map(&:binread)).to all(satisfy { |text| text.count("\n") == text.scan("\r\n").size })
  end

  it 'ignores a release heading inside a comment' do
    comment = "<!--\n## v7.0.0\n-->\n"
    notes_file.write(comment + notes_file.read)
    start_next
    expect(notes_file.read(encoding: 'UTF-8'))
      .to start_with("#{comment}# Release Notes\n\n## v7.0.2 (Unreleased)\n\n## v7.0.1")
  end

  it 'rejects a prerelease VERSION' do
    version_file.write("VERSION = '7.0.2.pre'\n")
    expect(rejected_start_next).to include('already a prerelease')
  end

  it 'rejects an unreadable VERSION' do
    version_file.write("VERSION = '7.0'\n")
    expect(rejected_start_next).to include('does not have exactly one valid VERSION')
  end

  it 'rejects when the current version has no finalized heading in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n## v7.0.1 (Unreleased)\n\n* New\n")
    expect(rejected_start_next).to include('has no finalized heading for v7.0.1')
  end

  it 'rejects when RELEASE_NOTES.md already has an unreleased heading' do
    notes_file.write("# Release Notes\n\n## v7.1.0 (Unreleased)\n\n## v7.0.1\n\n* Café\n")
    expect(rejected_start_next).to include("already has an '(Unreleased)' heading")
  end

  it 'rejects when VERSION is not the latest release in RELEASE_NOTES.md' do
    notes_file.write("# Release Notes\n\n## v7.1.0\n\n* Newer\n\n## v7.0.1\n\n* Café\n")
    expect(rejected_start_next).to include('is not the latest release in RELEASE_NOTES.md (v7.1.0)')
  end

  it 'rejects a version without exactly three segments' do
    version_file.write("VERSION = '7.0.1.1'\n")
    notes_file.write("# Release Notes\n\n## v7.0.1.1\n\n* Café\n")
    expect(rejected_start_next).to include('must have exactly three segments')
  end

  it 'inserts above the current version heading even if an older heading appears earlier' do
    notes_file.write("# Release Notes\n\n## v7.0.0\n\n* Older\n\n## v7.0.1\n\n* Café\n")
    start_next
    expect(notes_file.read(encoding: 'UTF-8')).to eq(
      "# Release Notes\n\n## v7.0.0\n\n* Older\n\n" \
      "## v7.0.2 (Unreleased)\n\n## v7.0.1\n\n* Café\n"
    )
  end

  %w[lib/cov_loupe/version.rb RELEASE_NOTES.md].each do |path|
    it "restores both files and can be run again after a partial write failure on #{path}" do
      failing = described_class.new(root: root)
      failed_once = false
      allow(failing).to receive(:write).and_call_original
      allow(failing).to receive(:write).with(path, anything) do |target, content|
        unless failed_once
          failed_once = true
          root.join(target).binwrite(content[0, 5])
          raise Errno::ENOSPC
        end
        root.join(target).binwrite(content)
      end
      expect { failing.call }.to raise_error(Errno::ENOSPC)

      result, _out, _err = start_next
      expect(result).not_to be_a(SystemExit)
      expect(version_file.read).to include('7.0.2.pre')
      expect(notes_file.read).to include('## v7.0.2 (Unreleased)')
    end
  end

  it 'does not rewrite RELEASE_NOTES.md if writing VERSION fails' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('lib/cov_loupe/version.rb', /7\.0\.2\.pre/).and_raise(Errno::ENOSPC)
    expect(failing).not_to receive(:write).with('RELEASE_NOTES.md', anything)
    expect { failing.call }.to raise_error(Errno::ENOSPC)
  end

  it 'warns and re-raises the original error if rollback also fails' do
    failing = described_class.new(root: root)
    allow(failing).to receive(:write).and_call_original
    allow(failing).to receive(:write).with('RELEASE_NOTES.md', anything).and_raise(Errno::ENOSPC)
    allow(failing).to receive(:write).with('lib/cov_loupe/version.rb', /7\.0\.1/).and_raise(Errno::EACCES)
    expect { failing.call }
      .to raise_error(Errno::ENOSPC)
      .and output(%r{WARNING: Failed to restore lib/cov_loupe/version\.rb}).to_stderr
  end
end
