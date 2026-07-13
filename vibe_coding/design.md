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

### 3.0 Reference logs used for examples

Two real logs from Nextflow 25.10.0 are referenced throughout this
section. Testthat expectations should key off values below.

- **AWS Batch run** — `example_nextflow.log` (1,425 lines, executor
  `awsbatch`, S3 work-dir + bucket-dir, one retry, ends succeeded).
- **Local run** — `example_nextflow_local.log` (635 lines, executor
  `local`, on-disk work-dir, no bucket-dir, no retries, ends succeeded).

### 3.1 `run_info` (one row)

| Field | Type | Source pattern in log |
|---|---|---|
| `session_uuid` | chr | `Session UUID: <uuid>` |
| `run_name` | chr | `Run name: <name>` |
| `nextflow_version` | chr | `N E X T F L O W  ~  version <x.y.z>` |
| `command_line` | chr | `$> nextflow run ...` (raw, from first log line) |
| `cli_args` | tbl(name, value, kind) | parsed from `command_line`; `kind ∈ {positional, flag, param}` |
| `config_files` | list<chr> | `Found config base: <path>` plus any `User config: <path>` lines |
| `profile` | chr, nullable | `Applying config profile: \`<name>\`` |
| `work_dir` | chr | `Work-dir: <path>` |
| `bucket_dir` | chr, nullable | `Bucket-dir: <uri>` |
| `start_time` | POSIXct | timestamp of first log line |
| `end_time` | POSIXct, nullable | timestamp of `WorkflowStats[...]` line (else `NA`) |
| `status` | chr | `succeeded` / `failed` / `running` / `unknown` (derived, see §3.1.1) |
| `succeeded_count` | int, nullable | from `WorkflowStats[succeededCount=...]` |
| `failed_count` | int, nullable | from `WorkflowStats` |
| `cached_count` | int, nullable | from `WorkflowStats` |
| `ignored_count` | int, nullable | from `WorkflowStats` |
| `retries_count` | int, nullable | from `WorkflowStats` |
| `peak_running` | int, nullable | from `WorkflowStats[peakRunning=...]` |
| `peak_cpus` | int, nullable | from `WorkflowStats[peakCpus=...]` |
| `peak_memory` | chr, nullable | from `WorkflowStats[peakMemory=...]` (kept as-is, e.g. `"856 GB"`) |

**Note.** A pipeline-emitted `Parameters:` / `Main parameters:` block is
**not** parsed. Those lines are pipeline-specific INFO output and are not
guaranteed to appear. The reliable source for what the user actually
invoked is the `$>` command line on log line 1, which the parser
tokenises into `cli_args` (see §4.2).

#### Worked examples — field by field

The two example log filenames are abbreviated below as **`AWS`** for
`example_nextflow.log` and **`LOCAL`** for `example_nextflow_local.log`.
Line numbers refer to those files verbatim; regexes assume the line has
already been split at `<logger> - ` (i.e. we match against the message
tail).

**`session_uuid`** — pattern `Session UUID: ([0-9a-f-]{36})`
- `AWS` l.27:   `Session UUID: 83f6bd40-8e1c-462a-ba8c-e9a6901e4e0a`
- `LOCAL` l.19: `Session UUID: 6c80e61d-cf78-470d-a991-481597b6fbad`

**`run_name`** — pattern `Run name: (\S+)`
- `AWS` l.28:   `Run name: boring_mcclintock`
- `LOCAL` l.20: `Run name: maniac_celsius`

**`nextflow_version`** — pattern `N E X T F L O W\s+~\s+version\s+(\S+)`
- `AWS` l.2 and `LOCAL` l.2: `N E X T F L O W  ~  version 25.10.0`
- Expected value for both fixtures: `"25.10.0"`.

**`command_line`** — always log line 1, keeping everything after `$> `.
- `AWS` l.1:
  ```
  $> nextflow run /home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf --genome hg38 --samplesheet 's3://.../fastq_list_clean.csv' --outdir 's3://.../20251113_NB204449_FFPE-CS_SmartSeq' -profile batch --libtype SMARTseq_Pico_UMI -resume
  ```
- `LOCAL` l.1:
  ```
  $> nextflow run /home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf -profile test,docker -resume --outdir test_combine_star_results
  ```

