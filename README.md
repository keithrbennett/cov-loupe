<!-- Invisible SEO-friendly H1 -->
<h1 style="position:absolute; left:-9999px; top:auto; width:1px; height:1px; overflow:hidden;">
  CovLoupe
</h1>

<p style="text-align:center; margin-bottom:-36px;">
  <img src="https://raw.githubusercontent.com/keithrbennett/cov-loupe/main/dev/images/cov-loupe-logo.png" alt="CovLoupe logo" width="560">
</p>

<p style="text-align:center;">
  An MCP server, command line utility, and library for Ruby SimpleCov test coverage analysis.
</p>

**[Documentation Website](https://keithrbennett.github.io/cov-loupe/)**

[![Gem Version](https://badge.fury.io/rb/cov-loupe.svg)](https://badge.fury.io/rb/cov-loupe)
[![Documentation](https://img.shields.io/badge/docs-online-blue.svg)](https://keithrbennett.github.io/cov-loupe/)

## ⭐ AI Test Coverage Analysis

**Hand one prompt to your AI coding agent and get a written report of where your tests fall short and why it matters.**

With the [Test Coverage Analysis prompt](docs/user/prompts/test-coverage-analysis-prompt.md), your agent uses cov-loupe to:

- **Map your code into logical areas**, from whole subsystems down to a single critical class or method inside a larger file, rather than reporting by file or directory
- **Measure coverage for each area** from cov-loupe's line-level data, with totals that reconcile to the project's
- **Rank the gaps by risk and difficulty**, with a concrete failure example for each and a check for dead code
- **Review test quality**: unit vs. integration balance, weak assertions, testing anti-patterns, and the well-tested areas worth copying
- **Recommend next steps in priority order**, each with a ready-to-use prompt for an agent to implement it

To run it:

1. Install cov-loupe (`gem install cov-loupe`). [Setting up the MCP server](docs/user/MCP_INTEGRATION.md) is optional; without it, the agent uses the CLI, which is slower.
2. Run your full test suite and make sure it passes. The prompt does not run tests; it checks that the coverage data is current and stops if it isn't.
3. Start your agent in your project root and paste in the contents of the [prompt](docs/user/prompts/test-coverage-analysis-prompt.md). The installed gem also has a copy that matches its version, at `docs/user/prompts/test-coverage-analysis-prompt.md` in the directory that holds the README `cov-loupe -p docs-local` prints.

The agent writes a timestamped Markdown report to `untracked/` if your project root has that directory (useful if you gitignore it), otherwise to the project root. It runs unattended and changes nothing else, so you can run several agents (Claude, Codex, Gemini, ...) at once against the same coverage data and compare their reports.

## What is cov-loupe?

**cov-loupe** makes SimpleCov coverage data queryable and actionable through three interfaces:

- **CLI** - run a single report or query from the command line
- **MCP server** - a local stdio server (no network access) that lets AI assistants query your coverage
- **Ruby library** - a programmatic API for custom tooling

It reads `coverage.json`, the documented JSON output that SimpleCov 1.0.0 and later write alongside the HTML report. It does not load SimpleCov or run your tests.

### Key Features

- ✅ **Multiple interfaces** - CLI, MCP server, and Ruby API
- ✅ **Annotated source code** - `summary`, `uncovered`, and `detailed` can show source lines with coverage markers (`-s full` or `-s uncovered`); with `-s uncovered`, `-n N` sets how many context lines surround each uncovered line
- ✅ **Staleness detection** - flags files whose coverage may be out of date: deleted, modified after the test run, with a changed line count, or unreadable
- ✅ **Multi-suite aware** - reads SimpleCov's already-merged `coverage.json`, so RSpec, Cucumber, and other suites appear as one coverage map
- ✅ **Flexible path resolution** - accepts absolute or relative paths
- ✅ **Error handling suited to each interface** - readable messages in the CLI, exceptions in the library, and `isError` results over MCP

### Practical Use Cases

- Get a full, risk-ranked analysis of your test suite with the [Test Coverage Analysis prompt](docs/user/prompts/test-coverage-analysis-prompt.md)
- Query coverage data from AI assistants, e.g.:
    - "Using the cov-loupe MCP server, analyze test coverage data and write a report to a markdown file containing a free text analysis of each issue and then two tables, one sorted in descending order of urgency, the other in ascending order of level of effort."
    - "Using the cov-loupe MCP server, generate a table of directories and their average coverage rates, in ascending order of coverage."
    - For prompts that explain what your tests miss and why it matters, see [AI Assistant Prompts](docs/user/examples/ai-assistant-prompts.md).
- Find files with the lowest coverage
- Investigate specific files or directories
- Generate CI/CD coverage reports
- Create custom pass/fail predicates for scripts and CI - use the library API or CLI JSON output to implement arbitrarily complex coverage rules beyond simple thresholds (e.g., require higher coverage for critical paths, exempt test utilities, track coverage trends)

## Quick Start

### Installation

```sh
gem install cov-loupe

# Or, to include prerelease versions:
gem install --pre cov-loupe
```

### Upgrading

If you are upgrading from a previous version, please refer to the [Migration Guides](docs/user/migrations/README.md).

### Generate Coverage Data

If your project doesn't use SimpleCov yet, add it to your `Gemfile` and install it:

```sh
bundle add simplecov --group test --require false
```

Then start it at the very top of `spec/spec_helper.rb` (or `test/test_helper.rb`), before your application code loads:

```ruby
require 'simplecov'
SimpleCov.start
```

Then run your test suite:

```sh
# Generate your SimpleCov test coverage data with your test suite run command, e.g.:
bundle exec rspec

# Verify coverage was generated
ls -l coverage/coverage.json
```

This requires SimpleCov 1.0 or later. By default, SimpleCov 0.x writes only `.resultset.json`, which cov-loupe does not read. cov-loupe also rejects the `coverage.json` written by `simplecov_json_formatter`, the separate gem used with 0.x (see [Quick Start](docs/QUICKSTART.md#2-generate-coverage)).

### Basic Usage

**CLI - View Coverage Table:**
```sh
cov-loupe list
# or use the abbreviation
cov-loupe l
```

**CLI - Check Specific File:**
```sh
cov-loupe summary lib/my_app/order.rb
# or use abbreviations: s (summary), u (uncovered)
cov-loupe s lib/my_app/order.rb
cov-loupe u lib/my_app/cli.rb
```

**CLI - Find Project Resources:**

The header of `cov-loupe --help` shows the repository URL, the documentation site URL, and the path to the installed README, for example (excerpt):

```
Repository:            https://github.com/keithrbennett/cov-loupe
Documentation (Web):   https://keithrbennett.github.io/cov-loupe/
Documentation (Local): /path/to/gems/cov-loupe-VERSION/README.md
Screencast:            https://www.bbs-software.com/screencasts/cov-loupe
```

The `-p`/`--path-for` option prints one of these values by itself:

```sh
cov-loupe -p repo
cov-loupe -p docs
cov-loupe -p docs-local
```

Combine it with your operating system's open command (`open` on macOS, `xdg-open` on Linux, `start` on Windows) to open the documentation directly:

```sh
open "$(cov-loupe -p docs)"
```

**Ruby Library:**
```ruby
require "cov_loupe"

model = CovLoupe::CoverageModel.new
list_result = model.list
# => { "schema_version" => 1, "files" => [...], ... }
files = list_result["files"]
# => [{ "file" => "lib/my_app/order.rb", "covered" => 114, "uncovered" => 4, "total" => 118, "percentage" => 96.61, "stale" => "ok" }, ...]

summary = model.summary_for("lib/my_app/order.rb")
# => { "schema_version" => 1, "file" => "lib/my_app/order.rb", "covered" => 114, "uncovered" => 4, "total" => 118, "percentage" => 96.61, "stale" => "ok" }
```

Library payloads report file paths relative to the project root, like the CLI and MCP output; files outside the root keep absolute paths. See [Library API](docs/user/LIBRARY_API.md#schema-version) for the payload compatibility rules.

Only the public API defined under [Public API and Versioning](docs/user/LIBRARY_API.md#public-api-and-versioning), including Ruby classes and methods tagged `@api public`, follows Semantic Versioning; other classes and methods in the gem are internal and may change in any release.

**MCP Server:**
See [MCP Integration Guide](docs/user/MCP_INTEGRATION.md) for AI assistant setup.

**Important for MCP users:** An MCP server's `stdout` must carry only protocol messages, from startup until it exits, so `project_validate` predicates must not print to it. If `cov-loupe -m mcp` prints text such as `Resolving dependencies...` before responding, see [Troubleshooting](docs/user/TROUBLESHOOTING.md#rubygems-wrapper-prints-to-stdout-before-mcp-startup) and [MCP Integration](docs/user/MCP_INTEGRATION.md#stdout-must-stay-clean) for wrapper and RubyGems launcher guidance.

## Commands and Tools

**CLI Subcommands:** `list (l)`, `summary (s)`, `uncovered (u)`, `detailed (d)`, `raw (r)`, `totals (t)`, `validate (v)`

**MCP Tools:** `file_coverage_summary`, `file_coverage_detailed`, `file_coverage_raw`, `file_uncovered_lines`, `project_coverage`, `project_coverage_totals`, `project_validate` (only when the server is started with `--allow-code-predicates`), `help`, `version`

📖 **See also:**

- [CLI Usage Guide](docs/user/CLI_USAGE.md) - Complete command-line reference
- [MCP Integration Guide](docs/user/MCP_INTEGRATION.md#available-mcp-tools-functions) - MCP tools documentation

## Configuring the Coverage File

`cov-loupe` reads `coverage.json`, the output of SimpleCov's JSON formatter. It is described by a versioned JSON schema in the SimpleCov repository, and from SimpleCov 1.0.0 on the default HTML formatter writes it alongside its report, so most projects have one after every test run.

SimpleCov's `.resultset.json` is not read. It is SimpleCov's internal merge cache with no compatibility promises. cov-loupe 6.x and earlier read only that file; 7.0 replaced it with `coverage.json`.

**Discovery.** With no `--coverage-file` argument, `coverage/coverage.json` under the project root is used. That is where SimpleCov writes it by default; for any other location, pass `--coverage-file` (`-c`).

When `--coverage-file` names a **directory**, `coverage.json` inside it is used. When it names a **file**, that file is used as given. A relative path is tried against both the current directory and the project root; if both resolve to different valid coverage locations, it is an ambiguity error, so use an absolute path.

For non-standard locations:

```sh
# Command-line option (highest priority) - use -c or --coverage-file
cov-loupe -c /path/to/your/coverage list

# Environment variable (project-wide default)
export COV_LOUPE_OPTS="-c /path/to/your/coverage"

# MCP server configuration
# Add to your MCP client config (used as defaults for MCP tools):
# "args": ["-m", "mcp", "-c", "/path/to/your/coverage"]
```

**MCP precedence:** For MCP tool calls, arguments passed in the request override the CLI options used to start the server (including those from `COV_LOUPE_OPTS`). When neither sets a value, built-in defaults apply (`root: '.'`, `raise_on_stale: false`, and so on). Presentation options such as `-f` and `-o` do not apply to MCP, though `-O` sets the default `output_chars`; see the [option table](docs/user/MCP_INTEGRATION.md#cli-options-in-mcp-mode). The server caches coverage data and reloads it automatically when the coverage file changes.

See the [CLI Usage Guide](docs/user/CLI_USAGE.md) for complete details.

## Multi-Suite Coverage

SimpleCov merges the results of all suites that ran (RSpec, Cucumber, and so on) before it writes `coverage.json`, so cov-loupe sees one combined coverage map and does no merging of its own. SimpleCov drops results older than its merge timeout (10 minutes by default).

`coverage.json` has a single timestamp for the merged result. If only some suites were re-run after a change, staleness may be under-reported.

To combine coverage from separate CI jobs, save each job's `coverage/.resultset.json` and merge them with `SimpleCov.collate`, for example `SimpleCov.collate Dir['coverage-*/.resultset.json']`. `collate` reads `.resultset.json` files, not `coverage.json`. It ignores the merge timeout by default and writes a combined `coverage.json` through the configured formatters, as a test run does.

## SimpleCov Compatibility

`cov-loupe` does not depend on the `simplecov` gem and never loads it. It reads `coverage.json` written by SimpleCov 1.x, which is already merged across suites. On load it checks the file's `meta.schema_version` (SimpleCov's output format version, e.g. `"1.0"`) and rejects a missing value or a major version other than 1 with an error naming the file and the value found. That includes `coverage.json` files written for SimpleCov 0.x by the separate `simplecov_json_formatter` gem, which carry no `schema_version`. It also rejects a file that lists source files but has line coverage for none of them, as written when SimpleCov runs with `disable_coverage :line`, since cov-loupe reports line coverage only.

**Performance note for large repositories:** SimpleCov 1.2+ embeds up to 100 runs of per-file summary history in `coverage.json` by default. `cov-loupe` parses the full file on load before discarding the unused `"history"` section, so on very large repositories you may want to lower or disable SimpleCov's `history_limit` (see [Large `coverage.json` files](docs/user/TROUBLESHOOTING.md#large-coveragejson-files-simplecov-history)).

## Requirements

- **Ruby >= 3.3** (the oldest Ruby that has not reached end of life)
- `mcp` gem >= 0.15 and < 2.0
- A `coverage.json` written by SimpleCov 1.x (SimpleCov itself is not a cov-loupe dependency)

`gem install` installs `mcp` and the other runtime dependencies (`amazing_print` and `logger`) automatically.

Applications pinned to an `mcp` version older than 0.15 must upgrade it (required since cov-loupe v6), and projects on SimpleCov 0.x must upgrade SimpleCov to produce the `coverage.json` cov-loupe v7 reads. See [Migrating to v7](docs/user/migrations/MIGRATING_TO_V7.md).

### JRuby Compatibility

The test suite passes on JRuby, and to the best of our knowledge the project is JRuby-compatible, except that non-ASCII paths under `LANG=C` are unsupported because the JVM cannot open them in that locale.
If you encounter any JRuby-specific issues, please open a GitHub issue, including as much detail as possible.

## Troubleshooting

- **"command not found"** - See [Installation Guide](docs/user/INSTALLATION.md#require-path)
- **"cannot load such file -- mcp"** - The `mcp` gem is not installed for the Ruby you are running. Reinstall cov-loupe (`gem install cov-loupe`) or run `bundle install`.
- **"Could not find coverage.json"** - Ensure SimpleCov is configured in your test suite, then run tests to generate coverage. See the [Configuring the Coverage File](#configuring-the-coverage-file) section for more details.
- **MCP server won't connect** - Check PATH and Ruby version in [MCP Troubleshooting](docs/user/MCP_INTEGRATION.md#troubleshooting)
- **RVM in sandboxed environments (macOS)** - RVM requires `/bin/ps`, which sandboxes may block. See [Troubleshooting](docs/user/TROUBLESHOOTING.md#running-the-test-suite-with-rvm-codex-macos).

For more detailed help, see the full [Troubleshooting Guide](docs/user/TROUBLESHOOTING.md).

## Documentation Index

The guides below are also published as a website at **[https://keithrbennett.github.io/cov-loupe/](https://keithrbennett.github.io/cov-loupe/)**.

**User Guides:**

- [Quick Start](docs/QUICKSTART.md) - Get up and running in 3 steps
- [User Docs Overview](docs/user/README.md) - Map of all end-user guides
- [Installation](docs/user/INSTALLATION.md) - Setup for different environments
- [Installing a Prerelease](docs/user/installing-a-prerelease-version-of-covloupe.md) - Trying an unreleased version
- [CLI Usage](docs/user/CLI_USAGE.md) - Command-line reference
- [Examples](docs/user/EXAMPLES.md) - AI assistant prompts, CLI and Ruby recipes, CI/CD integration
- [Advanced Usage](docs/user/ADVANCED_USAGE.md) - Staleness detection, path resolution, custom policies, glob filtering
- [Library API](docs/user/LIBRARY_API.md) - Ruby API documentation
- [Error Handling](docs/user/ERROR_HANDLING.md) - Error modes and exceptions
- [Logging](docs/user/LOGGING.md) - Log targets, initialization probes, and file creation
- [MCP Integration](docs/user/MCP_INTEGRATION.md) - AI assistant configuration
- [Troubleshooting](docs/user/TROUBLESHOOTING.md) - Common issues

**Special Topics & Prompts:**

- [CLI Fallback for LLMs](docs/user/CLI_FALLBACK_FOR_LLMS.md) - When MCP isn't available
- [Test Coverage Analysis Prompt](docs/user/prompts/test-coverage-analysis-prompt.md) - Full, risk-ranked analysis of your test suite by logical area
- [AI Assistant Prompts](docs/user/examples/ai-assistant-prompts.md) - Short prompts for explaining and ranking coverage gaps
- [Prompt Library](docs/user/prompts/README.md) - Long prompts that produce complete coverage reports
- [Migration Guides](docs/user/migrations/README.md)
    - [Migrate to v7](docs/user/migrations/MIGRATING_TO_V7.md)
    - [Migrate to v6](docs/user/migrations/MIGRATING_TO_V6.md)
    - [Migrate to v5](docs/user/migrations/MIGRATING_TO_V5.md)
    - [Migrate to v4](docs/user/migrations/MIGRATING_TO_V4.md)
    - [Migrate to v3](docs/user/migrations/MIGRATING_TO_V3.md)
    - [Migrate to v2](docs/user/migrations/MIGRATING_TO_V2.md)

**Developer Docs:**

- [Developer Docs Overview](docs/dev/README.md) - Entry point for contributors
- [Architecture](docs/dev/ARCHITECTURE.md) - Design and internals
- [Development Guide](docs/dev/DEVELOPMENT.md) - Local dev workflow
- [Documentation Server](docs/dev/DOC_SERVER.md) - Local docs server and publishing
- [Releasing](docs/dev/RELEASING.md) - Release checklist
- [Future Enhancements](docs/dev/FUTURE_ENHANCEMENTS.md) - Planned improvements
- [Architecture Decision Records](docs/dev/arch-decisions/README.md) - Design history

**Project Docs & Examples:**

- [Contributing](CONTRIBUTING.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)
- [Release Notes](RELEASE_NOTES.md)
- [License](LICENSE)
- [MCP Input Examples](examples/mcp-inputs/README.md)
- [Predicate Examples](examples/success_predicates/README.md)

## Development

```sh
# Clone and setup
git clone https://github.com/keithrbennett/cov-loupe.git
cd cov-loupe
bundle install

# Run tests
bundle exec rspec

# Test locally (reads the coverage/coverage.json that the test run above wrote)
bundle exec exe/cov-loupe list

# Or test against another project root that has coverage data (see below)
bundle exec exe/cov-loupe list -R /path/to/other/project

# Build and install (the gem is written to pkg/)
bundle exec rake install
```

cov-loupe's own spec suite is already set up to run SimpleCov. Another project has coverage data only if its test suite runs SimpleCov 1.x and has been run at least once; see [Generate Coverage Data](#generate-coverage-data).

See [docs/dev/DEVELOPMENT.md](docs/dev/DEVELOPMENT.md) for more.

## Contributing

Contributions are welcome! Please open an issue first and wait for explicit approval before submitting a pull request. Then:

1. Fork the repository and create a feature branch
2. Add tests for new functionality
3. Ensure RuboCop and the tests pass (`bundle exec rubocop` and `bundle exec rspec`)
4. Submit a pull request

See the [Contributing Guide](CONTRIBUTING.md) for details.

## License

MIT License - see [LICENSE](LICENSE) file for details.

## Links

- **GitHub:** https://github.com/keithrbennett/cov-loupe
- **RubyGems:** https://rubygems.org/gems/cov-loupe
- **Issues:** https://github.com/keithrbennett/cov-loupe/issues
- **Changelog:** [RELEASE_NOTES.md](RELEASE_NOTES.md)
