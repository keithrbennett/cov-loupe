# frozen_string_literal: true

require 'pathname'

module CovLoupe
  module Scripts
    # @api private
    module ReleaseMetadata
      # Shape check: at least MAJOR.MINOR.PATCH, dot-separated. Gem::Version does the rest.
      VERSION_PATTERN = /\A\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*\z/
      VERSION_LINE = /^([ \t]*VERSION[ \t]*=[ \t]*)(['"])([^'"\r\n]+)\2/
      # An optional annotation after whitespace (e.g. "## Unreleased (Breaking)") is captured
      # so release:bump can carry it onto the new version heading.
      UNRELEASED_HEADING = /^## Unreleased(?:[ \t]+(?<annotation>[^\r\n]*?))?[ \t]*\r?$/
      # Everything after the version token on a release heading: end of line, or whitespace
      # and an annotation. Shared by RELEASE_HEADING and release_heading_pattern.
      RELEASE_HEADING_TAIL = /(?:[ \t]+[^\r\n]*)?\r?$/
      RELEASE_HEADING = /^## v(?<version>\d+\.\d+\.\d+(?:\.[0-9A-Za-z]+)*)#{RELEASE_HEADING_TAIL.source}/
      SECTION_HEADING = /^##(?:[ \t]|$)/
      # Lower-level headings (e.g. a placeholder "### Breaking") and HTML comments (e.g.
      # "<!-- TODO -->", possibly spanning lines or left unterminated) are not release notes.
      SUBHEADING = /\A[ \t]{0,3}\#{3,6}(?:[ \t]|\r?$)/
      HTML_COMMENT = /<!--.*?(?:-->|\z)/m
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
      # annotation (e.g. "## v5.0.0 (Breaking)"). The version must be a whole token:
      # "## v5.0.0.pre.1" does not match version "5.0.0", since the character right
      # after it is neither whitespace nor end-of-line. This is intentional: a heading
      # counts as "already released" for a version regardless of trailing prose.
      def self.release_heading?(source, version)
        source.match?(release_heading_pattern(version))
      end

      def self.release_section_content?(source, version)
        section_content?(source, release_heading_pattern(version))
      end

      # Guidance for an empty release section. Prerelease notes are consolidated from the
      # sections of the stable base version ("v7.1.0.pre.*"), never "v7.1.0.pre.1.pre.*".
      def self.empty_section_guidance(version)
        base = Gem::Version.new(version).release
        "add release notes (or consolidate notes from any earlier v#{base}.pre.* sections)"
      end

      def self.latest_released_version(source)
        versions = source.lines.filter_map do |line|
          match = line.match(RELEASE_HEADING)
          next unless match && valid_version?(match[:version])

          Gem::Version.new(match[:version])
        end
        versions.max
      end

      def self.unreleased_content?(source)
        section_content?(source, UNRELEASED_HEADING)
      end

      def self.release_heading_pattern(version)
        /^## v#{Regexp.escape(version)}#{RELEASE_HEADING_TAIL.source}/
      end
      private_class_method :release_heading_pattern

      # True if the "##" section introduced by the first line matching heading_pattern has
      # real notes: anything other than blank lines, lower-level headings, and HTML comments.
      def self.section_content?(source, heading_pattern)
        lines = source.lines
        heading_index = lines.index { |line| line.match?(heading_pattern) }
        return false unless heading_index

        section = lines[(heading_index + 1)..].take_while { |line| !line.match?(SECTION_HEADING) }
        section.join.gsub(HTML_COMMENT, '').lines.any? do |line|
          !line.strip.empty? && !line.match?(SUBHEADING)
        end
      end
      private_class_method :section_content?
    end
  end
end