**`cli_args`** — tokenised from `command_line`; see §4.2 for the
tokeniser rules. Expected rows for the two fixtures:

`AWS`:

| name | value | kind |
|---|---|---|
| `nextflow` | `NA` | positional |
| `subcommand` | `run` | positional |
| `script` | `/home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf` | positional |
| `genome` | `hg38` | param |
| `samplesheet` | `s3://.../fastq_list_clean.csv` | param |
| `outdir` | `s3://.../20251113_NB204449_FFPE-CS_SmartSeq` | param |
| `profile` | `batch` | flag |
| `libtype` | `SMARTseq_Pico_UMI` | param |
| `resume` | `TRUE` | flag |

`LOCAL`:

| name | value | kind |
|---|---|---|
| `nextflow` | `NA` | positional |
| `subcommand` | `run` | positional |
| `script` | `/home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf` | positional |
| `profile` | `test,docker` | flag |
| `resume` | `TRUE` | flag |
| `outdir` | `test_combine_star_results` | param |

**`config_files`** — union of `Found config base: (\S+)` and any
`User config: (\S+)` lines. Order preserved. Neither example log
contains a `User config:` line, so the resulting list has length 1 in
both fixtures.
- `AWS` l.3:   `Found config base: /home/ubuntu/work/gitlab/rna_ngs_pipeline/nextflow.config`
- `LOCAL` l.3: `Found config base: /home/ubuntu/work/gitlab/rna_ngs_pipeline/nextflow.config`

**`profile`** — pattern `Applying config profile: \x60([^\x60]+)\x60`
(the delimiters are backticks). Nullable — a run without `-profile`
would produce no such line and `NA`.
- `AWS` l.5:   `` Applying config profile: `batch` `` → `"batch"`
- `LOCAL` l.5: `` Applying config profile: `test,docker` `` → `"test,docker"`

**`work_dir`** — pattern `Work-dir: (.+?) \[[^\]]+\]$` (drops the
trailing `[filesystem-type]` annotation).
- `AWS` l.40:   `Work-dir: /opt/local_folder/nf-tmp [nfs]` → `/opt/local_folder/nf-tmp`
- `LOCAL` l.32: `Work-dir: /home/ubuntu/work/temp/test_rna_pipeline/nf_work_test [ext2/ext3]` → `/home/ubuntu/work/temp/test_rna_pipeline/nf_work_test`

**`bucket_dir`** — pattern `Bucket-dir: (\S+)`. Only emitted when a
cloud object-store work root is configured; `NA` otherwise.
- `AWS` l.43: `Bucket-dir: s3://s3-nxf-wdir` → `"s3://s3-nxf-wdir"`
- `LOCAL`: no such line → `NA`

**`start_time`** — timestamp of log line 1 (see §4.1 on the missing-year
convention). Parsed via `strptime(..., "%b-%d %H:%M:%OS")`.
- `AWS` l.1:   `Nov-21 05:34:53.262` → `POSIXct` at that instant
- `LOCAL` l.1: `Dec-09 18:45:03.550`

**`end_time`** — timestamp of the `Workflow completed > WorkflowStats[...]`
line, or `NA` if that line is not present (in-progress or aborted run).
- `AWS` l.1414:   `Nov-21 07:37:42.803`
- `LOCAL` l.625:  `Dec-09 18:45:19.208`

**`succeeded_count` / `failed_count` / `cached_count` / `ignored_count`
/ `retries_count` / `peak_running` / `peak_cpus` / `peak_memory`** —
all from a single line matching `WorkflowStats\[(.*)\]`; content split
on `;` then each `(\w+)=([^;]+)` pair. All numeric fields coerced with
`as.integer`; `peak_memory` kept as a chr (units retained).

- `AWS` l.1414 raw content:
  ```
  WorkflowStats[succeededCount=186; failedCount=1; ignoredCount=0; cachedCount=8; pendingCount=0; submittedCount=0; runningCount=0; retriesCount=1; abortedCount=0; succeedDuration=2d 19h 20m 44s; failedDuration=40m 6s; cachedDuration=3h 1m 57s;loadCpus=0; loadMemory=0; peakRunning=24; peakCpus=218; peakMemory=856 GB; ]
  ```
  Expected values:
  `succeeded_count=186L, failed_count=1L, cached_count=8L,
  ignored_count=0L, retries_count=1L, peak_running=24L,
  peak_cpus=218L, peak_memory="856 GB"`.

