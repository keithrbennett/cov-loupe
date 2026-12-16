# frozen_string_literal: true

require 'pathname'

module CovLoupe
  module Scripts
    # @api private
    module ReleaseMetadata
      ROOT = Pathname.new(__dir__).join('../../..').expand_path
      VERSION_FILE = 'lib/cov_loupe/version.rb'
      NOTES_FILE = 'RELEASE_NOTES.md'
      # Shape check: at least MAJOR.MINOR.PATCH, dot-separated. Gem::Version does the rest.
      VERSION_PATTERN = /\A\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*\z/
      VERSION_LINE = /^([ \t]*VERSION[ \t]*=[ \t]*)(['"])([^'"\r\n]+)\2/
      # What follows the name on a "##" heading: end of line, or whitespace and an annotation
      # such as "(Breaking)".
      HEADING_TAIL = /(?:[ \t]+[^\r\n]*)?\r?$/
      UNRELEASED_MARKER = /[ \t]+\(Unreleased\)/
      NOT_UNRELEASED = /(?!#{UNRELEASED_MARKER.source}(?:[ \t]|\r?$))/
      UNRELEASED_HEADING =
        /^## v(?<version>\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*)#{UNRELEASED_MARKER.source}#{HEADING_TAIL.source}/
      RELEASE_HEADING =
        /^## v(?<version>\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*)#{NOT_UNRELEASED.source}#{HEADING_TAIL.source}/
      SECTION_HEADING = /^##(?:[ \t]|\r?$)/
      # Lower-level headings (e.g. a placeholder "### Breaking") are not release notes.
      SUBHEADING = /\A[ \t]{0,3}\#{3,6}(?:[ \t]|\r?$)/
      # A blank line, or a list marker with nothing (or only a task checkbox) after it.
      BLANK_OR_EMPTY_ITEM = /\A\s*(?:(?:[-*+]|\d+[.)])(?:[ \t]+\[[ xX]\])?)?\s*\z/
      # A horizontal rule: three or more of the same marker, e.g. "---" or "* * *".
      HORIZONTAL_RULE = /\A {0,3}([-*_])(?:[ \t]*\1){2,}\s*\z/
      # A fenced code block, possibly starting in a list item. As in Markdown, an unclosed one
      # runs to the end of the file, and only a tilde fence allows backticks after the marker.
      FENCED_CODE = /
        ^[ \t]*(?:(?:[-*+]|\d+[.)])[ \t]+)*
        (?<fence>(?<mark>`)`{2,}(?=[^`\n]*$)|(?<mark>~)~{2,})[^\n]*(?:\n|\z)
        (?<body>.*?)
        (?:^[ \t]*\k<fence>\k<mark>*[ \t]*\r?$|\z)
      /mx
      # As in Markdown, a comment that starts a line runs to "-->" or, if unterminated, to the
      # end of the file. One that starts mid-line must close before the next blank line, so a
      # literal `<!--` in prose does not hide the sections after it.
      HTML_COMMENT = /^ {0,3}<!--.*?(?:-->|\z)|<!--(?:(?!\n[ \t]*\r?\n).)*?-->/m
      # One alternation, so whichever construct opens first wins (a comment marker inside a
      # code block is code, and a fence inside a comment is a comment).
      CODE_OR_COMMENT = /#{FENCED_CODE}|#{HTML_COMMENT}/
      # Lines that are not release notes.
      UNRELEASED_PLACEHOLDER = '_No entries yet._'
      UNRELEASED_PLACEHOLDER_LINE = /\A[ \t]*#{Regexp.escape(UNRELEASED_PLACEHOLDER)}\s*\z/
      NON_CONTENT = [BLANK_OR_EMPTY_ITEM, HORIZONTAL_RULE, SUBHEADING, UNRELEASED_PLACEHOLDER_LINE].freeze
      RELEASE_GEM_DIR = Pathname.new('pkg/release').freeze

      def self.release_gem_path(version)
        RELEASE_GEM_DIR.join("cov-loupe-#{version}.gem")
      end

      # A version is valid only if RubyGems accepts it AND Gem::Version#to_s reproduces it
      # verbatim. #to_s is what `gem build` uses for the built gem's filename, so this is the
      # precise test for "will the artifact filename match our VERSION string and release tag".
      # It rejects forms RubyGems accepts but rewrites, e.g. "7.1.0-rc.1" becomes
      # "7.1.0.pre.rc.1", and rejects build metadata ("+build.1") outright via
      # Gem::Version.correct?. It does NOT reject other RubyGems-legal oddities that #to_s
      # happens to preserve verbatim, such as a leading zero ("07.1.0") or an upper-case
      # prerelease token ("7.1.0.RC1") — those are unusual but pose no filename-mismatch risk.
      def self.valid_version?(version)
        return false unless version.is_a?(String)
        return false unless version.match?(VERSION_PATTERN) && Gem::Version.correct?(version)

        Gem::Version.new(version).to_s == version
      end

      def self.version_from(source)
        matches = source.lines.filter_map { |line| line.match(VERSION_LINE) }
        return matches.first[3] if matches.one?

        nil
      end

      def self.replace_version(source, version)
        source.sub(VERSION_LINE) do
          match = Regexp.last_match
          "#{match[1]}#{match[2]}#{version}#{match[2]}"
        end
      end

      # Matches "## v<version>" at end of line, or followed by whitespace and any
      # annotation (e.g. "## v5.0.0 (Breaking)"), excluding "(Unreleased)" headings.
      # The version must be a whole token: "## v5.0.0.pre.1" does not match version
      # "5.0.0", since the character right after it is neither whitespace nor end-of-line.
      def self.release_heading?(source, version)
        mask_code_and_comments(source).match?(release_heading_pattern(version))
      end

      # The character index of the finalized heading for the version, or nil if absent.
      def self.release_heading_index(source, version)
        mask_code_and_comments(source).index(release_heading_pattern(version))
      end

      def self.release_section_content?(source, version)
        section_content?(source, release_heading_pattern(version))
      end

      # Guidance for an empty release section. It names the stable base version and no
      # particular prerelease token, since .pre, .rc, and .beta versions are all accepted.
      def self.empty_section_guidance(version)
        base = Gem::Version.new(version).release
        "add release notes (or consolidate notes from any earlier v#{base} prerelease sections)"
      end

      def self.latest_released_version(source)
        versions = mask_code_and_comments(source).lines.filter_map do |line|
          match = line.match(RELEASE_HEADING)
          next unless match && valid_version?(match[:version])

          Gem::Version.new(match[:version])
        end
        versions.max
      end

      # Offsets in source of each "## v<version> (Unreleased)" heading line (without its "\n").
      def self.unreleased_heading_ranges(source)
        mask_code_and_comments(source).to_enum(:scan, UNRELEASED_HEADING).map do
          match = Regexp.last_match
          match.begin(0)...match.end(0)
        end
      end

      def self.unreleased_content?(source)
        section_content?(source, UNRELEASED_HEADING)
      end

      def self.release_heading_pattern(version)
        /^## v#{Regexp.escape(version)}#{NOT_UNRELEASED.source}#{HEADING_TAIL.source}/
      end
      private_class_method :release_heading_pattern

      # True if the "##" section introduced by the first line matching heading_pattern has
      # real notes: anything other than blank lines, empty list items, horizontal rules,
      # lower-level headings, HTML comments, and empty code blocks.
      def self.section_content?(source, heading_pattern)
        lines = mask_code_and_comments(source).lines
        heading_index = lines.index { |line| line.match?(heading_pattern) }
        return false unless heading_index

        section = lines[(heading_index + 1)..].take_while { |line| !line.match?(SECTION_HEADING) }
        section.any? { |line| NON_CONTENT.none? { |pattern| line.match?(pattern) } }
      end
      private_class_method :section_content?

      # Overwrites text in which a "##" line is not a heading, one character for another so
      # that offsets still apply to source. Code becomes "x"s, since it counts as notes;
      # comments and empty code blocks become blank.
      def self.mask_code_and_comments(source)
        source.gsub(CODE_OR_COMMENT) do |text|
          has_code = Regexp.last_match[:body]&.match?(/\S/)
          text.gsub(/\S/, has_code ? 'x' : ' ')
        end
      end
    end
  end
end
