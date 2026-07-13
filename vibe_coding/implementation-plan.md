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

## Spec nuances discovered from the real log

These refine the design without changing its schema:

1. **Failed tasks appear as `status: COMPLETED; exit: <non-zero>; error: <msg>`.**
   The parser must map `exit != 0 OR error != "-"` on a COMPLETED
   TaskHandler to `status = "FAILED"` in the tibble. `status: FAILED` in
   the raw log is rarely emitted.
2. **Retry linkage**: A retry emits `Execution is retried (N)` for the
   *failing* task, followed by `Re-submitted process > <process> (<tag>)`
   with a **new** `[hash]` and workDir. Linkage is by matching
   `(process, tag)` where the previous attempt has `exit != 0`.
   The new attempt gets a fresh `task_id` (from its own TaskHandler line).
3. **Params section**: The reference log uses a free-text
   `INFO nextflow.Nextflow - Main parameters:` block with `- key: value`
   lines rather than a `Parameters:` header. Parser supports both.
4. **AWS Batch submission line** contains both `job=<uuid>` and
   `work-dir=<path>` — cheap way to link `aws_batch_job_id` to `hash`.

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

`R/fct_parse_log.R` — pure functions only:

- `parse_timestamp(chr)` — parses `Nov-21 05:34:53.262` → POSIXct
  (assume current year unless a year is in the string; document this).
- `parse_header(lines)` — session UUID, run name, version, command line,
  config files, profile, work-dir, bucket-dir, start_time.
- `parse_params(lines)` — supports both the `Parameters:` header block
  and the `Main parameters:` free-text block seen in the reference log.
- `parse_task_events(lines)` — one pass, emits one row per attempt.
  Recognized patterns (regex only, no NLP):
  - `Submitted process > <process> (<tag>?)` with `[<hash>]` prefix
  - `Re-submitted process > <process> (<tag>?)` with `[<hash>]` prefix
  - `[AWS BATCH] Process \`<...>\` submitted > job=<uuid>; work-dir=<path>`
  - TaskHandler brackets: `SUBMITTED|RUNNING|COMPLETED|FAILED|CACHED|ABORTED`
  - `Execution is retried (<N>)` — signals retry event
  - Post-processing: for COMPLETED rows with `exit != 0` or `error != "-"`,
    remap `status` to `"FAILED"`. Preserve the raw status too if needed.
- `parse_workflow_stats(lines)` — extract single `WorkflowStats[...]` line.
- `parse_nextflow_log(path)` — orchestrates the above, returns
  `list(run_info=tbl, tasks=tbl)`.

**Robustness rules** (from §4.3): never throw; missing → `NA`; strip
ANSI on every string; status inference for `run_info`.

**Verify**: run parser on `example_nextflow.log`, print
`nrow(tasks)`, unique `status`, `sum(!is.na(complete_time))`, and
`run_info$peak_memory`. These become golden values in Phase 3.

**Commit**: "feat(parser): parse_nextflow_log with header/tasks/stats".

---

## Phase 3 — Parser tests + fixtures

Copy `example_nextflow.log` to `tests/testthat/fixtures/` (trim to
representative chunks, keep both a full retry chain and a WorkflowStats
line — ~300 lines).

Derived fixtures (all created by editing the copy):

- `running.log` — header + several submissions, drop all `Task completed`
  and `WorkflowStats` lines. Expected: `status == "running"`, task rows
  exist, no `complete_time`.
- `single_failed.log` — one task with `exit: 137` OOM error, no retry.
  Expected: 1 task row, `status == "FAILED"`, `exit_code == 137`.
- `retry_chain.log` — one failed task followed by
  `Execution is retried (1)` and a `Re-submitted process`. Expected:
  2 rows sharing `(process, tag)`; second has `attempt == 2` and
  `retried_from_task_id == <first task_id>`.

Tests (one file each, per §7):

- `test-parse-header.R`
- `test-parse-tasks.R`
- `test-parse-retry.R`
- `test-parse-stats.R`
- `test-parse-inprogress.R`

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