- `LOCAL` l.625 raw content:
  ```
  WorkflowStats[succeededCount=16; failedCount=0; ignoredCount=0; cachedCount=80; pendingCount=0; submittedCount=0; runningCount=0; retriesCount=0; abortedCount=0; succeedDuration=32.8s; failedDuration=0ms; cachedDuration=4h 3m 52s;loadCpus=0; loadMemory=0; peakRunning=16; peakCpus=32; peakMemory=192 GB; ]
  ```
  Expected values:
  `succeeded_count=16L, failed_count=0L, cached_count=80L,
  ignored_count=0L, retries_count=0L, peak_running=16L,
  peak_cpus=32L, peak_memory="192 GB"`.

Note the leading-space irregularity `;loadCpus` (no space after `;`)
in both logs — the split regex must accept `;\s*`.

#### 3.1.1 Status derivation

Nextflow can report `WorkflowStats[failedCount>0]` even when the run
ended successfully, because a failed task that was retried and later
succeeded still counts as one failed attempt. The parser therefore
does **not** derive `status` from `failedCount` alone.

Rules (evaluated in order):

1. If **no** `Session UUID` line is present → `status = "unknown"`.
2. If a `[.*] Pipeline completed successfully` marker
   line is present (matched **after ANSI stripping**, so
   `\x1b[0;35m[RNA NGS pipeline]\x1b[0;32m Pipeline completed
   successfully\x1b[0m` from `AWS` l.1413 collapses to the plain
   text) → `status = "succeeded"`.
3. Else if `WorkflowStats[...]` is present and `failedCount == 0`
   → `status = "succeeded"`.
4. Else if `WorkflowStats[...]` is present and `failedCount > 0`
   → `status = "failed"`.
5. Else if at least one `Submitted process` line is present
   → `status = "running"`.
6. Otherwise → `status = "unknown"`.

Expected `status` for the two reference logs: both `"succeeded"`
(rule 2 fires for both; note the AWS log would incorrectly be
`"failed"` under rule 3–4 alone, which is why rule 2 exists).

### 3.2 `tasks` (one row per **attempt**)

| Field | Type | Source pattern in log |
|---|---|---|
| `task_id` | int, nullable | `TaskHandler[id: <N>; ...]` (missing for CACHED rows) |
| `hash` | chr | `[<xx>/<yyyyyy>]` prefix on `Submitted` / `Re-submitted` / `Cached process` lines |
| `full_hash` | chr | basename of the workDir path |
| `process` | chr | fully-qualified process name, e.g. `RNASEQPIPELINE:TRIM_FASTQ:FASTQ_TRIMGALORE` |
| `tag` | chr, nullable | parenthesized suffix, e.g. `FFPE_237N_Takara.001` |
| `status` | chr | `SUBMITTED` / `RUNNING` / `COMPLETED` / `FAILED` / `CACHED` / `ABORTED` — **derived**, see §3.2.1 |
| `exit_code` | int, nullable | from TaskHandler `exit: <N>` (`-` → `NA`) |
| `work_dir` | chr | from TaskHandler `workDir: <path>` |
| `submit_time` | POSIXct, nullable | timestamp of the `Submitted` / `Re-submitted` / `Cached process` line |
| `complete_time` | POSIXct, nullable | timestamp of the matching `Task completed` line |
| `duration_sec` | num, nullable | `complete_time − submit_time` |
| `error_message` | chr, nullable | text after `error: ` in TaskHandler (`-` → `NA`) |
| `attempt` | int, ≥1 | 1 for original, incremented on each retry |
| `retried_from_task_id` | int, nullable | `task_id` of the previous attempt when this row is a retry |
| `aws_batch_job_id` | chr, nullable | from `[AWS BATCH] Process ... submitted > job=<uuid>` |
| `executor` | chr | `awsbatch` / `local` / `slurm` / ... (derived, see below) |

