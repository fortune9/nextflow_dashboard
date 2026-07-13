# Implementation Plan — Nextflow Dashboard

Companion to `design.md`. Turns the design spec into an ordered, testable
implementation. Each phase ends with a runnable verification.

---

## Assumptions (confirmed with user)

- Scaffold with the `golem` package (`golem::create_golem()`).
- Pure R S3 client — use `paws.storage` (already installed).
- Commit directly on `main`; small, phase-scoped commits.
- OK to `install.packages()` missing deps (only `golem` missing).
- Fixture logs are derived by trimming/editing `example_nextflow.log`.

## Spec nuances discovered from the real logs

These refine the design without changing its schema. Two reference
fixtures are used throughout: `example_nextflow.log` (**AWS**, awsbatch
executor, 1,425 lines, one retry) and `example_nextflow_local.log`
(**LOCAL**, local executor, 635 lines, fully cached run).

1. **Failed tasks appear as `status: COMPLETED; exit: <non-zero>; error: <msg>`.**
   The parser must map `exit != 0 OR error != "-"` on a COMPLETED
   TaskHandler to `status = "FAILED"` in the tibble. `status: FAILED` in
   the raw log is rarely emitted. See design §3.2.1.
2. **Retry linkage**: A retry emits `[hash] NOTE: ... failed --
   Execution is retried (N)` for the *failing* task, followed by
   `[AWS BATCH] ... submitted > job=...` and
   `[new-hash] Re-submitted process > <process> (<tag>)`. Linkage is
   by matching `(process, tag)` where the previous attempt has
   `exit != 0`. The new attempt gets a fresh `task_id` from its own
   TaskHandler line (AWS fixture: 187 → 191).
3. **No pipeline-emitted params block is parsed.** The `Main
   parameters:` / `Parameters:` block is pipeline-specific INFO and
   not guaranteed. The reliable source is the `$>` command line on
   log line 1, tokenised into `cli_args` by
   `parse_command_line()` (design §3.1, §4.2).
4. **AWS Batch submission line** contains both `job=<uuid>` and
   `work-dir=<path>` — cheap way to link `aws_batch_job_id` to the
   task's `full_hash` (basename of workDir).
5. **Success detection is pipeline-specific in v1.** The
   `WorkflowStats[...]` line can carry `failedCount > 0` even when
   the run succeeded (a task that failed once and was retried
   contributes to `failedCount`). Rule 2 of design §3.1.1 therefore
   matches the ANSI-stripped marker line `[.*] Pipeline completed
   successfully` (any pipeline name in brackets). This ships as a v1
   compromise; a pipeline-agnostic replacement is a §10 follow-up.
6. **Timestamps carry no year.** Log lines look like
   `Nov-21 05:34:53.262`. The parser fills the year from
   `file.mtime(path)` and rolls back rows that end up in the future
   (December → January boundary).
7. **`WorkflowStats` split irregularity.** The bracket content uses
   `;\s*` as its separator except for one join `;loadCpus` with no
   space. The split regex must accept `;\s*`.

---

## Phase 0 — Bootstrap package skeleton

Install `golem`, scaffold the package into `nextflow_dashboard/`, then
overwrite/adjust the Golem defaults to match §8 of the design.

**Deliverables**

- `DESCRIPTION`, `NAMESPACE`, `R/app_ui.R`, `R/app_server.R`,
  `R/run_app.R`, `inst/app/www/`.
- `tests/testthat.R` + empty `tests/testthat/` dir.
- Commit: "chore: bootstrap golem package skeleton".

**Verify**

```r
devtools::load_all()  # no errors
```

---

## Phase 1 — ANSI + small utilities (with tests)

`R/utils_ansi.R`: `strip_ansi(x)`.

`tests/testthat/test-strip-ansi.R`: covers `\e[0;35m` and `\e[m` on a
representative completion line.

**Commit**: "feat(utils): strip_ansi helper + tests".

---

## Phase 2 — Log parser (core)

`R/fct_parse_log.R` — pure functions only. Signatures and semantics
follow design §4.

- `parse_timestamp(chr, year = NULL)` — parses `Mmm-dd HH:MM:SS.SSS`
  → POSIXct in local TZ. `year` defaults to `format(file.mtime(path),
  "%Y")`; rows later than `mtime` roll back one year (design §4.1).
  Vectorised.
- `parse_header(lines)` — scans the first ~120 lines, returns a named
  list with `session_uuid`, `run_name`, `nextflow_version`,
  `command_line`, `config_files`, `profile`, `work_dir`, `bucket_dir`,
  `start_time`. All fields nullable; missing → `NA`. (design §3.1.)
- `parse_command_line(cmd)` — tokenises the raw `$>` string into a
  `tibble(name, value, kind)` per the 6 rules in design §4.2:
  quote-aware split; `nextflow` / `subcommand` / `script` as
  positionals; `--foo bar` → param; `-flag [val]` → flag with a
  known-value whitelist (`-profile`, `-c`, `-config`, `-with-report`,
  `-with-trace`, `-with-timeline`, `-with-dag`, `-r`, `-name`,
  `-params-file`, `-work-dir`, `-bucket-dir`, `-N`, `-entry`);
  bare booleans (`-resume`, `-ansi-log`) → `value = TRUE`.
  Never throws; unknown short flags default to bare-boolean.
