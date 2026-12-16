# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'pathname'
require 'time'
require_relative 'command_execution'
require_relative 'release_metadata'

module CovLoupe
  module Scripts
    # @api private
    class PreReleaseCheck
      include CommandExecution

      ROOT = Pathname.new(__dir__).join('../../..').expand_path
      CI_RUN_FIELDS = 'databaseId,headSha,status,conclusion,event,startedAt'
      CI_POLL_ATTEMPTS = 100
      CI_POLL_INTERVAL = 3

      def initialize(rerun_ci: false)
        @rerun_ci = rerun_ci
      end

      # Maps the `rake "release:check[rerun_ci]"` argument list to the rerun_ci flag, rejecting
      # typos and extra arguments instead of silently running without a fresh CI run.
      def self.rerun_ci_from_rake_args(args)
        return false if args.empty? || args == ['']
        return true if args == ['rerun_ci']

        abort("ERROR: Invalid arguments to release:check: #{args.inspect} " \
              "(expected 'rerun_ci' or no argument)")
      end

      def call
        $stdout.sync = true
        Dir.chdir(ROOT) do
          verify_git_clean!
          puts '✓ Git working tree is clean'

          @version = fetch_version
          @tag_name = "v#{@version}"
          puts "✓ Preparing release for version #{@version}"

          verify_tag_new!

          verify_release_notes!
          puts "✓ Release notes found for #{@tag_name}"
          warn_about_unreleased_content!

          verify_branch!
          puts '✓ On main branch'

          verify_sync!
          puts '✓ Local branch is in sync with origin/main'

          verify_tag_new!
          puts "✓ Tag #{@tag_name} does not yet exist"

          verify_ci_passed!
          puts '✓ GitHub Actions CI passed'

          verify_ready_to_build!
          build_gem!
          puts '✓ Gem built successfully'

          puts "\nBuild complete! #{@gem_relative_path} is the authoritative artifact; do not rebuild it."
          puts
          puts "  Built from commit: #{@head_sha}"
          puts "  SHA256: #{@gem_sha256}"
          puts
          puts 'To finish the release, run:'
          puts
          puts '  bundle exec rake release:smoke_test'
          puts "  git tag -a #{@tag_name} -m 'Version #{@version}' #{@head_sha}"
          puts '  git push origin main --follow-tags'
          puts "  shasum -a 256 #{@gem_relative_path}"
          puts "  gem push #{@gem_relative_path}"
          puts
          puts 'Then draft the GitHub release via the web UI.'
        end
      end

      private def verify_git_clean!(context = nil)
        status = run_command(%w[git status --porcelain], print_output: false)
        return if status.strip.empty?

        if context
          abort_with("Uncommitted changes appeared #{context}. Commit or stash, then re-run " \
                     'bin/pre-release-check.')
        else
          abort_with('Uncommitted changes present. Commit or stash before releasing.')
        end
      end

      private def verify_branch!
        current_branch = run_command(%w[git rev-parse --abbrev-ref HEAD], print_output: false).strip
        abort_with('Releases must be cut from the main branch.') unless current_branch == 'main'
      end

      private def verify_sync!
        run_command(%w[git fetch origin --tags], print_output: true)
        @head_sha = run_command(%w[git rev-parse HEAD], print_output: false).strip
        remote = run_command(%w[git rev-parse origin/main], print_output: false).strip
        return if @head_sha == remote

        base = run_command(%w[git merge-base HEAD origin/main], print_output: false).strip

        if base == @head_sha
          abort_with('Local main is behind origin. Pull before releasing.')
        elsif base == remote
          abort_with('Local main is ahead of origin. Push before releasing.')
        else
          abort_with('Local main has diverged from origin. Reconcile before releasing.')
        end
      end

      private def verify_ci_passed!
        runs = ci_runs(@head_sha)

        unless @rerun_ci
          latest = newest_run(runs)
          if latest
            if latest['status'] != 'completed'
              watch_ci_run(latest['databaseId'])
              return
            elsif latest['conclusion'] == 'success'
              puts "Using successful CI run #{latest['databaseId']} for HEAD SHA #{@head_sha}."
              return
            else
              puts "Latest CI run #{latest['databaseId']} finished with " \
                   "#{latest['conclusion'].inspect} for HEAD SHA #{@head_sha}; " \
                   'starting a fresh run (check `gh run view ' \
                   "#{latest['databaseId']} --log-failed` if it fails again)."
            end
          end
        end

        existing_run_ids = runs.map { |run| run['databaseId'] }
        puts 'Starting a fresh CI run (--rerun-ci); ignoring existing runs for HEAD.' if @rerun_ci
        run_command(%w[gh workflow run test.yml --ref main], print_output: true)
        puts 'Waiting for workflow to initialize...'

        run_id = find_triggered_run_id(@head_sha, existing_run_ids)
        watch_ci_run(run_id)
      end

      # Newest by startedAt, which a re-run advances (createdAt stays at the first attempt);
      # databaseId (assigned in increasing order) breaks exact ties so the choice does not
      # depend on the order gh lists runs. A missing or unparseable timestamp aborts rather
      # than guessing, since misplacing a newer failed run could reuse an older pass.
      private def newest_run(runs)
        return nil if runs.empty?

        runs.max_by { |r| [parse_run_time(r), r['databaseId'].to_i] }
      end

      private def parse_run_time(run)
        Time.iso8601(run['startedAt'].to_s)
      rescue ArgumentError
        abort_with("CI run #{run['databaseId']} has an invalid startedAt timestamp " \
                   "#{run['startedAt'].inspect}; cannot determine the newest run.")
      end

      private def watch_ci_run(run_id)
        puts "Monitoring CI build (Run ID: #{run_id})..."
        run_interactive(['gh', 'run', 'watch', run_id.to_s, '--exit-status'])
      end

      private def find_triggered_run_id(head_sha, existing_run_ids)
        CI_POLL_ATTEMPTS.times do |attempt|
          runs = ci_runs(head_sha)
          matching_run = runs.find do |run|
            run['event'] == 'workflow_dispatch' && !existing_run_ids.include?(run['databaseId'])
          end
          return matching_run['databaseId'] if matching_run

          sleep CI_POLL_INTERVAL if attempt < CI_POLL_ATTEMPTS - 1
        end

        abort_with("Timed out waiting for workflow run to appear for HEAD SHA #{head_sha}")
      end

      private def ci_runs(head_sha)
        runs_json = run_command(
          %w[gh run list --workflow test.yml --branch main --limit 100] +
            ['--commit', head_sha, '--json', CI_RUN_FIELDS],
          print_output: false
        )
        return [] if runs_json.empty?

        JSON.parse(runs_json).select { |run| run['headSha'] == head_sha }
      rescue JSON::ParserError => e
        abort_with("Failed to parse GitHub API response: #{e.message}")
      end

      private def fetch_version
        version_file = ROOT.join('lib/cov_loupe/version.rb')
        version_source = version_file.read(encoding: 'UTF-8')
        version = ReleaseMetadata.version_from(version_source)
        abort_with("Could not find exactly one VERSION constant in #{version_file}") unless version
        abort_with("Invalid release version in #{version_file}: #{version}") unless
          ReleaseMetadata.valid_version?(version)
        version
      end

      private def verify_release_notes!
        release_notes = ROOT.join('RELEASE_NOTES.md').read(encoding: 'UTF-8')
        unless ReleaseMetadata.release_heading?(release_notes, @version)
          abort_with(
            "Add a '## #{@tag_name}' section to RELEASE_NOTES.md before releasing.\n" \
            "Run `bundle exec rake \"release:bump[#{@version}]\"` (or the version you want\n" \
            "to release) to update lib/cov_loupe/version.rb and RELEASE_NOTES.md,\n" \
            'then commit and push before running bin/pre-release-check.'
          )
        end
        return if ReleaseMetadata.release_section_content?(release_notes, @version)

        message = "RELEASE_NOTES.md section for #{@tag_name} is empty (placeholders such as " \
                  'subheadings, comments, and empty list items do not count); ' \
                  "#{ReleaseMetadata.empty_section_guidance(@version)} before releasing."
        if ReleaseMetadata.unreleased_content?(release_notes)
          message += "\nNotes are still under an '(Unreleased)' heading; move them under '## #{@tag_name}'."
        end
        abort_with(message)
      end

      private def warn_about_unreleased_content!
        release_notes = ROOT.join('RELEASE_NOTES.md').read(encoding: 'UTF-8')
        return unless ReleaseMetadata.unreleased_content?(release_notes)

        warn("WARNING: RELEASE_NOTES.md still has content under an '(Unreleased)' heading; " \
             "review whether it belongs in #{@tag_name}.")
      end

      private def verify_tag_new!(context = nil)
        existing_tag = run_command(['git', 'tag', '-l', @tag_name], print_output: false)
          .split("\n").include?(@tag_name)
        return unless existing_tag

        if context
          abort_with("Tag #{@tag_name} appeared #{context}. Check whether #{@version} was already " \
                     'released before continuing.')
        else
          abort_with(
            "Tag #{@tag_name} already exists (lib/cov_loupe/version.rb is still at #{@version}).\n" \
            "Run `bundle exec rake \"release:bump[<NEW_VERSION>]\"` to update\n" \
            "lib/cov_loupe/version.rb and RELEASE_NOTES.md, then commit and push\n" \
            'before running bin/pre-release-check.'
          )
        end
      end

      private def verify_ready_to_build!
        verify_git_clean!('during the CI check')
        current_head = run_command(%w[git rev-parse HEAD], print_output: false).strip
        if current_head != @head_sha
          abort_with("HEAD moved from #{@head_sha} to #{current_head} during the CI check. " \
                     'Re-run bin/pre-release-check.')
        end

        run_command(%w[git fetch origin --tags], print_output: false)
        remote = run_command(%w[git rev-parse origin/main], print_output: false).strip
        if remote != @head_sha
          abort_with("origin/main moved from #{@head_sha} to #{remote} during the CI check. " \
                     'Reconcile and re-run bin/pre-release-check.')
        end

        verify_tag_new!('during the CI check')
      end

      private def build_gem!
        @gem_relative_path = ReleaseMetadata.release_gem_path(@version)
        @gem_file = ROOT.join(@gem_relative_path)
        FileUtils.mkdir_p(@gem_file.dirname)
        FileUtils.rm_f(@gem_file)
        run_command(['gem', 'build', 'cov-loupe.gemspec', '--output', @gem_relative_path.to_s],
          print_output: true)
        abort_with("Gem file #{@gem_file} not found after build.") unless @gem_file.exist?
        @gem_sha256 = Digest::SHA256.file(@gem_file).hexdigest
      end
    end
  end
end
