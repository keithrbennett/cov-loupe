# frozen_string_literal: true

require 'pathname'
require_relative 'release_metadata'

module CovLoupe
  module Scripts
    # @api private
    class ReleaseBump
      ROOT = Pathname.new(__dir__).join('../../..').expand_path

      def initialize(version)
        @version = version.to_s
      end

      def call
        $stdout.sync = true
        abort_with('Provide a version, for example: rake "release:bump[7.1.0]"') if @version.empty?
        abort_with("Invalid release version: #{@version}") unless ReleaseMetadata.valid_version?(@version)

        version_file = ROOT.join('lib/cov_loupe/version.rb')
        notes_file = ROOT.join('RELEASE_NOTES.md')
        # Binary mode, so that Windows does not convert the files' line endings.
        version_source = version_file.read(mode: 'rb', encoding: 'UTF-8')
        notes_source = notes_file.read(mode: 'rb', encoding: 'UTF-8')

        previous_version = ReleaseMetadata.version_from(version_source)
        abort_with("Could not find exactly one VERSION assignment in #{version_file}") unless
          previous_version
        unreleased_ranges = ReleaseMetadata.unreleased_heading_ranges(notes_source)
        if unreleased_ranges.empty?
          abort_with("No '## Unreleased' heading found in #{notes_file}")
        elsif unreleased_ranges.size > 1
          abort_with("Found #{unreleased_ranges.size} '## Unreleased' headings in #{notes_file}; " \
                     'expected one')
        end
        abort_with("Release notes already contain a heading for v#{@version}") if
          ReleaseMetadata.release_heading?(notes_source, @version)
        verify_version_progression!(previous_version, notes_source)

        updated_version = ReleaseMetadata.replace_version(version_source, @version)
        updated_notes = insert_release_heading(notes_source, unreleased_ranges.first)

        version_file.binwrite(updated_version)
        notes_file.binwrite(updated_notes)
        puts "Updated lib/cov_loupe/version.rb and RELEASE_NOTES.md for v#{@version}."
        unless ReleaseMetadata.release_section_content?(updated_notes, @version)
          warn("WARNING: RELEASE_NOTES.md section for v#{@version} is empty (placeholders such as " \
               'subheadings, comments, and empty list items do not count); ' \
               "#{ReleaseMetadata.empty_section_guidance(@version)} before running " \
               'bin/pre-release-check.')
        end
        print_next_steps(previous_version)
      end

      # Puts the release heading below the Unreleased one (leaving the placeholder
      # under Unreleased and stripping any leftover placeholder from the finalized
      # section), moving any annotation, such as "(Breaking)", to the release heading.
      private def insert_release_heading(notes_source, unreleased_range)
        heading = notes_source[unreleased_range]
        annotation = heading.delete_prefix('## Unreleased').strip
        suffix = annotation.empty? ? '' : " #{annotation}"
        carriage_return = heading.end_with?("\r") ? "\r" : ''
        newline = "#{carriage_return}\n"
        placeholder = ReleaseMetadata::UNRELEASED_PLACEHOLDER
        replacement = "## Unreleased#{newline}#{newline}#{placeholder}#{newline}#{newline}" \
                      "## v#{@version}#{suffix}#{carriage_return}"

        before = notes_source[0...unreleased_range.begin]
        after = strip_placeholder_from_section(notes_source[unreleased_range.end..])
        "#{before}#{replacement}#{after}"
      end

      # Remove any placeholder line (plus one adjacent blank line) from the section
      # immediately following the Unreleased heading, preserving line endings and
      # ignoring placeholders or headings inside comments/fenced code blocks.
      private def strip_placeholder_from_section(after_heading)
        leading_nl = after_heading.start_with?("\n") ? "\n" : ''
        rest = leading_nl.empty? ? after_heading : after_heading[1..]
        return after_heading if rest.empty?

        lines = rest.lines
        masked_lines = ReleaseMetadata.mask_code_and_comments(rest).lines
        end_idx = masked_lines.index { |line| line.match?(ReleaseMetadata::SECTION_HEADING) } || lines.length
        cleaned = remove_placeholder_lines(lines[0...end_idx], masked_lines[0...end_idx])
        "#{leading_nl}#{(cleaned + lines[end_idx..]).join}"
      end

      private def remove_placeholder_lines(section, masked_section)
        result = []
        idx = 0
        while idx < section.length
          if masked_section[idx].strip == ReleaseMetadata::UNRELEASED_PLACEHOLDER
            if idx + 1 < section.length && section[idx + 1].strip.empty?
              idx += 2
            else
              result.pop if idx + 1 == section.length && result.last&.strip&.empty?
              idx += 1
            end
          else
            result << section[idx]
            idx += 1
          end
        end
        result
      end

      private def verify_version_progression!(current_version, notes_source)
        unless ReleaseMetadata.valid_version?(current_version)
          abort_with("Current VERSION #{current_version.inspect} is not a valid release version; " \
                     'fix lib/cov_loupe/version.rb before bumping.')
        end

        target = Gem::Version.new(@version)
        if target < Gem::Version.new(current_version)
          abort_with("Target version #{@version} is older than current VERSION #{current_version}.")
        end

        latest_released = ReleaseMetadata.latest_released_version(notes_source)
        return unless latest_released && target <= latest_released

        abort_with(
          "Target version #{@version} must be newer than latest release heading v#{latest_released} " \
          'in RELEASE_NOTES.md.'
        )
      end

      private def print_next_steps(previous_version)
        puts
        puts 'Next steps:'
        puts '  git --no-pager diff lib/cov_loupe/version.rb RELEASE_NOTES.md'
        if major_bump?(previous_version)
          puts "  Major release: add docs/user/migrations/MIGRATING_TO_V#{major(@version)}.md, link it from"
          puts '    the migration indexes, and make sure RELEASE_NOTES.md has a ### Breaking section'
          puts '    (see docs/dev/RELEASING.md, "Major releases")'
        end
        puts '  git add lib/cov_loupe/version.rb RELEASE_NOTES.md  # plus any docs you changed'
        puts "  git commit -m 'Release version #{@version}'"
        puts '  git push origin main'
        puts '  bin/pre-release-check'
      end

      private def major(version) = version.to_s[/\A\d+/].to_i

      # A stable X.0.0 always counts, so finalizing X.0.0.pre.N (same major) still gets the reminder.
      private def major_bump?(previous_version)
        return true if stable_major_release?

        previous_version && major(@version) > major(previous_version)
      end

      private def stable_major_release?
        !Gem::Version.new(@version).prerelease? && @version.match?(/\A\d+\.0\.0\z/)
      end

      private def abort_with(message)
        warn "ERROR: #{message}"
        exit 1
      end
    end
  end
end
