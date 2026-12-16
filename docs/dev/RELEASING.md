# Release Process

[Back to main README](../../README.md)

This document provides a checklist for releasing new versions of cov-loupe.

## Automated pre-release check

`bin/pre-release-check` is the canonical preflight script (`bundle exec rake release:check`
runs the same code; use `bundle exec rake "release:check[rerun_ci]"` for `--rerun-ci`).
Run it on `main` after committing **and pushing** the version and release notes: it
requires a clean tree and `HEAD == origin/main`.

The script first checks the local state: clean tree, valid version, no existing release
tag (checked locally before release notes and re-checked after fetching tags from
`origin`), non-empty release notes, and `main` branch in sync with `origin/main`. It then
looks at the newest `test.yml` run for the exact HEAD commit (by `startedAt`, which
a re-run updates, with the run ID breaking ties; a run with an unreadable timestamp
aborts the check):

- If the newest run is still in progress, it watches it.
- If the newest run completed with `success`, it reuses the result.
- Otherwise (no run yet, or the newest completed run failed/cancelled), it starts a new run via `workflow_dispatch` and waits for the result.

Both push and manually dispatched runs count, because the current `test.yml`
workflow runs the same jobs for both events. If that changes, use `--rerun-ci` for
a fresh check.

After the CI check (even when it reused an earlier run), the script re-verifies that
the working tree is still clean, `HEAD` and `origin/main` have not moved, and the
release tag still does not exist; builds `pkg/release/cov-loupe-<VERSION>.gem` once;
and prints the commit SHA it was built from and the gem's SHA256. That gem file is the
authoritative release artifact (kept under `pkg/release/` so `rake build` and `rake
install`, which write to `pkg/`, cannot overwrite it); do not rebuild it after
tagging. Because the gemspec takes its file list from `git ls-files`, the gem already
matches the commit you will tag. A rebuild could only add risk. Tagging, pushing, and
`gem push` remain manual steps.

Use `bin/pre-release-check --rerun-ci` to start a fresh run even when HEAD already
passed. This is useful when CI configuration or external dependencies need a new
check. The script waits up to about five minutes for a dispatched run to appear.

The check requires GitHub CLI (`gh`) installed and authenticated for this repository.
Run `gh auth status` to verify the login, or `gh auth login` to authenticate. The
account or token needs Actions read access to list and watch runs. Starting a new
run, including with `--rerun-ci`, also needs Actions write access. The installed
`gh` must support `gh run list --commit`; check with `gh run list --help`.

## Pre-Release Checklist

Before preparing a release, run `bundle exec rake "release:bump[VERSION]"`, replacing
`VERSION` with the release version (for example, `7.1.0` or `7.1.0.pre.1`). The task:

- validates that the version is well-formed, at least the current `VERSION`, and newer
  than the latest released heading in `RELEASE_NOTES.md`, then updates `lib/cov_loupe/version.rb`
- replaces the `## vX.Y.Z (Unreleased)` heading in `RELEASE_NOTES.md` with `## vVERSION`
  (stripping any leftover `_No entries yet._` placeholder from the section being finalized);
  `bin/pre-release-check` ignores the placeholder under an `(Unreleased)` heading and rejects
  a placeholder-only finalized section; an annotation on the unreleased heading, such as
  `## v7.0.0 (Unreleased) (Breaking)`, is preserved on the new heading (`## v7.0.0 (Breaking)`)
- prints the diff command and the commit, push, and check commands to run next
- for a major release (the major version increased, or the version is a stable `X.0.0`,
  as when finalizing `X.0.0.pre.N`), reminds you of the extra documentation work

It stops if the version is invalid, older than the current `VERSION` (or the current
`VERSION` is itself invalid), or not newer than the latest release heading in
`RELEASE_NOTES.md`; if the `(Unreleased)` heading is missing or duplicated; or if the
release heading already exists. If the finalized section is empty (for example, when
finalizing `X.Y.Z.pre.N` into `X.Y.Z` while the notes still live under
`## vX.Y.Z.pre.N`), `release:bump` prints a warning and `bin/pre-release-check` aborts
until you add or consolidate notes under `## vVERSION`. Subheadings (`###` and deeper,
whatever their text), HTML comments, horizontal rules, and empty list items or code blocks
do not count as notes. `##` lines inside HTML comments or fenced code blocks are not
treated as headings. As in Markdown, a comment that starts partway through a line must
close before the next blank line to count as a comment.

Because of these version checks, `release:bump` cannot prepare a maintenance release older
than the current `VERSION` (for example, `7.0.1` once `main` is at `7.1.0.pre.1`), and
`bin/pre-release-check` releases only from `main`. These scripts do not support that case.

Review the resulting diff and stage the files when ready.

