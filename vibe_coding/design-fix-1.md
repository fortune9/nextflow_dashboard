# Design Fix 1 — Post-Phase-5 usability + performance issues

Companion to `design.md` and `implementation-plan.md`. Captures four
concrete issues observed while testing the app after Phase 5, and
proposes a fix for each. Each section ends with a small, testable
change so we can tackle them one at a time.

Status column: **[ ]** = not yet fixed, **[x]** = fixed.

---

## Issue 1 — Parser is too slow on real logs   **[ ]**

### Observation

User loaded a 9.6 MB `.nextflow.log` file; parsing took over 2
minutes end-to-end. On the reference AWS fixture (301 KB, 1,425
lines, 195 tasks) parsing already takes ~4.1 s on the dev machine.

### Root cause (measured with `Rprof`)

~75% of runtime is spent inside `stringi::stri_match_first_regex`,
invoked via `stringr::str_match`. In `parse_task_events()` we
currently do **~10 separate full-file passes** with
`str_match(stripped, …)` — one per line family (A submitted, B AWS
Batch, C Task-completed, D cached, E-note, E-resubmit, thread name,
etc.). We then loop **per matching row** and call
`stringr::str_match` again on the same line for the thread name,
plus a per-row `parse_timestamp()` that in turn does its own
`str_match`.

For an N-line log this is roughly K × N regex passes plus
`nrows × 2` per-row regex calls. On a 30k-line file with a few
thousand tasks it adds up to millions of PCRE matches.

### Guiding principle

Each line should be **touched by at most one family-specific regex**,
determined once by a cheap classifier. `parse_header()` and
`parse_workflow_stats()` stay separate — they scan a tiny slice and
account for < 1 % of runtime, so folding them into the same walk is
cosmetic, not a perf win.

### Proposed fix (vectorised classify + per-family vectorised
matches on subsets)

All changes live in `R/fct_parse_log.R`; the public API and every
schema field stay unchanged so the entire existing testthat suite
keeps its golden values.

1. **One cheap classifier pass.**
   - Compute
     `stripped <- strip_ansi(lines)` (already done).
   - Build a length-N integer or character vector `family` in a
     single vectorised expression using
     `stringr::str_detect(fixed(...))` chains — fixed-string match
     is roughly an order of magnitude cheaper than PCRE:
     - `"Task completed"`      → `C_done`
     - `"Re-submitted process >"` → `E_res`
     - `"Submitted process >"`  → `A`
     - `"Cached process >"`     → `D`
     - `"[AWS BATCH]"`          → `B`
     - `"NOTE:"` + retried      → `E_note`
     - snapshot TaskHandler (starts with `"~> TaskHandler["`) → skip
     - everything else          → skip
   - Order matters: check `Re-submitted` before `Submitted`, and
     `Task completed` before the bare TaskHandler regex, so the
     first hit wins.

2. **Vectorised regex only on each family's subset.**
   - Extract sub-vectors: `a_lines <- stripped[family == "A"]`, etc.
   - Run each family's regex once, on its subset only:
     `a <- stringr::str_match(a_lines, .RX_SUBMITTED)`.
   - Pre-compute one shared vector each of
     - `thread_all <- str_match(stripped, .RX_THREAD)[, 2]`
     - `ts_all     <- parse_timestamp(stripped, run_year, now_after)`
     Both are vectorised over N and eliminate the per-row calls
     currently inside `build_row()`.

3. **Assemble task tibbles per family, then bind.**
   - Each family becomes a `tibble()` built by column, not by
     row — `dplyr::bind_rows()` of six small tibbles is orders of
     magnitude faster than the current `bind_rows()` over thousands
     of one-row tibbles inside a `for` loop.
   - Cross-family joins (B → A/C by `full_hash`, E-linkage,
     COMPLETED→FAILED remap) run on these small tibbles as they do
     today. They are already O(rows) with early `next` short-circuits
     and were never the bottleneck.

4. **Snapshot TaskHandler lines are dropped up-front** by the
   classifier so no regex ever runs against them.

Expected improvement on the reference AWS log: from ~4.1 s to well
under 1 s. Complexity becomes strictly linear in file size, so a
9.6 MB log should parse in seconds rather than minutes.

