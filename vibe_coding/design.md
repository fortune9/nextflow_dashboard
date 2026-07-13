# Nextflow Dashboard — Design Specification

An R Shiny dashboard for monitoring Nextflow pipeline runs by parsing the
`.nextflow.log` file produced by each run.

---

## 1. Overview

**Purpose.** Give bioinformatics users a single-page view of a Nextflow run —
what was launched, how it is configured, which tasks are running / done /
failed, and where each task's work directory lives — by parsing the run's
`.nextflow.log` file. The app must work for both completed runs (post-mortem
inspection) and in-progress runs (auto-refresh every 5 minutes by default).

**Non-goals for v1.** Explicitly out of scope so implementation stays focused:

- Per-task CPU / memory / disk usage (these fields are **not** present in
  `.nextflow.log`; they live in `trace.txt` and will be added in a later
  version — see §10).
- Parsing `trace.txt`, `timeline.html`, or `report.html`.
- Comparing multiple runs side-by-side, or persisting run history in a
  database.
- Incremental "tail" parsing of a growing log — v1 always re-parses the whole
  file on each refresh.
- Live streaming (WebSocket / tail -f). Refresh is periodic, not event-driven.

---

## 2. Scope & assumptions

- Input is a single `.nextflow.log` file per session. The file may be:
  - uploaded by the user (max 200 MB), **or**
  - referenced by an `s3://` URI (fetched using a named AWS profile from
    `~/.aws/credentials`).
- Runs may be in-progress: the parser must tolerate missing
  `Task completed` lines and a missing `WorkflowStats[...]` summary line.
- Logs may contain ANSI color codes (e.g. `\e[0;35m`) around the completion
  message; these must be stripped before display.
- The reference log used for spec validation is `example_nextflow.log`
  (1,425 lines, single AWS Batch run, Nextflow 25.10.0).
- v1 accepts a full re-parse on each refresh (fine for logs up to ~100 MB).

---

## 3. Data model

The parser exposes two typed tibbles. This is the contract between parser
and UI — modules must not read raw log lines.

### 3.1 `run_info` (one row)

| Field | Type | Source pattern in log |
|---|---|---|
| `session_uuid` | chr | `Session UUID: <uuid>` |
| `run_name` | chr | `Run name: <name>` |
| `nextflow_version` | chr | `N E X T F L O W  ~  version <x.y.z>` |
| `command_line` | chr | `$> nextflow run ...` (first line) |
| `config_files` | list<chr> | `Found config base: ...`, additional `User config:` lines |
| `profile` | chr | `Applying config profile: \`<name>\`` |
| `work_dir` | chr | `Work-dir: <path>` |
| `bucket_dir` | chr, nullable | `Bucket-dir: s3://...` |
| `params` | list<tbl(name, value)> | `- <name>: <value>` block after "Parameters:" |
| `start_time` | POSIXct | timestamp of first log line |
| `end_time` | POSIXct, nullable | timestamp of `WorkflowStats[...]` line (else `NA`) |
| `status` | chr | `succeeded` / `failed` / `running` / `unknown` (inferred, see §4) |
| `succeeded_count` | int | from `WorkflowStats[succeededCount=...]` |
| `failed_count` | int | from `WorkflowStats` |
| `cached_count` | int | from `WorkflowStats` |
| `ignored_count` | int | from `WorkflowStats` |
| `retries_count` | int | from `WorkflowStats` |
| `peak_running` | int | from `WorkflowStats[peakRunning=...]` |
| `peak_cpus` | int | from `WorkflowStats[peakCpus=...]` |
| `peak_memory` | chr | from `WorkflowStats[peakMemory=...]` (kept as-is, e.g. `"856 GB"`) |

### 3.2 `tasks` (one row per **attempt**)