`executor` is derived per row from the thread/logger of the
submission line: `AWSBatch-executor-N` → `awsbatch`, `Task submitter`
+ `LocalTaskHandler` → `local`. Cached rows inherit the header-level
executor. The reference logs are pure `awsbatch` (AWS) and pure
`local` (LOCAL); mixed executors are supported but not exercised by
these fixtures.

#### Source line types

The parser recognises **five** line families, all keyed to a task by
`full_hash` (basename of `workDir`, always identical to expanding the
`[hash]` prefix). The `hash` prefix is the first 8 chars split
`xx/yyyyyy`; the `full_hash` is the full 30-char directory name.

**A. Submission INFO** (both logs) — timestamp + hash + process + tag.
Emitted the moment the task is dispatched.
- `AWS` l.342:
  ```
  Nov-21 05:35:05.629 [AWSBatch-executor-2] INFO  nextflow.Session - [65/5757e9] Submitted process > RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (QiagenSwab_2474_SmartSeq.001)
  ```
- `LOCAL`: submission INFO messages appear the same way but with the
  local executor thread (see below). No such row is shown in the LOCAL
  fixture because that run is fully cached; the SUBMITTED family is
  represented instead by CACHED (family D) rows.
- Regex: `\[([0-9a-f]{2}/[0-9a-f]{6})\] Submitted process > ([\w:]+)(?: \(([^)]+)\))?`
- Fields yielded: `hash`, `process`, `tag`, `submit_time`, and the
  `executor` inferred from the thread name.

**B. AWS Batch submission DEBUG** (AWS only) — carries the Batch job
UUID and the S3 workDir.
- `AWS` l.341:
  ```
  Nov-21 05:35:05.628 [AWSBatch-executor-2] DEBUG n.c.aws.batch.AwsBatchTaskHandler - [AWS BATCH] Process `RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (QiagenSwab_2474_SmartSeq.001)` submitted > job=80d36263-1528-451c-8e0e-09b81c535d6f; work-dir=s3://s3-nxf-wdir/65/5757e93e72ab8b1b1c3777922c6865
  ```
- Regex: ``\[AWS BATCH\] Process \x60([\w:]+)(?: \(([^)]+)\))?\x60 submitted > job=([0-9a-f-]+); work-dir=(\S+)``
- Fields yielded: `aws_batch_job_id`, `work_dir`, and `full_hash`
  (basename of `work_dir`). `LOCAL` has no B lines.

**C. TaskHandler blocks** (both logs) — the canonical status carrier.
Two variants:
  1. **Snapshot** (following `!! executor ... tasks to be completed:`).
     These are continuation lines with **no leading timestamp**, so the
     parser must remember the timestamp of the surrounding block header
     (or, more simply, ignore snapshot lines for `submit_time` and only
     use them to observe intermediate `RUNNING` status).
  2. **`Task completed`** — timestamped, the terminal transition.
- `AWS` l.390 (snapshot):
  ```
  ~> TaskHandler[id: 13; name: RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (QiagenSwab_2474_SmartSeq.001); status: SUBMITTED; exit: -; error: -; workDir: s3://s3-nxf-wdir/65/5757e93e72ab8b1b1c3777922c6865]
  ```
- `AWS` l.413 (`Task completed`, exit 0):
  ```
  Nov-21 05:48:12.783 [Task monitor] DEBUG n.processor.TaskPollingMonitor - Task completed > TaskHandler[id: 32; name: RNASEQPIPELINE:TRIM_FASTQ:FASTQ_EXTRACTUMI (QiagenSwab_2473_SmartSeq.003); status: COMPLETED; exit: 0; error: -; workDir: s3://s3-nxf-wdir/24/9ff4a1fb7a0cd48e53d16206c6e1d6]
  ```
- `AWS` l.1347 (`Task completed`, exit 137, error message):
  ```
  Nov-21 07:10:23.328 [Task monitor] DEBUG n.processor.TaskPollingMonitor - Task completed > TaskHandler[id: 187; name: RNASEQPIPELINE:align_consensus:align_reads (FFPE_237N_Takara.001); status: COMPLETED; exit: 137; error: nextflow.exception.ProcessException: Essential container in task exited - OutOfMemoryError: Container killed due to memory usage; workDir: s3://s3-nxf-wdir/4a/93648930a4b9e9b7f9263ccc7eaa5f]
  ```