### Verification

- Existing testthat suite still passes (91 assertions on the parser).
- Add `tests/testthat/test-parse-perf.R` (skipped on CI) that
  asserts the AWS reference parses in < 1.0 s on the dev box.
- Manual: user re-uploads their 9.6 MB log; expect parse in < 15 s.

### Related UI improvement (deferred)

Regardless of parser speed, the browser blocks during Load. Add a
`shinycssloaders` spinner + a "Loading…" label on the Load button
until parsing finishes. Kept out of Issue 1's core fix so we ship
the perf win first.

---

## Issue 2 — Task-detail panel hides the task table   **[ ]**

### Observation

On the Tasks tab, selecting a row expands the "Task detail" card
below the table. On shorter screens the table scrolls out of view
and the user cannot get back to it easily. There is no explicit way
to close the detail panel.

### Proposed fix

Two small changes in `R/mod_tasks.R`:

1. Add a **Close** button in the detail card header that clears the
   selection:
   ```r
   observeEvent(input$detail_close, {
     proxy <- DT::dataTableProxy("table")
     DT::selectRows(proxy, NULL)
   })
   ```
   The button is rendered via
   `bslib::card_header("Task detail",
        actionButton(ns("detail_close"), "Close",
                     class = "btn-sm btn-outline-secondary"))`.

2. Only render the detail card when a row is selected. Wrap the
   card in a `conditionalPanel(condition =
   "input.table_rows_selected != null")` (namespaced) so an
   unselected state leaves the table full-height instead of showing
   filler.

### Verification

- Click a row → detail card appears with a Close button.
- Click Close → selection clears, detail card disappears, table
  scrolls back to normal.
- Existing filter/table behaviour unchanged.

---

## Issue 3 — Panel separator lines are too faint   **[ ]**

### Observation

Cards and sidebars share a very light bslib default border (~1 px,
around `#dee2e6`). Against the near-white page background the
boundaries are hard to see.

### Proposed fix

Ship one small CSS override in `inst/app/www/custom.css` (bundled
automatically by `golem_add_external_resources()`):

```css
.card, .bslib-sidebar-layout > .sidebar {
  border-color: #adb5bd !important;   /* Bootstrap gray-500 */
  border-width: 1px !important;
}
.card > .card-header {
  border-bottom-color: #adb5bd !important;
}
```

No R code change is required. Reversible; dial back to `#ced4da` if
the darker border feels heavy in practice.

### Verification

Manual: reload the app; card boundaries visibly darker on both tabs.

---

## Issue 4 — Overview tab is vertically compressed   **[ ]**

### Observation

The Overview tab is wrapped in
`bslib::layout_column_wrap(width = 1, …)`, which distributes rows
inside the viewport height. Each card therefore has a small fixed
height and grows an internal scrollbar to fit its content.

### Proposed fix

Ship **A** now, revisit **B** later if still cramped.

**A. Natural vertical stacking (simplest).** Add 'fill=FALSE' to outer
and inner `layout_column_wrap( …)` in `mod_overview_ui()`. For the
outer one, also add 'heights_equal = "row"' so that each row can have
different heights to accommodate the tallest card in that row.
Each card then takes its natural
height and the browser scrolls the whole page instead of individual
cards.

**B. User-resizable panels (follow-up).** Use `shinyjqui::jqui_resizable()`
or `shinyWidgets::resizable` to make each card drag-resizable at
its bottom edge. Adds a dependency; kept as an option for later.

### Verification

Load the reference AWS log; each Overview card shows its full
content without an internal scrollbar; the browser scrollbar
carries the overflow instead.

---

## Suggested order of work

1. **Issue 4** (Overview layout) — smallest change, high user impact.
2. **Issue 3** (borders) — pure CSS, one file added.
3. **Issue 2** (task-detail close) — small server + UI edit.
4. **Issue 1** (parser perf) — the biggest change; do last so we
   can validate the UI polish first with the parser unchanged, then
   confirm the perf work does not regress any of the tabs.

Each issue is independently deployable so we can review + commit
one at a time.