| Field | Type | Source pattern in log |
|---|---|---|
| `task_id` | int | `TaskHandler[id: <N>; ...]` |
| `hash` | chr | `[65/5757e9]` prefix on `Submitted process` lines |
| `full_hash` | chr | tail of the workDir path |
| `process` | chr | e.g. `RNASEQPIPELINE:TRIM_FASTQ:FASTQ_TRIMGALORE` |
| `tag` | chr, nullable | parenthesized suffix, e.g. `FFPE_237N_Takara.001` |
| `status` | chr | `SUBMITTED` / `RUNNING` / `COMPLETED` / `FAILED` / `CACHED` / `ABORTED` — **derived**, see §3.2.1 |
| `exit_code` | int, nullable | from TaskHandler `exit: <N>` |
| `work_dir` | chr | from TaskHandler `workDir: <path>` |
| `submit_time` | POSIXct | timestamp of the `Submitted process` line |
| `complete_time` | POSIXct, nullable | timestamp of the matching `Task completed` line |
| `duration_sec` | num, nullable | `complete_time − submit_time` |
| `error_message` | chr, nullable | text after `error: ` in TaskHandler (`-` becomes `NA`) |
| `attempt` | int, ≥1 | 1 for original, incremented on each retry |
| `retried_from_task_id` | int, nullable | `task_id` of the previous attempt when this row is a retry |
| `aws_batch_job_id` | chr, nullable | from `[AWS BATCH] Process ... submitted > job=<uuid>` |

### 3.2.1 Status derivation

Nextflow does not always write `status: FAILED` in the raw log. In
practice, a failed task appears as a TaskHandler with
`status: COMPLETED; exit: <non-zero>; error: <message>`. The parser
therefore derives `tasks$status` as follows:

- Raw `SUBMITTED` / `RUNNING` / `CACHED` / `ABORTED` are passed through
  unchanged.
- Raw `COMPLETED` is remapped to `FAILED` when `exit_code` is non-zero
  **or** `error_message` is non-`NA` (i.e. the raw log had a message
  other than `-` in the `error:` field). Otherwise it remains
  `COMPLETED`.
- Raw `FAILED` (rare) is passed through.

This means `tasks$status == "FAILED"` is the single source of truth for
"this attempt did not succeed" in the UI and downstream aggregations.

### 3.3 Reserved-for-later columns

The following are documented as part of the `tasks` schema but populated
with `NA` in v1. They will be filled by the future trace-file parser (§10):

`cpus`, `memory_bytes`, `disk_bytes`, `realtime_sec`, `pcpu`, `pmem`,
`rss_bytes`, `vmem_bytes`, `rchar`, `wchar`.

UI must be written to tolerate all-`NA` columns (hide by default; show
when non-`NA` values exist).

---

## 4. Parser specification

All parser code lives in `R/fct_parse_log.R` as **pure functions** returning
tibbles / lists — no Shiny code, no side effects. Every function is
independently unit-testable.

### 4.1 Public API

```
parse_nextflow_log(path) -> list(run_info = tbl, tasks = tbl)
```

`path` may be a local file path or an `s3://` URI; the source layer
downloads S3 objects to a temp file before calling the parser.

### 4.2 Helpers

- `strip_ansi(x)` — remove `\e[...m` escape sequences.
- `parse_header(lines)` — extracts the `run_info` fields visible in the
  first ~120 lines: command line, version, config files, profile, work-dir,
  bucket-dir, session UUID, run name.
- `parse_params(lines)` — parses a `- key: value` block returned as
  `tibble(name, value)`. Two header forms are recognized:
  - `Parameters:` (machine-emitted, when present), **or**
  - `Main parameters:` inside an INFO block (free-text form used by
    the reference log). The parser accepts whichever appears first
    and stops at the first non-matching line.
- `parse_task_events(lines)` — walks the whole file and emits one tibble
  row per attempt. Recognized patterns:
  - **Submission (INFO):** `[<hash>] Submitted process > <process> (<tag>)`
  - **AWS Batch submission (DEBUG):**
    `[AWS BATCH] Process \`<process> (<tag>)\` submitted > job=<uuid>; work-dir=<path>`
  - **TaskHandler bracket blocks** for SUBMITTED / RUNNING / COMPLETED /
    FAILED / CACHED / ABORTED (regex on
    `TaskHandler[id: N; name: ...; status: X; exit: Y; error: ...; workDir: W]`).
    A raw `status: COMPLETED` is remapped to `FAILED` per §3.2.1.
  - **Retry:** `Execution is retried (<N>)` followed by a
    `Re-submitted process > <process> (<tag>)` line with a **new**
    `[hash]` (retries get a fresh workDir and a fresh `task_id`, not
    the original one). Linkage rule for `retried_from_task_id`: for a
    re-submitted row, find the most recent prior attempt sharing the
    same `(process, tag)` whose `exit_code != 0` (or whose
    `error_message` is non-`NA`), and record its `task_id`.
    `attempt` is incremented from that prior row's `attempt`.
  - **AWS Batch submission link:** the `[AWS BATCH] Process \`<...>\`
    submitted > job=<uuid>; work-dir=<path>` line carries both the
    Batch job UUID and the workDir. The parser uses this workDir tail
    (`full_hash`) to attach `aws_batch_job_id` to the matching task
    row.