- `LOCAL` l.602 (`Task completed`, local workDir):
  ```
  Dec-09 18:45:17.362 [Task monitor] DEBUG n.processor.TaskPollingMonitor - Task completed > TaskHandler[id: 89; name: RNASEQPIPELINE:align_consensus:combine_chunk_star:combine_chimeric_junctions (test2_rep2); status: COMPLETED; exit: 0; error: -; workDir: /home/ubuntu/work/temp/test_rna_pipeline/nf_work_test/75/10ffedda6e214679af8dbf3a9dc8a5]
  ```
- Regex: ``TaskHandler\[id: (\d+); name: ([\w:]+)(?: \(([^)]+)\))?; status: (\w+); exit: (\S+); error: (.+?); workDir: (\S+)\]``
  - The `error:` capture is greedy up to `; workDir:` — must be
    non-greedy, and the `error:` message itself may contain `; ` (see
    the OOM example above, which contains `- OutOfMemoryError:` — no
    semicolon, so we're safe, but the regex is written non-greedy for
    defence).
- Fields yielded: `task_id`, `status` (raw), `exit_code`,
  `error_message`, `work_dir`, `full_hash`.

**D. Cached INFO** (both logs) — cache hits, one line only.
- `AWS` l.330:
  ```
  Nov-21 05:35:04.913 [Actor Thread 27] INFO  nextflow.processor.TaskProcessor - [d3/97d8d0] Cached process > RNASEQPIPELINE:TRIM_FASTQ:SPLIT_FASTQ:FASTQ_SPLIT (Takara_Normal-Colon-Pooled_SmartSeq)
  ```
- `LOCAL` l.361:
  ```
  Dec-09 18:45:13.208 [Actor Thread 27] INFO  nextflow.processor.TaskProcessor - [f5/b1646b] Cached process > RNASEQPIPELINE:TRIM_FASTQ:SPLIT_FASTQ:FASTQ_SPLIT (test1_rep1)
  ```
- Regex: `\[([0-9a-f]{2}/[0-9a-f]{6})\] Cached process > ([\w:]+)(?: \(([^)]+)\))?`
- Fields yielded: `hash`, `process`, `tag`, `submit_time` = the line's
  timestamp; `status = "CACHED"`; `task_id`, `work_dir`,
  `exit_code`, `error_message`, `complete_time` all `NA`.

**E. Retry pair** (AWS only; the LOCAL fixture has no retries) — three
consecutive lines that together describe one retry event.
- `AWS` ll.1351–1353:
  ```
  Nov-21 07:10:23.388 [TaskFinalizer-1] INFO  nextflow.processor.TaskProcessor - [4a/936489] NOTE: Process `RNASEQPIPELINE:align_consensus:align_reads (FFPE_237N_Takara.001)` failed -- Execution is retried (1)
  Nov-21 07:10:23.582 [AWSBatch-executor-755] DEBUG n.c.aws.batch.AwsBatchTaskHandler - [AWS BATCH] Process `RNASEQPIPELINE:align_consensus:align_reads (FFPE_237N_Takara.001)` submitted > job=a7140bd7-9942-4295-808b-04a45f1490c1; work-dir=s3://s3-nxf-wdir/2c/bcebade987520f720ace24f6955e94
  Nov-21 07:10:23.582 [AWSBatch-executor-755] INFO  nextflow.Session - [2c/bcebad] Re-submitted process > RNASEQPIPELINE:align_consensus:align_reads (FFPE_237N_Takara.001)
  ```
- Regex `NOTE`: `\[([0-9a-f]{2}/[0-9a-f]{6})\] NOTE:.*failed -- Execution is retried \((\d+)\)`
  — the captured `\d+` is the retry number, and the hash points to the
  **prior** attempt's `full_hash`.
- Regex `Re-submitted`: `\[([0-9a-f]{2}/[0-9a-f]{6})\] Re-submitted process > ([\w:]+)(?: \(([^)]+)\))?`
  — the hash points to the **new** attempt's `full_hash`.
