# frozen_string_literal: true

require 'spec_helper'
require 'cov_loupe/scripts/release_metadata'

RSpec.describe CovLoupe::Scripts::ReleaseMetadata do
  describe '.valid_version?' do
    # 07.1.0, 7.1.0.rc.01, and 7.1.0.RC1 are unusual but RubyGems::Version#to_s preserves them
    # verbatim, so they pose no risk of the built gem's filename diverging from VERSION.
    %w[7.1.0 0.0.1 10.20.30 7.1.0.pre.1 7.1.0.rc.1 7.1.0.beta 07.1.0 7.1.0.rc.01 7.1.0.RC1]
      .each do |version|
        it "accepts #{version}" do
          expect(described_class.valid_version?(version)).to be(true)
        end
      end

    {
      '7.1.0+build.1' => 'build metadata (rejected by RubyGems)',
      '7.1.0-rc.1'    => 'hyphen prerelease (RubyGems renames it to 7.1.0.pre.rc.1)',
      '7.1.0.pre-1'   => 'hyphen inside a prerelease segment (RubyGems renames it)',
      '7.1'           => 'fewer than three segments',
      '7.1.0.'        => 'trailing dot',
      'v7.1.0'        => 'leading v',
      ''              => 'empty string',
      nil             => 'nil',
      7.1             => 'non-string',
    }.each do |version, reason|
      it "rejects #{version.inspect} (#{reason})" do
        expect(described_class.valid_version?(version)).to be(false)
      end
    end
  end

  describe '.version_from' do
    it 'returns the version from a single VERSION assignment' do
      source = "module CovLoupe\n  VERSION = '7.1.0'\nend\n"
      expect(described_class.version_from(source)).to eq('7.1.0')
    end

    it 'returns nil when there is no VERSION assignment' do
      expect(described_class.version_from("module CovLoupe\nend\n")).to be_nil
    end

    it 'returns nil when there are multiple VERSION assignments' do
      source = "VERSION = '7.1.0'\nVERSION = '7.2.0'\n"
      expect(described_class.version_from(source)).to be_nil
    end

    it 'matches a VERSION assignment with a trailing guard clause' do
      source = "  VERSION = '7.1.0' unless defined?(CovLoupe::VERSION)\n"
      expect(described_class.version_from(source)).to eq('7.1.0')
    end
  end

  describe '.replace_version' do
    it 'replaces the version while preserving surrounding formatting and quote style' do
      source = "module CovLoupe\n  VERSION = '7.0.0' unless defined?(CovLoupe::VERSION)\nend\n"
      updated = described_class.replace_version(source, '7.1.0')
      expect(updated).to eq("module CovLoupe\n  VERSION = '7.1.0' unless defined?(CovLoupe::VERSION)\nend\n")
    end

    it 'preserves double-quote style' do
      source = 'VERSION = "7.0.0"'
      expect(described_class.replace_version(source, '7.1.0')).to eq('VERSION = "7.1.0"')
    end

    it 'returns the source unchanged when there is no VERSION assignment' do
      source = "module CovLoupe\nend\n"
      expect(described_class.replace_version(source, '7.1.0')).to eq(source)
    end
  end

  describe '.release_heading?' do
    it 'matches a bare heading for the version' do
      expect(described_class.release_heading?("## v7.1.0\n", '7.1.0')).to be(true)
    end

    it 'matches a heading with a trailing annotation' do
      expect(described_class.release_heading?("## v7.1.0 (Breaking)\n", '7.1.0')).to be(true)
    end

    it 'matches a heading with trailing CRLF' do
      expect(described_class.release_heading?("## v7.1.0\r\n", '7.1.0')).to be(true)
    end

    it 'does not match a different version' do
      expect(described_class.release_heading?("## v7.2.0\n", '7.1.0')).to be(false)
    end

    it 'does not match a heading where the version is a prefix of a longer token' do
      expect(described_class.release_heading?("## v7.1.0.pre.1\n", '7.1.0')).to be(false)
    end

    it 'does not match an unreleased heading for the version' do
      expect(described_class.release_heading?("## v7.1.0 (Unreleased)\n", '7.1.0')).to be(false)
      expect(described_class.release_heading?("## v7.1.0 (Unreleased) (Breaking)\n", '7.1.0')).to be(false)
    end

    {
      'a comment'                                      => "<!--\n## v7.1.0\n-->\n",
      'a fenced code block'                            => "```markdown\n## v7.1.0\n```\n",
      'a backtick fence after a mixed-marker line'     => "```\n```~~~\n## v7.1.0\n```\n",
      'a tilde fence after a mixed-marker line'        => "~~~\n~~~```\n## v7.1.0\n~~~\n",
      'an unclosed fence'                              => "```\n## v7.1.0\n",
      'a tilde fence with a backtick after the marker' => "~~~ a`b\n## v7.1.0\n~~~\n",
    }.each do |description, source|
      it "does not match a heading inside #{description}" do
        expect(described_class.release_heading?(source, '7.1.0')).to be(false)
      end
    end

    it 'matches a heading after a fence closed by a longer run of the same marker' do
      source = "```\n## v1.0.0\n`````\n\n## v7.1.0\n\n~~~\nx\n~~~~\n\n## v7.0.0\n"
      found = %w[1.0.0 7.1.0 7.0.0].map { |version| described_class.release_heading?(source, version) }
      expect(found).to eq([false, true, true])
    end

    it 'does not match when there is no heading at all' do
      expect(described_class.release_heading?("# Release Notes\n", '7.1.0')).to be(false)
    end
  end

  describe '.release_heading_index' do
    it 'returns the character index of the finalized heading ignoring comments and code blocks' do
      source = "<!--\n## v7.1.0\n-->\n\n```\n## v7.1.0\n```\n\n## v7.1.0 (Unreleased)\n\n## v7.1.0\n"
      index = described_class.release_heading_index(source, '7.1.0')
      expect(source[index..]).to eq("## v7.1.0\n")
    end

    it 'returns nil when the version has no finalized heading' do
      expect(described_class.release_heading_index("## v7.1.0 (Unreleased)\n", '7.1.0')).to be_nil
    end
  end

  describe '.unreleased_content?' do
    it 'returns false when there is no Unreleased heading' do
      expect(described_class.unreleased_content?("# Release Notes\n\n## v7.1.0\n")).to be(false)
    end

    it 'returns false when the Unreleased section is empty' do
      source = "## v7.1.0 (Unreleased)\n\n## v7.0.0\n\n- Old change\n"
      expect(described_class.unreleased_content?(source)).to be(false)
    end

    it 'returns false when the Unreleased section has only blank lines' do
      source = "## v7.1.0 (Unreleased)\n\n\n## v7.0.0\n"
      expect(described_class.unreleased_content?(source)).to be(false)
    end

    it 'returns true when the Unreleased section has content' do
      source = "## v7.1.0 (Unreleased)\n\n- Pending change\n\n## v7.0.0\n"
      expect(described_class.unreleased_content?(source)).to be(true)
    end

    it 'returns true when the Unreleased section is the last section in the file' do
      source = "## v7.0.0\n\n- Old change\n\n## v7.1.0 (Unreleased)\n\n- Pending change\n"
      expect(described_class.unreleased_content?(source)).to be(true)
    end

    it 'returns false when the Unreleased section has only the placeholder line' do
      source = "## v7.1.0 (Unreleased)\n\n_No entries yet._\n\n## v7.0.0\n\n- Old change\n"
      expect(described_class.unreleased_content?(source)).to be(false)
    end

    it 'returns false when the Unreleased section has only placeholder subheadings and comments' do
      source = "## v7.1.0 (Unreleased)\n\n### Added\n\n<!-- add entries here -->\n\n" \
               "## v7.0.0\n\n- Old change\n"
      expect(described_class.unreleased_content?(source)).to be(false)
    end
  end

  describe '.release_gem_path' do
    it 'returns the release gem path under pkg/release/' do
      expect(described_class.release_gem_path('7.1.0')).to eq(Pathname.new('pkg/release/cov-loupe-7.1.0.gem'))
    end
  end

  describe '.release_section_content?' do
    it 'returns true when the version section has non-blank content' do
      source = "## v7.2.0 (Unreleased)\n\n## v7.1.0\n\n- A change\n\n## v7.0.0\n"
      expect(described_class.release_section_content?(source, '7.1.0')).to be(true)
    end

    it 'returns false when the version section is empty or only blank lines' do
      source = "## v7.2.0 (Unreleased)\n\n## v7.1.0\n\n\n## v7.0.0\n\n- Old change\n"
      expect(described_class.release_section_content?(source, '7.1.0')).to be(false)
    end

    it 'returns false when the version heading is missing' do
      expect(described_class.release_section_content?("## v7.0.0\n\n- Old\n", '7.1.0')).to be(false)
    end

    it 'returns false when the version heading is the last line' do
      source = "## v7.0.0\n\n- Old\n\n## v7.1.0"
      expect(described_class.release_section_content?(source, '7.1.0')).to be(false)
    end

    {
      'a subheading'                 => "### Breaking\n",
      'nested subheadings with CRLF' => "### Breaking\r\n\r\n#### Details\r\n",
      'a single-line comment'        => "<!-- TODO -->\n",
      'a multi-line comment'         => "<!--\n  TODO: write notes\n-->\n",
      'an unterminated comment'      => "<!-- TODO\n- not rendered\n",
      'a commented-out bullet'       => "- <!-- TODO -->\n",
      'empty task-list items'        => "- [ ]\n* [x] \n",
      'an empty code block'          => "```ruby\n\n```\n",
      'a horizontal rule'            => "---\n\n* * *\n",
      'empty list items'             => "* \n-\n1.\r\n",
      'a bare ## with CRLF after it' => "\r\n##\r\n\r\n- Another section\r\n",
      'the unreleased placeholder'   => "_No entries yet._\n",
      'subheadings and comments'     => "### Breaking\n\n<!-- TODO -->\n\n### Fixed\n",
    }.each do |description, body|
      it "returns false when the section has only #{description}" do
        source = "## v7.1.0\n\n#{body}\n## v7.0.0\n\n- Old change\n"
        expect(described_class.release_section_content?(source, '7.1.0')).to be(false)
      end
    end

    {
      'a bullet under a subheading'     => "### Breaking\n\n- Removed a method\n",
      'text after a comment'            => "<!-- note --> Fixed a bug\n",
      'text after a multi-line comment' => "<!--\nTODO\n-->\nFixed a bug\n",
      'a comment containing a heading'  => "<!--\n## Draft\n-->\n\n- Fixed a bug\n",
      'a code block with ## lines'      => "```sh\n## setup\n```\n",
      'a literal <!-- in inline code'   => "- Handle `<!--` in notes\n",
      'hash marks in prose'             => "Use `##` in headings\n",
    }.each do |description, body|
      it "returns true when the section has #{description}" do
        source = "## v7.1.0\n\n#{body}\n## v7.0.0\n"
        expect(described_class.release_section_content?(source, '7.1.0')).to be(true)
      end
    end
  end

  describe 'code blocks and comments before the release section' do
    {
      'a commented-out copy of the heading' => "<!--\n## v7.1.0\n-->\n",
      'a literal <!-- in inline code'       => "- Handle `<!--` in notes\n",
      'a <!-- inside a code block'          => "```html\n<!--\n```\n",
      'a code block in a list item'         => "- ```sh\n  ## setup\n  ```\n",
    }.each do |description, unreleased|
      it "finds the real section after #{description}" do
        source = "## v7.2.0 (Unreleased)\n\n#{unreleased}\n## v7.1.0\n\n%s" \
                 "## v7.0.0\n\n- Old <!-- x -->\n\n```\nx\n```\n"
        results = ['', "- A change\n\n"].map do |notes|
          described_class.release_section_content?(format(source, notes), '7.1.0')
        end
        expect(results).to eq([false, true])
      end
    end
  end

  describe '.empty_section_guidance' do
    {
      '7.1.0'       => 'v7.1.0',
      '7.1.0.pre.2' => 'v7.1.0',
      '8.0.0.rc.1'  => 'v8.0.0',
    }.each do |version, expected|
      it "points #{version} at #{expected} prerelease sections" do
        expect(described_class.empty_section_guidance(version))
          .to include("earlier #{expected} prerelease sections")
      end
    end
  end

  describe '.latest_released_version' do
    it 'returns the highest valid released version across headings' do
      source = "## v7.2.0 (Unreleased)\n\n## v7.1.0.pre.1\n\n## v7.0.0 (Breaking)\n\n## v6.2.1\n"
      expect(described_class.latest_released_version(source)).to eq(Gem::Version.new('7.1.0.pre.1'))
    end

    it 'ignores headings inside comments and fenced code blocks' do
      source = "<!--\n## v9.0.0\n-->\n\n```\n## v8.0.0\n```\n\n## v7.0.0\n"
      expect(described_class.latest_released_version(source)).to eq(Gem::Version.new('7.0.0'))
    end

    it 'returns nil when no released headings exist' do
      expect(described_class.latest_released_version("## v7.0.1 (Unreleased)\n")).to be_nil
    end
  end
end