- `parse_workflow_stats(lines)` — extracts the single `WorkflowStats[...]`
  bracket into a named list.

### 4.3 Robustness rules

- Never throws on truncated or in-progress logs; missing fields become `NA`.
- `run_info$status` is inferred:
  - `succeeded` if `WorkflowStats` present and `failedCount == 0`
  - `failed` if `WorkflowStats` present and `failedCount > 0`
  - `running` if no `WorkflowStats` line found and at least one task was
    submitted
  - `unknown` if no `Session UUID` found (returned with empty `tasks`)
- ANSI codes are stripped from every parsed string.
- Regex over `process`/`tag` in the UI must not crash on invalid patterns
  (see §5.3).

### 4.4 Extension seam

Future function `parse_trace(path)` will return a tibble of the
reserved-for-later columns keyed by `hash` + `attempt`. A merger will
left-join it onto `tasks`. No changes to the v1 public API are required
to add this.

---

## 5. UI specification

Golem package layout (see §8). The app uses `bslib::page_navbar` with the
tabs below plus a persistent sidebar for the input source and refresh
controls.

### 5.1 Source panel (`R/mod_source.R`)

Persistent left sidebar (or top card) with two input modes in a
`radioButtons`:

- **Upload:** `fileInput` accepting `.log` / `.nextflow.log`, max 200 MB.
- **S3 URI:** text input for `s3://bucket/key/.nextflow.log` + a
  `selectInput` populated from named profiles found in
  `~/.aws/credentials` (parsed with `ini` package or manually).

A `Load` action button triggers parsing. Button is disabled while parsing;
a `waiter`/`shinycssloaders` spinner is shown. Errors surface as a modal
(see §6).

### 5.2 Overview tab (`R/mod_overview.R`)

- **Header cards:** run name, session UUID (with copy button), status
  badge (colored by `run_info$status`), start / end / duration.
- **Collapsible sections:**
  - Full command line (monospace block with copy button).
  - Config files list, profile.
  - Parameters table (from `run_info$params`).
- **Workflow stats card:** succeeded / failed / cached / ignored / retries
  counts, plus durations if present.
- **Peak resources card:** `peak_running`, `peak_cpus`, `peak_memory`.
- **Task-status timeline plot:** first chart shipped — concurrent running
  tasks over time (x = timestamp, y = count), colored by status. Rendered
  with `ggplot2` and wrapped in `plotly::ggplotly` for hover.
  - The module is structured so additional plots (memory / CPU / duration
    distributions, per-process breakdowns) can be dropped in later without
    reshaping the tab — see §10.

### 5.3 Tasks tab (`R/mod_tasks.R`)

- **Left filter panel** — all filters are reactive and AND-combined:
  - **Status:** `checkboxGroupInput`, values `SUBMITTED`, `RUNNING`,
    `COMPLETED`, `FAILED`, `CACHED`, `ABORTED`. Multi-select.
  - **Process name:** text input, **regex** match against `process`.
    Invalid regex is caught with `tryCatch` and shown inline as a red
    validation message; the table falls back to unfiltered rather than
    erroring.
  - **Tag:** text input, same regex behavior as Process name.
  - **Exit code:** radio `All` / `0 only` / `non-zero only`.
  - `Reset filters` button.
- **Main table:** `DT::datatable`, server-side rendering,
  columns: `task_id`, `process`, `tag`, `status`, `exit_code`, `attempt`,
  `submit_time`, `duration`, `work_dir` (truncated middle, full value on
  hover). Row selection is single-row.
- **Task-detail panel** (below the table; collapsible):
  - **Core fields:** all columns from §3.2 for the selected row.
  - **Retry history:** table of every attempt sharing the same
    `(process, tag)` — columns `attempt`, `task_id`, `status`,
    `exit_code`, `submit_time`, `complete_time`, `error_message`,
    `work_dir`.

### 5.4 Refresh controls (`R/mod_refresh.R`)

Rendered in the sidebar under the source panel:

- `Refresh now` action button — re-invokes `parse_nextflow_log` on the
  currently loaded source.