- `parse_task_events(lines)` — single pass emitting one tibble row
  per attempt. Recognises the **five line families** in design §3.2:
  - **A. Submission INFO** — `[hash] Submitted process > <proc> (<tag>?)`
  - **B. AWS Batch DEBUG** — `[AWS BATCH] Process \`<proc>\` submitted
    > job=<uuid>; work-dir=<path>`
  - **C. TaskHandler blocks** — `TaskHandler[id: N; name: ...;
    status: SUBMITTED|RUNNING|COMPLETED|FAILED|CACHED|ABORTED;
    exit: <N|->; error: <msg|->; workDir: <path>]` (snapshot +
    `Task completed` variants; the parser uses `Task completed`
    for `complete_time` and ignores snapshot timestamps).
  - **D. Cached INFO** — `[hash] Cached process > <proc> (<tag>?)`
  - **E. Retry pair** — `[hash] NOTE: ... Execution is retried (N)`
    followed by `[new-hash] Re-submitted process > <proc> (<tag>?)`
    (and, on AWS, a B line between them).

  Post-processing (design §4.2 `parse_task_events` steps 1–5):
  1. Join B onto matching A/C rows by `full_hash` → populate
     `aws_batch_job_id` (and `work_dir` when C never appeared).
  2. Remap COMPLETED with `exit_code != 0` or non-`NA`
     `error_message` → `FAILED` (design §3.2.1).
  3. Set `attempt` and `retried_from_task_id` via E linkage
     (`(process, tag)` matching, `attempt = prior + 1`).
  4. `duration_sec = as.numeric(difftime(complete_time, submit_time,
     units = "secs"))` when both are non-`NA`.
  5. Derive `executor` from the thread name of the originating A/D/E
     line (`AWSBatch-executor-N` → `awsbatch`, `Task submitter` +
     `LocalTaskHandler` → `local`); fall back to `"unknown"`.
- `parse_workflow_stats(lines)` — extract the single
  `WorkflowStats[...]` bracket into a named list. Split on `;\s*`
  (accepts the missing space before `loadCpus`). Integer-coerce all
  `*Count` / `peak*` except `peakMemory` (kept as chr, e.g. `"856 GB"`).
- `derive_run_status(header, stats, tasks, lines)` — apply the six
  ordered rules of design §3.1.1. Rule 2 matches the ANSI-stripped
  `[.*] Pipeline completed successfully` marker. Returns one of
  `{succeeded, failed, running, unknown}`.
- `parse_nextflow_log(path)` — orchestrates the above, returns
  `list(run_info = tbl, tasks = tbl)`.

**Robustness rules** (design §4.3): never throw; missing → `NA`; strip
ANSI on every string before matching; empty file returns
`run_info` (all `NA`, `status = "unknown"`) + 0-row `tasks` with the
full column schema.

**Verify**: run parser on both reference logs. Print `nrow(tasks)`,
`table(tasks$status)`, `sum(!is.na(tasks$complete_time))`,
`run_info$peak_memory`, `run_info$status`, `run_info$cli_args`.
These become golden values in Phase 3 (per design §3.1 and §3.2).

**Commit**: "feat(parser): parse_nextflow_log with header/tasks/stats".

---

## Phase 3 — Parser tests + fixtures

Copy **both** reference logs to `tests/testthat/fixtures/`:

- `example_nextflow.log` — full AWS Batch reference (1,425 lines,
  keeps the retry chain around l.1347–1379 and the `WorkflowStats`
  line at l.1414). Golden values from design §3.1 / §3.2.
- `example_nextflow_local.log` — full LOCAL reference (635 lines,
  fully cached run + a fresh `WorkflowStats` line at l.625). Golden
  values from design §3.1 / §3.2.

Derived synthetic fixtures (edited copies) — used only where the
two reference logs don't exercise a rule:

- `running.log` — truncate the LOCAL fixture just before
  `WorkflowStats`; drop the `Pipeline completed successfully`
  marker. Expected: `run_info$status == "running"`, `end_time`
  is `NA`, `nrow(tasks) > 0`. Exercises §3.1.1 rule 5.
- `failed_no_marker.log` — take a slice of the AWS fixture that
  contains the FAILED row (task_id 187) but strip the retry lines
  and the `Pipeline completed successfully` marker so the
  `WorkflowStats` line has `failedCount == 1` and rule 2 does not
  fire. Expected: `run_info$status == "failed"`. Exercises rule 4.

Tests (one file per parser helper — mirror design §4.5):

- `test-strip-ansi.R` — the AWS l.1413 completion banner + a bare
  string (idempotent).