- Linkage rule for the new row: `retried_from_task_id` = `task_id` of
  the most recent prior row with the same `(process, tag)`;
  `attempt` = prior row's `attempt` + 1. The retry row gets a fresh
  `task_id` (see l.1379: `id: 191` for `full_hash 2c/bceba...`).

#### Per-field extraction summary

| Field | From line type | Notes |
|---|---|---|
| `task_id` | C | `NA` on D rows (Cached has no TaskHandler) |
| `hash` | A / D / E | 8-char `xx/yyyyyy` |
| `full_hash` | C or B (basename of `workDir`) | join key across A/B/C/D |
| `process`, `tag` | A / B / C / D | consistent across families |
| `status` (raw) | A → `SUBMITTED`; C → as-in-log; D → `CACHED` | see §3.2.1 for derivation |
| `exit_code` | C | `-` → `NA`, else `as.integer` |
| `work_dir` | C or B | `NA` only for cached rows if not linkable |
| `submit_time` | A / D / E-resubmit | not from snapshot TaskHandlers |
| `complete_time` | C `Task completed` | `NA` for in-progress and cached |
| `duration_sec` | derived | `as.numeric(difftime(..., units="secs"))` |
| `error_message` | C | `-` → `NA` |
| `attempt` | derived | 1 by default; incremented via E |
| `retried_from_task_id` | derived | via E |
| `aws_batch_job_id` | B | `NA` on non-batch executors |
| `executor` | thread of A (or run-level fallback) | see above |

#### Golden-value expectations for testthat

These are the numeric checks the parser must pass on the reference
fixtures. Testthat files should assert exactly these:

**LOCAL fixture (`example_nextflow_local.log`):**
- `nrow(tasks)` == `80 + 16` = `96` (80 cached + 16 completed).
  Derivation: from `WorkflowStats` cachedCount=80, succeededCount=16,
  failedCount=0, retriesCount=0.
- `sum(tasks$status == "CACHED")` == `80`.
- `sum(tasks$status == "COMPLETED")` == `16`.
- `sum(tasks$status == "FAILED")` == `0`.
- `sum(!is.na(tasks$complete_time))` == `16`.
- All `tasks$executor` == `"local"` for non-cached rows.
- No row has `aws_batch_job_id` set (all `NA`).

**AWS fixture (`example_nextflow.log`):**
- `sum(tasks$status == "CACHED")` == `8`  (from `cachedCount=8`).
- `sum(tasks$status == "FAILED")` == `1`  (task_id 187, exit 137,
  the OOM row at l.1347).
- One row with `attempt == 2` and `retried_from_task_id == 187`
  (task_id 191 on the retry, l.1379).
- `sum(tasks$status == "COMPLETED")` == `186` (from `succeededCount`).
- `sum(!is.na(tasks$aws_batch_job_id))` > 0 for every non-cached row.
- The row for `task_id == 187` has `error_message` starting with
  `"nextflow.exception.ProcessException: Essential container in task
  exited - OutOfMemoryError"`.
- The retry row (`task_id == 191`) has
  `work_dir == "s3://s3-nxf-wdir/2c/bcebade987520f720ace24f6955e94"`
  and `full_hash == "2c/bcebade987520f720ace24f6955e94"`.

#### 3.2.1 `tasks$status` derivation

Nextflow does not always write `status: FAILED` in the raw log. In
practice, a failed task appears as a `TaskHandler` with
`status: COMPLETED; exit: <non-zero>; error: <message>` — see `AWS`
l.1347 above. The parser derives `tasks$status` as follows:

- Raw `SUBMITTED` / `RUNNING` / `CACHED` / `ABORTED` → passed through
  unchanged.
- Raw `COMPLETED` → remapped to `FAILED` when `exit_code` is non-zero
  **or** `error_message` is non-`NA` (i.e. the raw log had a message
  other than `-` in the `error:` field). Otherwise it remains
  `COMPLETED`.
- Raw `FAILED` (rare — some executors do emit it directly) → passed
  through.

Consequence: `tasks$status == "FAILED"` is the single source of truth
for "this attempt did not succeed" in the UI and downstream
aggregations, regardless of whether the pipeline as a whole later
recovered via retry.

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