- `sliderInput` for interval, in minutes: default `5`, range `0.5–60`;
  a checkbox `Auto-refresh` toggles the timer on/off (off by default for
  uploaded files, on by default for S3 URIs).
- `Last updated: <timestamp>` text, updated after every successful parse.
- Implementation uses `shiny::invalidateLater()` gated by the checkbox and
  the interval.

---

## 6. Error handling

- **Missing / unreadable log** — modal dialog with the underlying error
  message; the app does not crash. Previous state (if any) is preserved.
- **Invalid S3 URI or missing AWS profile** — inline validation message
  on the source panel; `Load` button re-enabled.
- **S3 fetch failure (permissions, network)** — modal with the AWS error
  message and the profile that was used.
- **Empty / tiny log (no `Session UUID`)** — parser returns `run_info`
  with `status = "unknown"` and empty `tasks`; UI shows a friendly
  "no run data detected" empty state on each tab.
- **Invalid regex in Tasks filters** — inline red text under the input;
  table is not filtered by that input until it becomes valid.

---

## 7. Testing

- `tests/testthat/`
  - `test-strip-ansi.R` — escape-sequence removal on representative
    completion lines.
  - `test-parse-header.R` — session UUID, run name, command line, config,
    params extraction on the full example log.
  - `test-parse-tasks.R` — row count, key columns, hash / process / tag
    extraction, exit codes.
  - `test-parse-retry.R` — retry chain: `attempt` numbering and
    `retried_from_task_id` linkage.
  - `test-parse-stats.R` — WorkflowStats parsing, including `peakMemory`
    string handling.
  - `test-parse-inprogress.R` — a truncated log yields
    `status == "running"` and no error.
- **Fixtures** under `tests/testthat/fixtures/`:
  - `example_nextflow.log` — trimmed copy of the reference log.
  - `running.log` — header + several submissions, no completions.
  - `single_failed.log` — one task with `exit: 137` and OOM error.
  - `retry_chain.log` — a task that failed once and was re-submitted.
- Golden-value assertions on parsed tibbles (row counts and key field
  values), not string comparisons.

---

## 8. Project layout

```
nextflow_dashboard/
  DESCRIPTION
  NAMESPACE
  R/
    app_ui.R          # bslib::page_navbar shell
    app_server.R      # top-level server, wires modules together
    fct_parse_log.R   # public parser + helpers (pure R)
    utils_ansi.R      # strip_ansi() and other small utilities
    utils_s3.R        # S3 URI parsing + download using selected profile
    mod_source.R      # upload / S3 source panel
    mod_refresh.R     # refresh button + interval slider
    mod_overview.R    # Overview tab
    mod_tasks.R       # Tasks tab (filters + table + detail panel)
  inst/
    app/www/          # static assets (CSS)
  tests/testthat/
    fixtures/
    test-*.R
  vibe_coding/
    design.md         # this document
```

---

## 9. Out of scope for v1 (explicit)

- Parsing `trace.txt`, `timeline.html`, `report.html`.
- Per-task CPU / memory / disk usage — reserved columns exist in the
  schema but are always `NA`; UI hides all-`NA` columns.
- Multi-run comparison / run history database.
- Incremental / tail-follow log parsing.
- Streaming updates (WebSocket, tail -f). Refresh is periodic re-parse.
- Authentication / multi-user access control on the Shiny app itself.

---

## 10. Future extensions (documented seams)

- **Trace-file support.** Add `parse_trace(path)` returning the reserved
  columns keyed by `hash` + `attempt`. Left-join onto `tasks` in the app
  server. The `tasks` schema is already stable, so no UI refactor is
  required beyond un-hiding columns that now have values.
- **Overview resource plots.** Once trace data is available, add
  submodules under `R/mod_overview_*.R` (e.g. memory distribution, CPU
  utilization, runtime histogram) that consume the same `tasks` tibble.
  The Overview tab is structured to accept additional plot cards without
  reshaping the layout.
- **Incremental parsing.** Track a byte offset per source, parse only new
  bytes on refresh, merge into the existing task table. Deferred until
  observed performance requires it.
- **Multi-run selector / persistence.** Add a lightweight store (SQLite
  or on-disk RDS) keyed by `session_uuid` and a run picker on the
  sidebar.
- **S3 background polling** for live-run monitoring without keeping the
  browser tab open.