- `test-parse-command-line.R` — feed the two `$>` lines from
  design §3.1 verbatim; assert the tabulated `cli_args` rows
  exactly (name, value, kind, order).
- `test-parse-header.R` — on both reference fixtures assert the
  literals in design §3.1: `session_uuid`, `run_name`,
  `nextflow_version`, `profile`, `work_dir`, `bucket_dir`,
  `start_time`. `bucket_dir` is `NA` for LOCAL.
- `test-parse-workflow-stats.R` — on both fixtures assert the full
  named list including `peak_memory` as chr
  (AWS: `"856 GB"`, LOCAL: `"192 GB"`).
- `test-parse-tasks-local.R` — golden counts from design §3.2:
  `nrow(tasks) == 96`, 80 CACHED + 16 COMPLETED, 0 FAILED,
  `sum(!is.na(complete_time)) == 16`, all non-cached rows
  `executor == "local"`, all `aws_batch_job_id` are `NA`.
- `test-parse-tasks-aws.R` — golden counts from design §3.2:
  8 CACHED, 186 COMPLETED, 1 FAILED (task_id 187, exit_code 137,
  OOM error message prefix), one row with `attempt == 2` and
  `retried_from_task_id == 187` (task_id 191,
  `work_dir == "s3://s3-nxf-wdir/2c/bcebade987520f720ace24f6955e94"`),
  every non-cached row has `aws_batch_job_id` populated.
- `test-derive-run-status.R` — AWS fixture → `"succeeded"` via rule 2
  despite `failedCount == 1`; LOCAL fixture → `"succeeded"` via rule 2;
  `failed_no_marker.log` → `"failed"` via rule 4; `running.log`
  → `"running"` via rule 5.
- `test-parse-inprogress.R` — parse `running.log`; expect
  `run_info$status == "running"`, `run_info$end_time` is `NA`,
  and `nrow(tasks) > 0` with no errors thrown.

Assertions are golden values on the parsed tibble (row counts and
selected column values), not string comparisons.

**Verify**

```r
testthat::test_dir("tests/testthat")  # all pass
```

**Commit**: "test(parser): fixtures + golden-value tests".

---

## Phase 4 — S3 source utility

`R/utils_s3.R`:

- `list_aws_profiles()` — reads `~/.aws/credentials` via `ini::read.ini()`.
  Returns `character()` on missing file.
- `parse_s3_uri(uri)` — returns `list(bucket, key)` or errors.
- `download_s3(uri, profile)` — uses `paws.storage::s3(config=...)` with
  `profile` set via `credentials$profile`; downloads to `tempfile()` and
  returns local path. Errors bubble up.

`R/utils_source.R` (small):

- `resolve_source(mode, upload_path, s3_uri, profile)` — dispatch that
  returns a local file path suitable for `parse_nextflow_log()`.

Unit tests for `parse_s3_uri` only (URI parsing has no I/O). Real S3
download is exercised manually.

**Commit**: "feat(s3): pure-R S3 fetch via paws.storage".

---

## Phase 5 — Golem modules (UI)

Small modules, each in its own file (§8):

- `R/mod_source.R` — upload / S3 URI radio, `Load` button.
- `R/mod_refresh.R` — `Refresh now` button, interval slider, auto
  checkbox, `Last updated` label.
- `R/mod_overview.R` — header cards, workflow stats, peak resources,
  concurrent-tasks timeline plot (`ggplotly`). Written so extra plot
  cards can be added later (§5.2, §10).
- `R/mod_tasks.R` — filter panel + DT table + task-detail panel with
  retry history sub-table.

`R/app_ui.R` — `bslib::page_navbar` with tabs `Overview`, `Tasks`,
persistent sidebar hosting the source + refresh modules.

`R/app_server.R` — wires modules; parsed data is a `reactiveVal` shared
across tabs. Auto-refresh via `invalidateLater()` gated by the module's
returned interval + toggle. All parser calls wrapped in `tryCatch` →
modal on error (§6).

**Verify**: `golem::run_dev()` launches the app; loading the reference
log renders both tabs without console errors.

**Commit**: "feat(ui): golem modules + bslib navbar shell".

---

## Phase 6 — Polish + explicit empty states

- Empty-state text on both tabs when no data loaded / `status=="unknown"`.
- Regex validation error surfaces inline in `mod_tasks` filters.
- Hide reserved-for-later columns (they're all `NA` in v1) via a
  helper in `mod_tasks` that drops all-NA columns.
- `README.md` at package root: how to install deps and launch
  (`nextflowDashboard::run_app()`).

**Commit**: "chore: empty states, all-NA column hiding, README".

---

## Out of scope (v1)

Everything in design §9 stays out. Reserved trace columns are declared
in the `tasks` schema and filled with `NA`.

---

## Verification checklist (final)

- `devtools::check()` runs clean (WARNINGs allowed only for missing
  Description defaults; no ERRORs).
- `testthat::test_dir("tests/testthat")` — all pass.
- Manual: launch app, upload `example_nextflow.log`, both tabs render.