The parser tolerates both executor styles observed in §3.0 — a pure
`awsbatch` log (with S3 workDirs, `[AWS BATCH]` DEBUG lines, and Batch
job UUIDs) and a pure `local` log (on-disk workDirs, no B-family lines).
Neither log's message content requires special-casing beyond the
executor derivation (§3.2 `executor` field).

**Year convention.** Nextflow timestamps have no year (`Nov-21 05:34:53.262`).
The parser fills the year from `file.mtime(path)`. If the log spans a
year boundary (December → January), rows whose parsed timestamp is
later than `mtime` roll back by one year. Documented; not a source of
correctness bugs for either reference fixture.

### 4.2 Helpers

- `strip_ansi(x)` — remove `\x1b\[[0-9;]*m` escape sequences. Applied to
  every parsed string field before use. Test target: `AWS` l.1413
  `-\x1b[0;35m[RNA NGS pipeline]\x1b[0;32m Pipeline completed successfully\x1b[0m-`
  collapses to `-[RNA NGS pipeline] Pipeline completed successfully-`.

- `parse_timestamp(chr, year = NULL)` — parse `Mmm-dd HH:MM:SS.SSS` into
  POSIXct in the local time zone. `year` defaults to
  `format(file.mtime(path), "%Y")`. Vectorised.

- `parse_header(lines)` — scans the first ~120 lines and returns a
  named list with `session_uuid`, `run_name`, `nextflow_version`,
  `command_line`, `config_files`, `profile`, `work_dir`, `bucket_dir`,
  `start_time`. All fields nullable; missing → `NA`.

- `parse_command_line(cmd)` — tokenises the raw `$>` string
  (see §3.1 `command_line`) into a `tibble(name, value, kind)` with the
  following rules:
  1. Split into whitespace-separated tokens honouring single- and
     double-quotes (so `'s3://.../file.csv'` is one token, quotes
     stripped).
  2. The first token (`nextflow`) and the second (`run`) become rows
     with `name = "nextflow"` / `"subcommand"`, `kind = "positional"`.
  3. The first non-flag positional after `run` becomes
     `name = "script"`, `kind = "positional"`.
  4. Tokens starting with `--` (two dashes, e.g. `--genome`) are
     Nextflow **pipeline params**. The next token is their value.
     Row: `name = "genome"`, `value = "hg38"`, `kind = "param"`.
  5. Tokens starting with `-` (one dash, e.g. `-profile`, `-resume`,
     `-c`, `-with-report`) are Nextflow **CLI flags**. If the flag
     canonically takes a value (`-profile`, `-c`, `-config`,
     `-with-report`, `-with-trace`, `-with-timeline`, `-with-dag`,
     `-r`, `-name`, `-params-file`, `-work-dir`, `-bucket-dir`,
     `-N`, `-entry`), consume the next token as the value with
     `kind = "flag"`. Otherwise (bare boolean flags like `-resume`,
     `-ansi-log`) emit `value = TRUE`, `kind = "flag"`.
  6. Unknown short flags default to bare-boolean (`value = TRUE`).

  This rule set is derived from `nextflow run --help` and covers every
  token that appears in the reference logs. Non-goal: 100% coverage of
  every Nextflow CLI flag ever shipped — the parser accepts any input
  and produces a best-effort tokenisation without throwing. Expected
  output for both reference logs is tabulated in §3.1.

- `parse_task_events(lines)` — single pass over the whole file emitting
  one tibble row per attempt. See §3.2 for the five recognised line
  families (A–E). Post-processing steps run after the pass:
  1. Join family B (`[AWS BATCH] ... submitted > job=...`) onto the
     matching A / C row by `full_hash`, populating `aws_batch_job_id`
     and — for cases where family C never appeared (in-progress run) —
     supplying `work_dir` and hence `full_hash`.
  2. For each C row with raw `status == "COMPLETED"` and (`exit_code != 0`
     or non-`NA` `error_message`), remap to `FAILED` per §3.2.1.
  3. For each family E resubmit, set `attempt` and
     `retried_from_task_id` using the linkage rule in §3.2.
  4. Compute `duration_sec = as.numeric(difftime(complete_time,
     submit_time, units = "secs"))` where both are non-`NA`.
  5. Derive `executor` from the thread name on the row's originating
     line (family A / D / E); fall back to `"unknown"`.