### 1. Documentation Review

- [ ] **Release review prompt** (optional): [`dev/prompts/review/release-review.md`](https://github.com/keithrbennett/cov-loupe/blob/main/dev/prompts/review/release-review.md) is a pre-release review prompt for AI agents

- [ ] **RELEASE_NOTES.md**: Review release notes after running `release:bump`
    - For major releases: Ensure a `### Breaking` section lists every breaking change (see [Major releases](#major-releases))
    - Verify new features and bug fixes are listed

- [ ] **README.md**: Verify examples and feature list are current

- [ ] **Documentation**: Ensure all docs in `docs/` are up to date

### 2. Code Quality

- [ ] **Tests**: All tests passing (`bundle exec rspec`)
    - Verify via git hooks or run manually
    - Check coverage is still excellent (>95%)

- [ ] **Linting**: No Rubocop violations (`bundle exec rubocop`)
    - Verify via git hooks or run manually

- [ ] **Version**: Confirm `lib/cov_loupe/version.rb` has the release version (set by `release:bump`)
    - Stable releases must not have a `.pre.X` suffix

- [ ] **Payload schema**: If a structured payload shape changed incompatibly since the last release, increment `CovLoupe::SCHEMA_VERSION`, copy the current `lib/cov_loupe/schemas/vN/` directory to the new version and edit the new copy, update the pinned value in `spec/cov_loupe/version_spec.rb`, and document the change in `RELEASE_NOTES.md` and the migration guide
    - Confirm earlier schema directories are unchanged since the last release (for example, `git --no-pager diff <last-tag> -- lib/cov_loupe/schemas/v1/`)

### Major releases

For a new major version N (for example, 8.0.0), also complete these **before** the
commit and push in step 4; neither `release:bump` nor `bin/pre-release-check` verifies them:

- [ ] Create `docs/user/migrations/MIGRATING_TO_V<N>.md` with migration examples for every
  breaking change in `RELEASE_NOTES.md`
- [ ] Add the guide to the lists in `docs/user/migrations/README.md` and `README.md`, and to `docs/user/README.md` (the "v2 through vN" text)
- [ ] Add the guide to the navigation in `mkdocs.yml`
- [ ] Search the docs for stale version references (for example, `rg 'v<N-1>' docs README.md`)

### 3. Cleanup

- [ ] **Untracked files**: Review `git status` for files that should be:
    - Added to `.gitignore` (temp files, local experiments, AI reports)
    - Committed (valuable documentation or examples)
    - Deleted (obsolete files)

- [ ] **Temporary files**: Remove or ignore:
    - `*.txt` files (r.txt, rubocop.txt, todo.txt, etc.)
    - Experimental config files (`.rubocop.yml.new`, etc.)
    - Local notes (CODING_AGENT_NOTES.md, architecture_insights.md, etc.)
    - Work-in-progress directories (screencast/, etc.)

### 4. Build Verification

Set the release version once; later commands in this document use it:

```bash
VERSION=7.1.0   # the version you passed to release:bump
```

- [ ] **Commit and push changes**: Commit the version bump, release notes, and any docs
```bash
git add lib/cov_loupe/version.rb RELEASE_NOTES.md   # plus any docs you changed
git commit -m "Release version $VERSION"
git push origin main
```
    - This must happen before `bin/pre-release-check`, which requires a clean tree
      and `HEAD == origin/main`

- [ ] **Run pre-release check**: Build the release gem with the script
```bash
bin/pre-release-check
```
    - Note the build commit SHA and SHA256 it prints
    - The `pkg/release/cov-loupe-$VERSION.gem` file it produces is the authoritative release
      artifact (kept under `pkg/release/` so `rake build` and `rake install`, which
      write to `pkg/`, cannot overwrite it)

- [ ] **Test installation**: Smoke-test the exact file the script produced
```bash
bundle exec rake release:smoke_test
```
    - Installs `pkg/release/cov-loupe-$VERSION.gem` into a temporary gem directory, with
      `GEM_PATH` limited to that directory, and prints the resolved path and SHA256. The
      directory holds only the gem and copies of the installed gems its declared runtime
      dependencies resolve to, so a dependency missing from the gemspec is not found (unless
      a declared dependency also depends on it, or it is a default gem such as `json`, which
      Ruby always provides). Nothing is downloaded, so the dependencies must already be
      installed (`bundle install`).
    - It then runs the installed executable: `--version` (against the version the gem
      declares), `--help`, `--path-for docs-local` (to confirm it runs from the installed gem,
      not this checkout, and that its README is packaged), `totals` against the demo
      project's coverage data the gem ships, and a `help` call to the MCP server (which loads
      the `mcp` dependency). Nothing outside the temporary directory changes.
    - Without an argument it tests `pkg/release/cov-loupe-$VERSION.gem`. To test another file
      (for example, a gem built by `rake build` in `pkg/`):
      `bundle exec rake "release:smoke_test[path/to/cov-loupe-$VERSION.gem]"`.
    - Optionally also try it on a real project. This installs into your default gem
      directory, so uninstall it afterward, or use a scratch `GEM_HOME`, to avoid shadowing
      your development setup:
```bash
gem install "./pkg/release/cov-loupe-$VERSION.gem"
(cd /path/to/test/project && cov-loupe list)
gem uninstall cov-loupe -v "$VERSION"
```

### 5. Git Release

- [ ] **Create tag**: Tag the release at the commit the gem was built from (if you resumed in a new shell, set `VERSION=...` again first, or copy the exact commands printed by `bin/pre-release-check`):
```bash
git tag -a "v$VERSION" -m "Version $VERSION" <build-commit-sha>
```
    - Use the exact SHA printed by `bin/pre-release-check` so the tag cannot
      drift to a different commit if HEAD moves

- [ ] **Push**: Push commits and tags
```bash
git push origin main --follow-tags
```
    - Pushing a final release tag (`vX.Y.Z`, e.g. `v7.0.0`) deploys the documentation; pre-release tags such as `v7.0.0.pre.1` do not. See [Publishing Documentation](DOC_SERVER.md#publishing-documentation).

### 6. Publish Gem

- [ ] **Push the gem built by `bin/pre-release-check`**: Do not build again
    - The gem built in step 4 is the authoritative artifact; do not run
      `gem build` again after tagging
    - Confirm the file hash before pushing:
```bash
shasum -a 256 "pkg/release/cov-loupe-$VERSION.gem"
```
    - `shasum` comes with Perl, so macOS and most Linux systems have it; if yours does
      not, use `sha256sum` with the same path
    - Compare against the SHA256 printed by the script

- [ ] **Push to RubyGems**: Publish the exact file the script built
```bash
gem push "pkg/release/cov-loupe-$VERSION.gem"
```

- [ ] **Verify publication**: Check gem appears on RubyGems.org
    - Visit https://rubygems.org/gems/cov-loupe
    - Verify new version is listed
    - Check that documentation links work

### 7. GitHub Release

- [ ] **Create GitHub release**: Go to https://github.com/keithrbennett/cov-loupe/releases/new
    - Select the tag you just pushed
    - Title: `Version $VERSION`
    - Description: Copy the body of the version's section from `RELEASE_NOTES.md`
      (omitting the `## v<version>` heading, since the title already has the version).
      Before pasting, join each item's hard-wrapped lines into a single line — GitHub
      renders newlines in release descriptions as line breaks — while keeping each list
      item and nested item on its own line (preserving nested indentation) and leaving
      code blocks and tables unchanged. Only rewrap the pasted text, not `RELEASE_NOTES.md`
      itself.
    - Attach the `.gem` file (optional)

### 8. Post-Release

- [ ] **Announcement**: Consider announcing on:
    - Ruby Weekly
    - Reddit (r/ruby)
    - Slack/Discord communities
    - Social media

- [ ] **Update dependencies**: For projects using this gem
    - Update your own projects to use new version
    - Test integration

- [ ] **Start the next version**: Right after publishing a final (non-prerelease) version, bump `VERSION` to the next patch prerelease (for example, `7.0.1` → `7.0.2.pre`) and add a `## v7.0.2 (Unreleased)` heading to `RELEASE_NOTES.md`, so local development builds are distinct from the released gem:
```bash
bundle exec rake release:start_next
git --no-pager diff
git add -u
git commit -m "Start development on 7.0.2.pre"
git push origin main
```
    - If the next release turns out to be a minor (or major) version instead of a patch, simply pass the target version to `release:bump` (or update the `(Unreleased)` heading in `RELEASE_NOTES.md` beforehand).

## Version Numbering

Follow [Semantic Versioning](https://semver.org/):

- **Major (X.0.0)**: Breaking changes
- **Minor (x.Y.0)**: New features, backward compatible
- **Patch (x.y.Z)**: Bug fixes, backward compatible
- **Pre-release (X.Y.Z.pre.N)**: Development versions

## Rollback Procedure

If a critical issue is discovered after release:

1. **Yank the gem** (removes from RubyGems but preserves install history):
```bash
gem yank cov-loupe -v "$VERSION"
```

2. **Fix the issue** in a new patch version

3. **Release the fixed version** following this checklist

4. **Communicate**: Update GitHub release notes and announce the issue + fix

## Notes

- GitHub Actions CI runs tests and Rubocop on every push to `main` and every pull request against `main`
- Local pre-commit hooks run checks before commits (enable with `bin/setup-hooks`)
