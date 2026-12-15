# frozen_string_literal: true

require 'spec_helper'
require 'fileutils'
require 'tmpdir'
require 'cov_loupe/scripts/release_bump'

RSpec.describe CovLoupe::Scripts::ReleaseBump do
  subject(:bump) { described_class.new(version) }

  let(:version) { '7.1.0' }
  let(:root) { Pathname.new(Dir.mktmpdir) }
  let(:version_file) { root.join('lib/cov_loupe/version.rb') }
  let(:notes_file) { root.join('RELEASE_NOTES.md') }

  before do
    stub_const('CovLoupe::Scripts::ReleaseBump::ROOT', root)
    FileUtils.mkdir_p(version_file.dirname)
    version_file.write("module CovLoupe\n  VERSION = '7.0.0.pre.1' unless defined?(CovLoupe::VERSION)\nend\n")
    notes_file.write("# Release Notes\n\n## Unreleased\n\n- Changes for the next release\n")
  end

  after { FileUtils.remove_entry(root) }

  it 'updates the version and release notes heading' do
    _out, _err = capture_io { bump.call }

    expect(version_file.read).to include("VERSION = '7.1.0'")
    expect(notes_file.read)
      .to include("## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n\n- Changes for the next release\n")
  end

  it 'moves an annotation on the Unreleased heading onto the new version heading' do
    notes_file.write("# Release Notes\n\n## Unreleased (Breaking)\n\n- Changes for the next release\n")

    _out, _err = capture_io { bump.call }

    expect(notes_file.read).to include(
      "## Unreleased\n\n_No entries yet._\n\n## v7.1.0 (Breaking)\n\n- Changes for the next release\n"
    )
  end

  it 'moves an annotation onto the new version heading with CRLF line endings' do
    notes_file.binwrite("## Unreleased (Breaking)  \r\n\r\n- Changes\r\n")

    _out, _err = capture_io { bump.call }

    expect(notes_file.binread)
      .to eq("## Unreleased\r\n\r\n_No entries yet._\r\n\r\n## v7.1.0 (Breaking)\r\n\r\n- Changes\r\n")
  end

  it 'strips a leftover placeholder from the finalized release section' do
    notes_file.write(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      - Added feature.

      ## v7.0.0
    MD

    _out, _err = capture_io { bump.call }

    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      ## v7.1.0

      - Added feature.

      ## v7.0.0
    MD
  end

  it 'leaves one blank line and warns when finalizing a placeholder-only unreleased section' do
    notes_file.write(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      ## v7.0.0

      - Old.
    MD

    _result, _out, err = capture_io { bump.call }

    expect(err).to include('WARNING: RELEASE_NOTES.md section for v7.1.0 is empty')
    expect(notes_file.read).to eq(<<~MD)
      # Release Notes

      ## Unreleased

      _No entries yet._

      ## v7.1.0

      ## v7.0.0

      - Old.
    MD
  end

  it 'handles a placeholder at EOF, CRLF line endings, and preserves extra blank lines elsewhere' do
    notes_file.binwrite(
      "# Release Notes\r\n\r\n## Unreleased\r\n\r\n_No entries yet._\r\n\r\n- A\r\n\r\n\r\n- B\r\n"
    )
    _out, _err = capture_io { bump.call }
    expect(notes_file.binread).to eq(
      "# Release Notes\r\n\r\n## Unreleased\r\n\r\n_No entries yet._\r\n\r\n" \
      "## v7.1.0\r\n\r\n- A\r\n\r\n\r\n- B\r\n"
    )

    notes_file.binwrite("# Release Notes\n\n## Unreleased\n\n_No entries yet._\n")
    _result, _out, err = capture_io { bump.call }
    expect(err).to include('WARNING:')
    expect(notes_file.binread).to eq("# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n")

    notes_file.binwrite("# Release Notes\n\n## Unreleased\n\n_No entries yet._\n- Adjacent bullet.\n")
    _out, _err = capture_io { bump.call }
    expect(notes_file.binread).to eq(
      "# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n\n- Adjacent bullet.\n"
    )
  end

  it 'does not treat a heading that only starts with Unreleased as the Unreleased heading' do
    notes_file.write("## UnreleasedNotes\n")

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include("No '## Unreleased' heading found")
  end

  it 'prints next-step commands without major-release guidance for a minor bump' do
    _result, out, _err = capture_io { bump.call }

    expect(out).to include('git --no-pager diff', "Release version 7.1.0'", 'bin/pre-release-check')
    expect(out).not_to include('MIGRATING_TO_V')
  end

  it 'points to major-release documentation work when the major version increases' do
    _result, out, _err = capture_io { described_class.new('8.0.0').call }

    expect(out).to include('docs/user/migrations/MIGRATING_TO_V8.md', '### Breaking')
  end

  it 'points to major-release documentation work when finalizing a major prerelease' do
    _result, out, _err = capture_io { described_class.new('7.0.0').call }

    expect(out).to include('docs/user/migrations/MIGRATING_TO_V7.md', '### Breaking')
  end

  it 'omits major-release guidance when bumping between prereleases of the same major' do
    _result, out, _err = capture_io { described_class.new('7.0.0.pre.2').call }

    expect(out).not_to include('MIGRATING_TO_V')
  end

  it 'accepts the project prerelease version format' do
    prerelease_bump = described_class.new('7.1.0.pre.1')

    expect { suppress_io { prerelease_bump.call } }.not_to raise_error
    expect(version_file.read).to include("VERSION = '7.1.0.pre.1'")
    expect(notes_file.read).to include("## v7.1.0.pre.1\n")
  end

  it 'rejects an invalid version without changing either file' do
    invalid_bump = described_class.new('7.1.0+build.1')
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { invalid_bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Invalid release version: 7.1.0+build.1')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  {
    'an HTML comment'     => "<!-- Ünused\n## Unreleased\n-->\n",
    'a fenced code block' => "```markdown\n## Unreleased (é)\n```\n",
  }.each do |description, example|
    it "leaves an Unreleased heading inside #{description} alone and updates the real one" do
      notes_file.write("#{example}\n## Unreleased <!-- draft -->\n\n- Fix\n\n#{example}")

      _out, _err = capture_io { bump.call }

      expect(notes_file.read(encoding: 'UTF-8')).to eq(
        "#{example}\n## Unreleased\n\n_No entries yet._\n\n## v7.1.0 <!-- draft -->\n\n- Fix\n\n#{example}"
      )
    end

    it "rejects notes whose only Unreleased heading is inside #{description}" do
      notes_file.write(example)
      original_version = version_file.read

      _result, _out, err = capture_io do
        expect { bump.call }.to raise_error(SystemExit)
      end

      expect(err).to include("No '## Unreleased' heading found")
      expect(version_file.read).to eq(original_version)
      expect(notes_file.read(encoding: 'UTF-8')).to eq(example)
    end
  end

  it 'rejects duplicate Unreleased headings without editing files' do
    original_version = version_file.read
    notes_file.write("## v7.0.0\n\n## Unreleased\n\n## Unreleased\n")
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include("Found 2 '## Unreleased' headings")
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'accepts a target version equal to the current VERSION' do
    version_file.write("module CovLoupe\n  VERSION = '7.1.0'\nend\n")

    _out, _err = capture_io { bump.call }

    expect(version_file.read).to include("VERSION = '7.1.0'")
    expect(notes_file.read).to include("## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n")
  end

  it 'reads the files as UTF-8 whatever the default encoding is' do
    notes_file.write("## Unreleased\n\n- Café\n", encoding: 'UTF-8')
    default_encoding = Encoding.default_external
    begin
      Encoding.default_external = Encoding::US_ASCII
      _out, _err = capture_io { bump.call }
    ensure
      Encoding.default_external = default_encoding
    end

    expect(notes_file.read(encoding: 'UTF-8'))
      .to eq("## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n\n- Café\n")
  end

  it 'rejects a target version older than current VERSION' do
    version_file.write("module CovLoupe\n  VERSION = '7.2.0'\nend\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { described_class.new('7.1.0').call }.to raise_error(SystemExit)
    end

    expect(err).to include('Target version 7.1.0 is older than current VERSION 7.2.0.')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'rejects a target version not newer than the latest released heading' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n- Fix\n\n## v7.2.0\n\n- Earlier\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { described_class.new('7.1.0').call }.to raise_error(SystemExit)
    end

    expect(err).to include('Target version 7.1.0 must be newer than latest release heading v7.2.0')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'warns when the finalized release section is empty' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n## v7.0.0\n\n- Old\n")

    _result, _out, err = capture_io { bump.call }

    expect(err).to include('WARNING: RELEASE_NOTES.md section for v7.1.0 is empty',
      'earlier v7.1.0 prerelease sections')
  end

  it 'warns when the finalized release section has only a placeholder subheading' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n### Breaking\n\n## v7.0.0\n\n- Old\n")

    _result, _out, err = capture_io { described_class.new('8.0.0').call }

    expect(err).to include('WARNING: RELEASE_NOTES.md section for v8.0.0 is empty')
  end

  it 'points a prerelease empty-section warning at the stable base version' do
    notes_file.write("# Release Notes\n\n## Unreleased\n\n## v7.0.0\n\n- Old\n")

    _result, _out, err = capture_io { described_class.new('7.1.0.pre.1').call }

    expect(err).to include('section for v7.1.0.pre.1 is empty', 'earlier v7.1.0 prerelease sections')
    expect(err).not_to include('.pre.1.pre.*')
  end

  it 'rejects bumping when the current VERSION is invalid without changing either file' do
    version_file.write("module CovLoupe\n  VERSION = '7.0'\nend\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Current VERSION "7.0" is not a valid release version')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'refuses a version that already has a release heading' do
    notes_file.write("## v7.1.0\n\n- Existing release\n\n## Unreleased\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Release notes already contain a heading for v7.1.0')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'refuses an empty version without changing either file' do
    empty_bump = described_class.new('')
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { empty_bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Provide a version')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'refuses a nil version without changing either file' do
    nil_bump = described_class.new(nil)
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { nil_bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Provide a version')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'refuses a missing VERSION assignment without changing either file' do
    version_file.write("module CovLoupe\nend\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Could not find exactly one VERSION assignment')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  it 'refuses a duplicate VERSION assignment without changing either file' do
    version_file.write("VERSION = '7.0.0'\nVERSION = '7.0.1'\n")
    original_version = version_file.read
    original_notes = notes_file.read

    _result, _out, err = capture_io do
      expect { bump.call }.to raise_error(SystemExit)
    end

    expect(err).to include('Could not find exactly one VERSION assignment')
    expect(version_file.read).to eq(original_version)
    expect(notes_file.read).to eq(original_notes)
  end

  { 'LF' => "\n", 'CRLF' => "\r\n" }.each do |name, newline|
    it "preserves #{name} line endings in both files" do
      version_source = "module CovLoupe\n  VERSION = '%s'\nend\n".gsub("\n", newline)
      version_file.binwrite(format(version_source, '7.0.0'))
      notes_file.binwrite("# Release Notes\n\n## Unreleased\n\n- A change\n".gsub("\n", newline))

      _out, _err = capture_io { bump.call }

      expect(version_file.binread).to eq(format(version_source, '7.1.0'))
      expect(notes_file.binread)
        .to eq("# Release Notes\n\n## Unreleased\n\n_No entries yet._\n\n## v7.1.0\n\n- A change\n"
          .gsub("\n", newline))
    end
  end
end
