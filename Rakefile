# frozen_string_literal: true

begin
  require 'bundler/setup'
  require 'rspec/core/rake_task'
  RSpec::Core::RakeTask.new(:spec)
  task default: :spec
rescue LoadError
  task :spec do
    abort 'RSpec is not installed. Add it to your bundle and run `bundle install`.'
  end
  task default: :spec
end

begin
  require 'rubocop/rake_task'
  RuboCop::RakeTask.new
rescue LoadError
  task :rubocop do
    abort 'RuboCop is not installed. Add it to your bundle and run `bundle install`.'
  end
end

namespace :security do
  desc 'Audit dependencies for vulnerabilities with bundler-audit'
  task :bundler_audit do
    sh 'bundle exec bundle audit check --update'
  end

  desc 'Audit Ruby and RubyGems for known vulnerabilities with ruby_audit'
  task :ruby_audit do
    sh 'bundle exec ruby-audit check'
  end

  desc 'Run all security audits'
  task :all do
    failures = []

    begin
      Rake::Task['security:bundler_audit'].invoke
    rescue => e
      failures << "bundler-audit failed: #{e.message}"
    end

    begin
      Rake::Task['security:ruby_audit'].invoke
    rescue => e
      failures << "ruby-audit failed: #{e.message}"
    end

    begin
      Rake::Task['docs:audit'].invoke
    rescue => e
      failures << "pip-audit failed: #{e.message}"
    end

    if failures.empty?
      puts '--- Security audits completed successfully ---'
      next
    end

    failures.each { |message| warn message }
    abort 'Security audits failed'
  end
end

desc 'Run all security audits'
task security: 'security:all'

# Only build and install: bundler/gem_tasks would also define `release`, but tagging, pushing
# and `gem push` stay manual.
require 'bundler/gem_helper'
gem_helper = Bundler::GemHelper.new(__dir__)

desc 'Build the gem into pkg/'
task :build do
  gem_helper.build_gem
end

desc 'Build and install the gem locally'
task :install do
  gem_helper.install_gem
end

require_relative 'lib/cov_loupe/scripts/pre_release_check'
require_relative 'lib/cov_loupe/scripts/release_bump'
require_relative 'lib/cov_loupe/scripts/release_smoke_test'
require_relative 'lib/cov_loupe/scripts/release_start_next'
require_relative 'lib/cov_loupe/scripts/latest_ci_status'
require_relative 'lib/cov_loupe/scripts/setup_doc_server'
require_relative 'lib/cov_loupe/scripts/start_doc_server'

namespace :release do
  desc 'Set the gem version and finalize its (Unreleased) heading in the release notes'
  task :bump, [:version] do |_task, args|
    CovLoupe::Scripts::ReleaseBump.new(args[:version]).call
  end

  desc 'Run pre-release checks (same as bin/pre-release-check); pass rerun_ci to force a fresh CI run'
  task :check, [:rerun_ci] do |_task, args|
    rerun_ci = CovLoupe::Scripts::PreReleaseCheck.rerun_ci_from_rake_args(args.to_a)
    CovLoupe::Scripts::PreReleaseCheck.new(rerun_ci: rerun_ci).call
  end

  desc 'Install the built release gem into a temporary gem directory and run it (default: ' \
    'pkg/release/cov-loupe-<VERSION>.gem built by bin/pre-release-check)'
  task :smoke_test, [:gem_file] do |_task, args|
    CovLoupe::Scripts::ReleaseSmokeTest.new(args[:gem_file]).call
  end

  desc 'Bump VERSION to the next patch .pre and add an (Unreleased) heading to RELEASE_NOTES.md'
  task :start_next do
    CovLoupe::Scripts::ReleaseStartNext.new.call
  end
end

namespace :ci do
  desc 'Get latest CI status'
  task :status do
    CovLoupe::Scripts::LatestCiStatus.new.call
  end
end

desc 'Get latest CI status'
task ci: 'ci:status'

namespace :docs do
  desc 'Build documentation with mkdocs'
  task :build do
    sh 'bin/build-docs'
  end

  desc 'Audit locked documentation dependencies for known vulnerabilities (pip-audit)'
  task :audit do
    sh 'bin/audit-docs-deps'
  end

  desc 'Regenerate requirements-lock.txt from requirements.txt'
  task :update_deps do
    sh 'bin/update-docs-deps'
  end

  desc 'Set up python environment for docs'
  task :setup do
    CovLoupe::Scripts::SetupDocServer.new.call
  end

  desc 'Start documentation server'
  task :serve do
    CovLoupe::Scripts::StartDocServer.new.call
  end
end

desc 'Build documentation with mkdocs; `rake docs` defaults to build'
task docs: 'docs:build'

desc 'Run full test suite (rubocop + rspec + docs build)'
task test: %i[rubocop spec docs:build]
