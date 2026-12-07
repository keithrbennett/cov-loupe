# Coverage Data Quality

[Back to main README](../../../README.md)

This document describes how cov-loupe ensures the accuracy and reliability of coverage data through staleness detection.

## Coverage Staleness Detection

### Status

Accepted

### Context

Coverage data can become outdated when source files are modified after tests run. This creates misleading results:

- Coverage percentages appear lower/higher than reality
- Line numbers in coverage reports don't match the current source
- AI agents and users may make decisions based on stale data

We needed a staleness detection system that could:

1. Detect when source files have been modified since coverage was collected
2. Detect when source files have different line counts than coverage data
3. Handle edge cases (deleted files)
4. Support both file-level and project-level checks
5. Allow users to control whether staleness is reported or causes errors

#### Alternative Approaches Considered

1. **No staleness checking**: Simple, but leads to confusing/incorrect reports
2. **Single timestamp check**: Fast, but misses line count mismatches (files edited and reverted)
3. **Content hashing**: Accurate, but expensive for large projects
4. **Multi-type detection with modes**: More complex, but provides accurate detection with user control

### Decision

We implemented a **staleness detection system** with configurable error modes that can identify four distinct staleness conditions (plus `ok` for fresh files).

#### Staleness Statuses

The `StalenessChecker` class (defined in `lib/cov_loupe/staleness/staleness_checker.rb`) detects four distinct types of staleness and reports `ok` otherwise:

1. **`unreadable`**: The source file could not be read, or its staleness check failed
    - Returned by `file_staleness_status` on permission or I/O errors, and by `CoverageModel#staleness_for` and the file queries' `stale` field when an exception is raised during the staleness check
    - Example: File permission errors or other unexpected issues in the check. Lookup failures (no coverage entry, several matching entries, a malformed entry) are not staleness: they raise `CoverageDataError` subclasses
    - An exception raised during the staleness check is logged (a read error is not), and execution continues with an "unreadable" status instead of crashing

2. **`deleted`**: The source file exists in coverage but has been deleted from disk
    - Returned by `file_staleness_status` when `File.file?(file_abs)` returns false
    - Example: File was deleted after tests ran

3. **`newer`**: The source file's mtime is newer than coverage timestamp
    - Detected by comparing `File.mtime(file_abs)` with coverage timestamp
    - Example: File was edited after tests ran

4. **`length_mismatch`**: The source file line count doesn't match the coverage lines array length
    - Detected by comparing the source's logical line count (counted from raw bytes via `File.binread(path)`, matching SimpleCov 1.x's `coverage.json` line arrays including files without a trailing newline) with `coverage_lines.length`
    - Example: Lines were added/removed without changing mtime (rare but possible with version control)

5. **`ok`**: The file is not stale
    - Returned when none of the above staleness conditions apply
    - Indicates the coverage data is current and accurate

#### Implementation Details

The core algorithm lives in `CovLoupe::StalenessChecker#compute_file_staleness_details`:

```ruby
def compute_file_staleness_details(file_abs, coverage_lines)
  coverage_ts = coverage_timestamp

  exists, file_mtime, read_error = safe_file_state(file_abs)

  cov_len = coverage_lines.respond_to?(:length) ? coverage_lines.length : 0
  src_len = (exists && !read_error) ? safe_count_lines(file_abs) : 0

  # safe_count_lines returns :read_error on I/O failure rather than raising
  read_error ||= src_len == :read_error
  src_len = 0 if read_error

  # Don't check for mismatch if we couldn't read the file
  len_mismatch = read_error ? false : length_mismatch?(cov_len, src_len)
  newer = check_file_newer_than_coverage(file_mtime, coverage_ts, len_mismatch, read_error)

  {
    exists: exists,
    file_mtime: file_mtime,
    coverage_timestamp: coverage_ts,
    cov_len: cov_len,
    src_len: src_len,
    newer: newer,
    len_mismatch: len_mismatch,
    read_error: read_error  # reported as "unreadable"
  }
end
```

#### Staleness Modes

The checker supports two modes, configured when instantiating `StalenessChecker`:

- **`:off`** (default): Staleness is detected but only reported in responses, never raises errors
- **`:error`**: Staleness raises `CoverageDataStaleError` or `CoverageDataProjectStaleError`

This allows:

- Interactive tools to show warnings without crashing
- CI systems to fail builds on stale coverage
- AI agents to decide how to handle staleness based on their goals

#### File-Level vs Project-Level Checks

**File-level** (`check_file!` and `file_staleness_status`):

- Checks a single file's staleness
- `file_staleness_status` returns one of the staleness status strings ("ok", "deleted", "newer", "length_mismatch", "unreadable") and never raises
- `check_file!` returns nil, or in `:error` mode raises `CoverageDataStaleError` (or `FileError` for an unreadable file)
- Used by single-file tools (summary, raw, detailed, uncovered)