- `parse_workflow_stats(lines)` — extract the single `WorkflowStats[...]`
  bracket into a named list. Split on `;\s*` (note the missing space
  before `loadCpus` — see §3.1). Integer-coerce all `*Count` and
  `peak*` fields except `peakMemory`, which is kept as chr.

- `derive_run_status(header, stats, tasks, lines)` — apply the ordered
  rules in §3.1.1 and return a single chr in
  `{succeeded, failed, running, unknown}`.

### 4.3 Robustness rules

- The parser never throws on truncated or in-progress logs. Every field
  is nullable; missing → `NA`. A completely empty file returns
  `list(run_info = tibble with all NA and status = "unknown",
  tasks = 0-row tibble with the full column schema)`.
- ANSI escape sequences are stripped from every parsed string before
  matching, so the `Pipeline completed successfully` marker used by
  rule 2 of §3.1.1 is matched against post-`strip_ansi` text.
- The tasks tibble always has the columns listed in §3.2 in a fixed
  order, even when zero rows — downstream `dplyr` / `DT` code can rely
  on the schema.
- UI-side regex over `process` / `tag` must not crash on invalid
  patterns (see §5.3). The parser itself uses fixed patterns.

### 4.4 Extension seam

Future function `parse_trace(path)` will return a tibble of the
reserved-for-later columns keyed by `hash` + `attempt`. A merger will
left-join it onto `tasks`. No changes to the v1 public API are required
to add this.

### 4.5 Test surface (testthat outline)

Fixture-driven tests, keyed to the golden values in §3.1 and §3.2:

- `test-strip-ansi.R` — `strip_ansi()` on the `AWS` l.1413 completion
  banner and on a bare string with no escapes (idempotent).
- `test-parse-command-line.R` — feed the two `$>` lines from §3.1
  verbatim; assert the tabulated `cli_args` rows exactly (names,
  values, kinds, ordering).
- `test-parse-header.R` — on both fixtures assert `session_uuid`,
  `run_name`, `nextflow_version`, `profile`, `work_dir`,
  `bucket_dir`, `start_time`; use the exact literals from §3.1.
- `test-parse-workflow-stats.R` — on both fixtures assert the full
  named list including `peak_memory` as chr.
- `test-parse-tasks-local.R` — golden-value counts from §3.2 for the
  LOCAL fixture (`nrow == 96`, 80 CACHED + 16 COMPLETED, 0 FAILED,
  all non-cached rows `executor == "local"`).
- `test-parse-tasks-aws.R` — golden-value counts from §3.2 for the
  AWS fixture (8 CACHED, 186 COMPLETED, 1 FAILED = task_id 187 with
  exit_code 137, one retry row task_id 191 with
  `retried_from_task_id == 187` and `attempt == 2`).
- `test-derive-run-status.R` — the AWS fixture returns `"succeeded"`
  despite `failedCount == 1` (rule 2, `Pipeline completed successfully`
  marker present). The LOCAL fixture returns `"succeeded"` via rule 2
  as well; construct a synthetic fixture with `failedCount == 1` and
  no success marker to exercise rule 4 (`"failed"`), and one with
  submissions but no `WorkflowStats` to exercise rule 5 (`"running"`).
- `test-parse-inprogress.R` — truncate the LOCAL fixture just before
  `WorkflowStats`; expect `status == "running"`, `end_time == NA`,
  and non-zero `nrow(tasks)`.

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
- **Pipeline-agnostic success detection.** The `status = "succeeded"`
  rule 2 in §3.1.1 matches the literal
  `[.*] Pipeline completed successfully` marker emitted
  by *this* pipeline's `workflow.onComplete` block. Other pipelines
  may emit a different string or none at all, in which case the AWS
  fixture's true state (retried-then-succeeded, `failedCount == 1`)
  would fall through to rule 4 and be mis-reported as `"failed"`.
  Follow-up: replace rule 2 with a pipeline-agnostic signal — e.g.
  `WorkflowStats` present **and** no `tasks$status == "FAILED"` row
  remains unretried (i.e. every failed attempt has a later successful
  attempt sharing `(process, tag)`).