**Project-level** (`check_project_with_lines!`):

- Checks the files in the coverage data (only those matching the file globs, when set), plus, when file globs are set, whether matching files are in the coverage data
- Detects:
    - Files newer than coverage timestamp
    - Files deleted since coverage was collected
    - Files matching the file globs that are not in coverage data (such as newly added files)
    - Files whose line count differs from their coverage data, and files that cannot be read
- Returns a hash of the problem file lists (`newer_files`, `not_in_coverage_files`, `deleted_files`, `length_mismatch_files`, `unreadable_files`), per-file `file_statuses`, and `timestamp_status`
- In `:error` mode, raises `CoverageDataProjectStaleError` with those lists instead
- `CoverageModel` uses `check_project_with_lines!` in `list` and `project_totals` (behind the `project_coverage` and `project_coverage_totals` MCP tools), passing coverage line arrays so length mismatches and unreadable files are also reported

**Totals behavior**:

- `project_totals` excludes any stale files ("deleted", "newer", "length_mismatch", "unreadable") from aggregate counts.
- Totals always include `with_coverage` and `without_coverage` breakdowns, so callers can reconcile what was omitted.
- The `without_coverage` payload includes counts for two categories:
    - `not_in_coverage`: Files matching the file globs that have no coverage data in the coverage file; `null` when no file globs are set, since there is then no list of files to check (a `0` would claim a check that did not happen)
    - `skipped`: Files that were skipped during list processing due to coverage data errors (e.g., malformed entries)
- There is no `unreadable` category in `without_coverage`. Only files in the coverage data are read (to check staleness), so an unreadable file is counted under `with_coverage` as stale, or as `skipped` if its coverage data is invalid. Files matching the file globs that have no coverage entry are never read, only listed, so they count as `not_in_coverage` whether readable or not.

#### File Globs Feature

`StalenessChecker` takes a `file_globs:` constructor keyword; the project-level checks use it to detect newly added files:

```ruby
# Detects if lib/**/*.rb files exist that have no coverage data
checker = StalenessChecker.new(root: root, coverage_file: path, file_globs: ['lib/**/*.rb'])
checker.check_project_with_lines!(coverage_lines_by_path, coverage_files: coverage_lines_by_path.keys)
```

This helps teams ensure new files are included in test runs.

#### Coverage Path Consistency (SimpleCov)

SimpleCov can emit mixed path forms for the same file when results are merged across suites or
environments (for example, absolute vs relative paths, or different roots). This is a SimpleCov
data consistency risk, not a cov-loupe behavior. When multiple keys normalize to the same absolute
path, cov-loupe raises `CoverageDataError` instead of letting one entry silently override another
(see `CoverageRepository#normalize_paths`).

**Guidance:** Keep `SimpleCov.root` consistent across all suites and avoid manual path rewriting
before merging results.

### Consequences

#### Positive

1. **Accurate detection**: Four types catch different staleness scenarios
2. **User control**: Modes allow errors or warnings based on use case
3. **Detailed information**: Staleness errors include specific file lists and timestamps
4. **Project awareness**: Can detect newly added files that lack coverage
5. **Conservative totals**: Aggregate totals only include fresh coverage data

#### Negative

1. **Complexity**: Four staleness types are harder to understand than a single timestamp check
2. **Performance**: Line counting and mtime checks for every file add overhead
3. **Ambiguity**: When multiple staleness types apply, prioritization logic (length > timestamp) may surprise users

#### Trade-offs

- **Versus timestamp-only**: More accurate but slower and more complex
- **Versus content hashing**: Fast enough for most projects, but can't detect "edit then revert" scenarios
- **Versus no checking**: Essential for reliable coverage reporting, worth the complexity

#### Edge Cases Handled

1. **Deleted files**: Appear as "deleted" type staleness
2. **Empty files**: `cov_len.positive?` guard prevents false positives
3. **No coverage timestamp**: Defaults to 0, effectively disabling timestamp checks

### References

- Implementation: `lib/cov_loupe/staleness/staleness_checker.rb` (`StalenessChecker` class)
- File-level checking: `StalenessChecker#check_file!` and `#file_staleness_status`
- Project-level checking: `StalenessChecker#check_project_with_lines!`
- Staleness detail computation: `StalenessChecker#compute_file_staleness_details`
- Error types: `lib/cov_loupe/errors/errors.rb` (`CoverageDataStaleError`, `CoverageDataProjectStaleError`)
- Usage in tools: `lib/cov_loupe/tools/project_coverage_tool.rb`, `lib/cov_loupe/model/model.rb`
