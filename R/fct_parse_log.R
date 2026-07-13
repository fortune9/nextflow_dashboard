# -----------------------------------------------------------------------------
# Nextflow .nextflow.log parser — pure functions returning tibbles / lists.
#
# High-level strategy
#
# The Nextflow log is a chronologically ordered mix of INFO and DEBUG lines
# from several loggers. We parse it in three logical passes:
#
#   1. Header parse   — scan the first ~120 lines for run-level facts
#                       (session UUID, work-dir, profile, command line ...).
#   2. Task events    — walk the entire file, emitting one row per task
#                       attempt. Five line families produce data (design §3.2):
#                         A. Submitted process   (INFO)
#                         B. [AWS BATCH] submitted (DEBUG, awsbatch only)
#                         C. TaskHandler blocks   (snapshot + Task completed)
#                         D. Cached process       (INFO)
#                         E. Retry pair           (NOTE + Re-submitted)
#   3. WorkflowStats  — single line at end of run.
#
# All helpers are pure and safe to test in isolation. The parser never
# throws on partial / truncated / empty input; missing fields become NA.
# ANSI escapes are stripped before any regex match on message text.
# -----------------------------------------------------------------------------


# --- shared column schemas --------------------------------------------------

# Empty tasks tibble with the exact column order/types documented in
# design §3.2 (plus the reserved-for-later columns from §3.3, all NA in
# v1). Returned as the empty-run baseline and used to shape the parser
# output so downstream `dplyr` / `DT` code can rely on a fixed schema.
.empty_tasks <- function() {
	tibble::tibble(
		task_id = integer(),
		hash = character(),
		full_hash = character(),
		process = character(),
		tag = character(),
		status = character(),
		exit_code = integer(),
		work_dir = character(),
		submit_time = as.POSIXct(character()),
		complete_time = as.POSIXct(character()),
		duration_sec = numeric(),
		error_message = character(),
		attempt = integer(),
		retried_from_task_id = integer(),
		aws_batch_job_id = character(),
		executor = character(),
		# reserved-for-later — filled by future trace-file parser (design §3.3)
		cpus = integer(),
		memory_bytes = numeric(),
		disk_bytes = numeric(),
		realtime_sec = numeric(),
		pcpu = numeric(),
		pmem = numeric(),
		rss_bytes = numeric(),
		vmem_bytes = numeric(),
		rchar = numeric(),
		wchar = numeric()
	)
}

# Empty run_info tibble with schema matching design §3.1. cli_args is a
# list-column so that a tibble(name, value, kind) can sit inside a single
# cell alongside the scalar fields.
.empty_run_info <- function() {
	tibble::tibble(
		session_uuid = NA_character_,
		run_name = NA_character_,
		nextflow_version = NA_character_,
		command_line = NA_character_,
		cli_args = list(tibble::tibble(
			name = character(), value = character(), kind = character()
		)),
		config_files = list(character()),
		profile = NA_character_,
		work_dir = NA_character_,
		bucket_dir = NA_character_,
		start_time = as.POSIXct(NA),
		end_time = as.POSIXct(NA),
		status = "unknown",
		succeeded_count = NA_integer_,
		failed_count = NA_integer_,
		cached_count = NA_integer_,
		ignored_count = NA_integer_,
		retries_count = NA_integer_,
		peak_running = NA_integer_,
		peak_cpus = NA_integer_,
		peak_memory = NA_character_
	)
}


# --- timestamp helper -------------------------------------------------------

#' Parse `Mmm-dd HH:MM:SS.SSS` timestamps to POSIXct
#'
#' Nextflow log timestamps carry no year (`Nov-21 05:34:53.262`). We fill
#' the year from the caller (typically `file.mtime(path)`) and roll rows
#' whose parsed instant lies after `now_after` back by one year — this
#' handles Dec → Jan boundary crossings without needing a separate scan.
#'
#' Vectorised. Invalid / NA inputs return NA.
#'
#' @param chr character vector of timestamps (may include full log lines;
#'   only the first 18 chars are inspected).
#' @param year integer or numeric length-1 year to use.
#' @param now_after POSIXct guard — any parsed time > this rolls back
#'   one year. Defaults to `NULL` (no roll-back).
#' @noRd
parse_timestamp <- function(chr, year, now_after = NULL) {
	if (length(chr) == 0L) return(as.POSIXct(character(0)))
	# Extract just the leading timestamp; NA where the line doesn't start
	# with one (e.g. TaskHandler snapshot continuation lines).
	m <- stringr::str_match(chr, "^([A-Z][a-z]{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}\\.\\d{3})")
	ts_str <- m[, 2]
	full <- paste0(year, "-", ts_str)
	out <- as.POSIXct(full, format = "%Y-%b-%d %H:%M:%OS", tz = "")
	if (!is.null(now_after)) {
		roll <- !is.na(out) & out > now_after
		if (any(roll)) {
			# subtract one year from the offending rows
			out[roll] <- as.POSIXct(
				paste0(as.integer(year) - 1L, "-", ts_str[roll]),
				format = "%Y-%b-%d %H:%M:%OS", tz = ""
			)
		}
	}
	out
}


# --- command-line tokeniser -------------------------------------------------

# Split a shell-ish command line into tokens, honouring single- and
# double-quotes and stripping the surrounding quote marks. This is not a
# full shell parser (no escapes, no `$var` expansion) — Nextflow's own
# `$>` echo is a plain re-join of argv, so a two-quote-aware tokeniser
# reproduces argv faithfully for every input we've seen.
.tokenise_argv <- function(cmd) {
	if (is.na(cmd) || !nzchar(cmd)) return(character(0))
	# Match: single-quoted, double-quoted, or bare non-space run.
	m <- stringr::str_extract_all(cmd, "'[^']*'|\"[^\"]*\"|\\S+")[[1]]
	# Strip the surrounding quotes from quoted tokens.
	ifelse(
		stringr::str_starts(m, "'") | stringr::str_starts(m, "\""),
		stringr::str_sub(m, 2L, -2L),
		m
	)
}

# Nextflow CLI flags (single-dash) that consume the *next* token as their
# value. Anything not in this set is treated as a bare-boolean flag with
# `value = TRUE`. This list is derived from `nextflow run --help` and
# covers every flag observed in the reference logs. Unknown flags are
# safe defaults — the parser never throws.
.NF_VALUED_FLAGS <- c(
	"-profile", "-c", "-config", "-with-report", "-with-trace",
	"-with-timeline", "-with-dag", "-r", "-name", "-params-file",
	"-work-dir", "-bucket-dir", "-N", "-entry"
)

#' Tokenise the raw `$>` command line into `tibble(name, value, kind)`
#'
#' Rules (design §4.2):
#'   1. Quote-aware split.
#'   2. First two tokens → `nextflow` / `subcommand` (positional).
#'   3. First non-flag token after `run` → `script` (positional).
#'   4. `--foo bar`     → param.
#'   5. `-foo` where flag is in the whitelist consumes next token → flag with value.
#'      `-foo` where flag is NOT in whitelist → bare-boolean flag.
#'
#' The tokeniser is best-effort and never throws.
#'
#' @noRd
parse_command_line <- function(cmd) {
	empty <- tibble::tibble(
		name = character(), value = character(), kind = character()
	)
	if (is.null(cmd) || length(cmd) == 0L || is.na(cmd) || !nzchar(cmd)) {
		return(empty)
	}
	toks <- .tokenise_argv(cmd)
	if (length(toks) == 0L) return(empty)

	rows <- list()
	i <- 1L
	n <- length(toks)

	# Emit `nextflow` / `subcommand` in positional slots 1–2 if present.
	if (n >= 1L) {
		rows[[length(rows) + 1L]] <- tibble::tibble(
			name = "nextflow", value = NA_character_, kind = "positional"
		)
	}
	if (n >= 2L) {
		rows[[length(rows) + 1L]] <- tibble::tibble(
			name = "subcommand", value = toks[2L], kind = "positional"
		)
	}
	i <- 3L
	script_seen <- FALSE

	while (i <= n) {
		tok <- toks[i]
		if (stringr::str_starts(tok, "--")) {
			nm <- stringr::str_sub(tok, 3L)
			val <- if (i + 1L <= n) toks[i + 1L] else NA_character_
			rows[[length(rows) + 1L]] <- tibble::tibble(
				name = nm, value = as.character(val), kind = "param"
			)
			i <- i + 2L
		} else if (stringr::str_starts(tok, "-")) {
			nm <- stringr::str_sub(tok, 2L)
			if (tok %in% .NF_VALUED_FLAGS && i + 1L <= n) {
				rows[[length(rows) + 1L]] <- tibble::tibble(
					name = nm, value = toks[i + 1L], kind = "flag"
				)
				i <- i + 2L
			} else {
				rows[[length(rows) + 1L]] <- tibble::tibble(
					name = nm, value = "TRUE", kind = "flag"
				)
				i <- i + 1L
			}
		} else if (!script_seen) {
			rows[[length(rows) + 1L]] <- tibble::tibble(
				name = "script", value = tok, kind = "positional"
			)
			script_seen <- TRUE
			i <- i + 1L
		} else {
			# Extra positional after the script — keep as-is so we don't
			# silently drop information. Name it "arg<k>".
			rows[[length(rows) + 1L]] <- tibble::tibble(
				name = paste0("arg", i),
				value = tok,
				kind = "positional"
			)
			i <- i + 1L
		}
	}
	dplyr::bind_rows(rows)
}


# --- header parser ----------------------------------------------------------

# Search a slice of `lines` for the first regex match and return the first
# capture group (or NA if not found). All matches are done on the
# ANSI-stripped text.
.find_first <- function(lines, pattern) {
	m <- stringr::str_match(lines, pattern)
	hits <- which(!is.na(m[, 2]))
	if (length(hits) == 0L) return(NA_character_)
	m[hits[1L], 2L]
}

#' Scan the first ~120 lines for run-level metadata
#'
#' Returns a named list; every field is nullable and defaults to NA when
#' the pattern is absent. `command_line` comes from log line 1 (`$> ...`).
#' `config_files` is the ordered union of `Found config base:` and
#' `User config:` lines.
#' @noRd
parse_header <- function(lines) {
	if (length(lines) == 0L) {
		return(list(
			session_uuid = NA_character_,
			run_name = NA_character_,
			nextflow_version = NA_character_,
			command_line = NA_character_,
			config_files = character(),
			profile = NA_character_,
			work_dir = NA_character_,
			bucket_dir = NA_character_,
			start_time = as.POSIXct(NA)
		))
	}
	head_lines <- strip_ansi(head(lines, 120L))

	# Command line — first log line, everything after `$> `.
	first <- head_lines[1L]
	cmd_m <- stringr::str_match(first, "\\$> (.+)$")
	command_line <- cmd_m[1L, 2L]
	if (is.na(command_line)) command_line <- NA_character_

	# Config file paths — preserve order, dedupe.
	base_cfg <- stringr::str_match(head_lines, "Found config base: (\\S+)")[, 2]
	user_cfg <- stringr::str_match(head_lines, "User config: (\\S+)")[, 2]
	config_files <- unique(c(
		base_cfg[!is.na(base_cfg)],
		user_cfg[!is.na(user_cfg)]
	))

	list(
		session_uuid = .find_first(head_lines, "Session UUID: ([0-9a-f-]{36})"),
		run_name = .find_first(head_lines, "Run name: (\\S+)"),
		nextflow_version = .find_first(head_lines, "N E X T F L O W\\s+~\\s+version\\s+(\\S+)"),
		command_line = command_line,
		config_files = config_files,
		profile = .find_first(head_lines, "Applying config profile: `([^`]+)`"),
		# Work-dir line ends with ` [fs-type]`; strip that.
		work_dir = .find_first(head_lines, "Work-dir: (.+?) \\[[^\\]]+\\]$"),
		bucket_dir = .find_first(head_lines, "Bucket-dir: (\\S+)"),
		start_time = if (nzchar(first)) first else NA_character_
	)
}


# --- workflow stats parser --------------------------------------------------

#' Extract the single `WorkflowStats[...]` bracket into a named list.
#'
#' Splits the bracket contents on `;\s*` (accepts the missing space
#' before `loadCpus` — design §3.1). Integer-coerces `*Count` and
#' `peak*` except `peakMemory` (kept as chr, e.g. `"856 GB"`).
#' Returns NULL when no WorkflowStats line is present.
#' @noRd
parse_workflow_stats <- function(lines) {
	stripped <- strip_ansi(lines)
	m <- stringr::str_match(stripped, "WorkflowStats\\[(.*)\\]")
	idx <- which(!is.na(m[, 2]))
	if (length(idx) == 0L) return(NULL)
	inner <- m[idx[1L], 2L]
	# Split on `;\s*` — note `;loadCpus` in the fixture has no space.
	parts <- stringr::str_split(inner, ";\\s*")[[1]]
	parts <- parts[nzchar(parts)]
	kv <- stringr::str_match(parts, "^(\\w+)=(.*)$")
	nm <- kv[, 2]
	val <- kv[, 3]
	keep <- !is.na(nm)
	as_list <- as.list(val[keep])
	names(as_list) <- nm[keep]
	# Coerce numeric fields.
	numeric_keys <- grep("Count$|^peak", names(as_list), value = TRUE)
	numeric_keys <- setdiff(numeric_keys, "peakMemory")
	for (k in numeric_keys) {
		as_list[[k]] <- suppressWarnings(as.integer(as_list[[k]]))
	}
	as_list
}


# --- task-event parser ------------------------------------------------------

# Regexes for the five line families. Compiled/stored once; message
# text is the ANSI-stripped tail of each log line (after `<logger> - `).
.RX_HASH_PREFIX <- "\\[([0-9a-f]{2}/[0-9a-f]{6})\\]"

.RX_SUBMITTED <- paste0(
	".*\\[([0-9a-f]{2}/[0-9a-f]{6})\\] ",
	"Submitted process > ([\\w:]+)(?: \\(([^)]+)\\))?"
)
.RX_RESUBMITTED <- paste0(
	".*\\[([0-9a-f]{2}/[0-9a-f]{6})\\] ",
	"Re-submitted process > ([\\w:]+)(?: \\(([^)]+)\\))?"
)
.RX_CACHED <- paste0(
	".*\\[([0-9a-f]{2}/[0-9a-f]{6})\\] ",
	"Cached process > ([\\w:]+)(?: \\(([^)]+)\\))?"
)
.RX_AWSBATCH <- paste0(
	"\\[AWS BATCH\\] Process `([\\w:]+)(?: \\(([^)]+)\\))?` submitted > ",
	"job=([0-9a-f-]+); work-dir=(\\S+)"
)
.RX_TASKHANDLER <- paste0(
	"TaskHandler\\[id: (\\d+); name: ([\\w:]+)(?: \\(([^)]+)\\))?; ",
	"status: (\\w+); exit: (\\S+); error: (.+?); workDir: (\\S+)\\]"
)
.RX_TASK_COMPLETED <- paste0("Task completed > ", .RX_TASKHANDLER)
.RX_RETRY_NOTE <- paste0(
	.RX_HASH_PREFIX, " NOTE:.*failed -- Execution is retried \\((\\d+)\\)"
)
# Thread name in square brackets after the timestamp:
#   `Nov-21 05:35:05.629 [AWSBatch-executor-2] INFO ...`
.RX_THREAD <- "^[A-Z][a-z]{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}\\.\\d{3} \\[([^\\]]+)\\]"

# Derive executor from a thread name.
.executor_from_thread <- function(thr) {
	if (is.na(thr) || !nzchar(thr)) return(NA_character_)
	if (stringr::str_starts(thr, "AWSBatch-executor")) return("awsbatch")
	if (thr == "Task submitter") return("local")
	NA_character_
}

# `full_hash` is the basename of the workDir; e.g.
# `s3://.../4a/93648930a4b9e9b7f9263ccc7eaa5f` →
# `4a/93648930a4b9e9b7f9263ccc7eaa5f`. Both cloud and local paths use
# `/` as the separator.
.full_hash_from_workdir <- function(work_dir) {
	if (is.na(work_dir)) return(NA_character_)
	parts <- stringr::str_split(work_dir, "/")[[1]]
	if (length(parts) < 2L) return(NA_character_)
	paste(parts[length(parts) - 1L], parts[length(parts)], sep = "/")
}

#' Walk the log emitting one row per attempt
#'
#' Returns a tibble with the schema in design §3.2, plus reserved-for-
#' -later columns (all NA in v1). Post-processing:
#'   1. Join B (AWS Batch) onto A/C by `full_hash`.
#'   2. Remap COMPLETED with exit≠0 or non-`-` error → FAILED.
#'   3. Set attempt / retried_from_task_id via E linkage.
#'   4. duration_sec = complete_time − submit_time.
#'   5. Derive executor from thread; fall back to run-level executor.
#'
#' @param lines Character vector — full log, one element per line.
#' @param run_year Year to fill into `Mmm-dd HH:MM:SS.SSS` timestamps.
#' @param default_executor Fallback executor for rows whose originating
#'   line has no recognised thread (typically cached rows on non-batch
#'   runs).
#' @noRd
parse_task_events <- function(lines, run_year, default_executor = NA_character_) {
	tasks <- .empty_tasks()
	if (length(lines) == 0L) return(tasks)

	stripped <- strip_ansi(lines)

	# --- pass 1: primary rows from A / D / E-resubmit / C-Task-completed ---
	# Each such row starts life with a submit_time or complete_time; we
	# then merge C snapshots and B DEBUG lines on top by full_hash.

	# Family B — collect first so we can look up by full_hash later.
	b_mat <- stringr::str_match(stripped, .RX_AWSBATCH)
	b_idx <- which(!is.na(b_mat[, 1]))
	b_process <- b_mat[b_idx, 2]
	b_tag <- b_mat[b_idx, 3]
	b_job <- b_mat[b_idx, 4]
	b_workdir <- b_mat[b_idx, 5]
	b_full_hash <- vapply(b_workdir, .full_hash_from_workdir, character(1))
	b_thread <- stringr::str_match(stripped[b_idx], .RX_THREAD)[, 2]

	# Family C — TaskHandler blocks. Two contexts:
	#   (a) `Task completed > TaskHandler[...]` — timestamped completions.
	#   (b) Snapshot lines (no leading timestamp) — used only to note that
	#       a task reached RUNNING at some point.
	c_completed_mat <- stringr::str_match(stripped, .RX_TASK_COMPLETED)
	c_completed_idx <- which(!is.na(c_completed_mat[, 1]))

	# Family E — retry NOTE lines (used only to link retries; the actual
	# new-row emission happens via the accompanying Re-submitted line).
	e_note_mat <- stringr::str_match(stripped, .RX_RETRY_NOTE)
	e_note_idx <- which(!is.na(e_note_mat[, 1]))

	# --- primary row source: A + D + E-resubmit ---
	# A (Submitted) — new attempt with submit_time, no task_id yet.
	a_mat <- stringr::str_match(stripped, .RX_SUBMITTED)
	# Exclude Re-submitted (both patterns match on the word "process >");
	# str_match with the two distinct regexes yields separate columns.
	# The .RX_SUBMITTED pattern intentionally requires the word
	# "Submitted" (not "Re-submitted"); however "Re-submitted" also
	# contains "Submitted process >". Ensure we don't double-count.
	is_resubmitted <- !is.na(stringr::str_match(stripped, "Re-submitted process >")[, 1])
	a_idx <- which(!is.na(a_mat[, 1]) & !is_resubmitted)

	d_mat <- stringr::str_match(stripped, .RX_CACHED)
	d_idx <- which(!is.na(d_mat[, 1]))

	r_mat <- stringr::str_match(stripped, .RX_RESUBMITTED)
	r_idx <- which(!is.na(r_mat[, 1]))

	rows <- list()

	build_row <- function(line_idx, hash, process, tag,
						  status = NA_character_,
						  submit_time = as.POSIXct(NA),
						  complete_time = as.POSIXct(NA),
						  exit_code = NA_integer_,
						  work_dir = NA_character_,
						  error_message = NA_character_,
						  task_id = NA_integer_,
						  full_hash = NA_character_,
						  executor = NA_character_,
						  aws_batch_job_id = NA_character_,
						  origin = NA_character_) {
		tibble::tibble(
			task_id = task_id,
			hash = hash,
			full_hash = full_hash,
			process = process,
			tag = tag,
			status = status,
			exit_code = exit_code,
			work_dir = work_dir,
			submit_time = submit_time,
			complete_time = complete_time,
			duration_sec = NA_real_,
			error_message = error_message,
			attempt = 1L,
			retried_from_task_id = NA_integer_,
			aws_batch_job_id = aws_batch_job_id,
			executor = executor,
			cpus = NA_integer_,
			memory_bytes = NA_real_,
			disk_bytes = NA_real_,
			realtime_sec = NA_real_,
			pcpu = NA_real_,
			pmem = NA_real_,
			rss_bytes = NA_real_,
			vmem_bytes = NA_real_,
			rchar = NA_real_,
			wchar = NA_real_,
			.origin_line = line_idx,
			.origin_kind = origin
		)
	}

	# Submitted rows.
	for (k in a_idx) {
		ts <- parse_timestamp(stripped[k], run_year)
		thr <- stringr::str_match(stripped[k], .RX_THREAD)[, 2]
		rows[[length(rows) + 1L]] <- build_row(
			line_idx = k,
			hash = a_mat[k, 2], process = a_mat[k, 3], tag = a_mat[k, 4],
			status = "SUBMITTED", submit_time = ts,
			executor = .executor_from_thread(thr),
			origin = "A"
		)
	}
	# Cached rows.
	for (k in d_idx) {
		ts <- parse_timestamp(stripped[k], run_year)
		rows[[length(rows) + 1L]] <- build_row(
			line_idx = k,
			hash = d_mat[k, 2], process = d_mat[k, 3], tag = d_mat[k, 4],
			status = "CACHED", submit_time = ts,
			executor = default_executor,
			origin = "D"
		)
	}
	# Re-submitted rows (retries).
	for (k in r_idx) {
		ts <- parse_timestamp(stripped[k], run_year)
		thr <- stringr::str_match(stripped[k], .RX_THREAD)[, 2]
		rows[[length(rows) + 1L]] <- build_row(
			line_idx = k,
			hash = r_mat[k, 2], process = r_mat[k, 3], tag = r_mat[k, 4],
			status = "SUBMITTED", submit_time = ts,
			executor = .executor_from_thread(thr),
			origin = "E"
		)
	}

	if (length(rows) == 0L) return(tasks)
	tasks <- dplyr::bind_rows(rows)
	tasks <- tasks[order(tasks$.origin_line), , drop = FALSE]

	# --- merge C (Task completed) onto matching submitted/resubmitted rows ---
	# Match by (process, tag, full_hash-from-workDir). A completion whose
	# full_hash matches a submitted row's hash-prefix is the one we want.
	# We compute full_hash from workDir on the C row and pair it with the
	# most recent open (no complete_time) submitted row whose 8-char hash
	# matches the leading `xx/yyyyy...` of that full_hash.

	c_task_id <- as.integer(c_completed_mat[c_completed_idx, 2])
	c_process <- c_completed_mat[c_completed_idx, 3]
	c_tag <- c_completed_mat[c_completed_idx, 4]
	c_status <- c_completed_mat[c_completed_idx, 5]
	c_exit <- c_completed_mat[c_completed_idx, 6]
	c_error <- c_completed_mat[c_completed_idx, 7]
	c_workdir <- c_completed_mat[c_completed_idx, 8]
	c_full_hash <- vapply(c_workdir, .full_hash_from_workdir, character(1))
	c_hash8 <- stringr::str_sub(c_full_hash, 1L, 9L) # "xx/yyyyyy"
	c_time <- parse_timestamp(stripped[c_completed_idx], run_year)

	# Track which rows are still open (no complete_time yet).
	for (i in seq_along(c_completed_idx)) {
		# Candidate rows: same process+tag AND same 8-char hash AND no
		# complete_time yet. Prefer the earliest open row (they're in
		# submit order thanks to sort above).
		hash_i <- c_hash8[i]
		proc_i <- c_process[i]
		tag_i  <- c_tag[i]
		cand <- which(
			tasks$hash == hash_i &
				tasks$process == proc_i &
				(is.na(tasks$tag) & is.na(tag_i) | tasks$tag == tag_i) &
				is.na(tasks$complete_time) &
				tasks$status %in% c("SUBMITTED", "RUNNING")
		)
		if (length(cand) == 0L) next
		j <- cand[1L]
		tasks$task_id[j] <- c_task_id[i]
		tasks$status[j] <- c_status[i]
		tasks$exit_code[j] <- if (c_exit[i] == "-") NA_integer_ else suppressWarnings(as.integer(c_exit[i]))
		tasks$error_message[j] <- if (c_error[i] == "-") NA_character_ else c_error[i]
		tasks$work_dir[j] <- c_workdir[i]
		tasks$full_hash[j] <- c_full_hash[i]
		tasks$complete_time[j] <- c_time[i]
	}

	# --- merge B (AWS Batch) onto rows by 8-char hash + process + tag ---
	# B carries job_id and workDir; join before or after C, whichever
	# came first. Match by (process, tag, 8-char hash).
	if (length(b_idx) > 0L) {
		b_hash8 <- stringr::str_sub(b_full_hash, 1L, 9L)
		for (i in seq_along(b_idx)) {
			cand <- which(
				tasks$hash == b_hash8[i] &
					tasks$process == b_process[i] &
					(is.na(tasks$tag) & is.na(b_tag[i]) | tasks$tag == b_tag[i]) &
					is.na(tasks$aws_batch_job_id)
			)
			if (length(cand) == 0L) next
			j <- cand[1L]
			tasks$aws_batch_job_id[j] <- b_job[i]
			if (is.na(tasks$work_dir[j])) tasks$work_dir[j] <- b_workdir[i]
			if (is.na(tasks$full_hash[j])) tasks$full_hash[j] <- b_full_hash[i]
			# Executor: awsbatch overrides.
			ex <- .executor_from_thread(b_thread[i])
			if (!is.na(ex)) tasks$executor[j] <- ex
		}
	}

	# --- COMPLETED -> FAILED remap (design §3.2.1) ---
	failed <- tasks$status == "COMPLETED" & (
		(!is.na(tasks$exit_code) & tasks$exit_code != 0L) |
			!is.na(tasks$error_message)
	)
	tasks$status[failed] <- "FAILED"

	# --- retry linkage (design §3.2 family E) ---
	# For each Re-submitted row (origin == "E"), set attempt =
	# prior_attempt+1 and retried_from_task_id = prior row's task_id where
	# prior is the most recent row sharing (process, tag) with exit != 0
	# or status FAILED.
	e_rows <- which(tasks$.origin_kind == "E")
	for (j in e_rows) {
		prior_cand <- which(
			tasks$process == tasks$process[j] &
				(is.na(tasks$tag) & is.na(tasks$tag[j]) | tasks$tag == tasks$tag[j]) &
				tasks$.origin_line < tasks$.origin_line[j] &
				tasks$status %in% c("FAILED") &
				!is.na(tasks$task_id)
		)
		if (length(prior_cand) == 0L) next
		prior <- prior_cand[length(prior_cand)]
		tasks$attempt[j] <- tasks$attempt[prior] + 1L
		tasks$retried_from_task_id[j] <- tasks$task_id[prior]
	}

	# --- duration_sec ---
	has_both <- !is.na(tasks$submit_time) & !is.na(tasks$complete_time)
	tasks$duration_sec[has_both] <- as.numeric(
		difftime(tasks$complete_time[has_both], tasks$submit_time[has_both],
				 units = "secs")
	)

	# --- executor fallback ---
	needs_fill <- is.na(tasks$executor)
	if (any(needs_fill) && !is.na(default_executor)) {
		tasks$executor[needs_fill] <- default_executor
	}
	tasks$executor[is.na(tasks$executor)] <- "unknown"

	# Strip internal bookkeeping columns.
	tasks$.origin_line <- NULL
	tasks$.origin_kind <- NULL
	tasks
}


# --- status derivation ------------------------------------------------------

#' Derive run status per design §3.1.1 rules
#'
#' @param header Named list from `parse_header()`.
#' @param stats  Named list from `parse_workflow_stats()` or NULL.
#' @param tasks  Task tibble (unused today but part of the seam).
#' @param lines  Full log lines (already available upstream).
#' @noRd
derive_run_status <- function(header, stats, tasks, lines) {
	# Rule 1: no Session UUID → unknown.
	if (is.na(header$session_uuid)) return("unknown")

	# Rule 2: `[.*] Pipeline completed successfully` marker (ANSI-stripped).
	stripped <- strip_ansi(lines)
	if (any(stringr::str_detect(stripped, "\\[.*\\] Pipeline completed successfully"))) {
		return("succeeded")
	}

	# Rules 3–4: WorkflowStats present.
	if (!is.null(stats) && !is.null(stats$failedCount)) {
		if (isTRUE(stats$failedCount == 0L)) return("succeeded")
		if (isTRUE(stats$failedCount > 0L)) return("failed")
	}

	# Rule 5: at least one Submitted process line → running.
	if (any(stringr::str_detect(stripped, "Submitted process >"))) return("running")

	# Rule 6: fallback.
	"unknown"
}


# --- public entry point -----------------------------------------------------

#' Parse a `.nextflow.log` file
#'
#' Returns `list(run_info = tibble (1 row), tasks = tibble)`. Never
#' throws on truncated / in-progress / empty logs — missing fields
#' become NA and the tasks tibble has a fixed schema (see §3.2 / §3.3).
#'
#' @param path Path to a local `.nextflow.log` file. S3 URIs must be
#'   pre-downloaded by the source layer.
#' @return list(run_info, tasks)
#' @noRd
parse_nextflow_log <- function(path) {
	if (!file.exists(path)) {
		return(list(run_info = .empty_run_info(), tasks = .empty_tasks()))
	}
	lines <- tryCatch(
		readLines(path, warn = FALSE),
		error = function(e) character(0)
	)
	if (length(lines) == 0L) {
		return(list(run_info = .empty_run_info(), tasks = .empty_tasks()))
	}

	mtime <- file.mtime(path)
	run_year <- as.integer(format(mtime, "%Y"))

	header <- parse_header(lines)

	# start_time: reparse the timestamp of log line 1.
	start_time <- if (!is.na(header$start_time)) {
		parse_timestamp(header$start_time, run_year, now_after = mtime)
	} else {
		as.POSIXct(NA)
	}

	# end_time: timestamp of the WorkflowStats line if present.
	stripped <- strip_ansi(lines)
	ws_idx <- which(stringr::str_detect(stripped, "WorkflowStats\\["))
	end_time <- if (length(ws_idx) > 0L) {
		parse_timestamp(stripped[ws_idx[1L]], run_year, now_after = mtime)
	} else {
		as.POSIXct(NA)
	}

	stats <- parse_workflow_stats(lines)

	# Default executor from header (used for cached rows on non-batch runs).
	default_executor <- if (!is.na(header$bucket_dir)) "awsbatch" else "local"

	tasks <- parse_task_events(lines, run_year = run_year,
							   default_executor = default_executor)

	status <- derive_run_status(header, stats, tasks, lines)

	cli_args <- parse_command_line(header$command_line)

	run_info <- tibble::tibble(
		session_uuid = header$session_uuid,
		run_name = header$run_name,
		nextflow_version = header$nextflow_version,
		command_line = header$command_line,
		cli_args = list(cli_args),
		config_files = list(header$config_files),
		profile = header$profile,
		work_dir = header$work_dir,
		bucket_dir = header$bucket_dir,
		start_time = start_time,
		end_time = end_time,
		status = status,
		succeeded_count = if (is.null(stats$succeededCount)) NA_integer_ else stats$succeededCount,
		failed_count = if (is.null(stats$failedCount)) NA_integer_ else stats$failedCount,
		cached_count = if (is.null(stats$cachedCount)) NA_integer_ else stats$cachedCount,
		ignored_count = if (is.null(stats$ignoredCount)) NA_integer_ else stats$ignoredCount,
		retries_count = if (is.null(stats$retriesCount)) NA_integer_ else stats$retriesCount,
		peak_running = if (is.null(stats$peakRunning)) NA_integer_ else stats$peakRunning,
		peak_cpus = if (is.null(stats$peakCpus)) NA_integer_ else stats$peakCpus,
		peak_memory = if (is.null(stats$peakMemory)) NA_character_ else stats$peakMemory
	)

	list(run_info = run_info, tasks = tasks)
}
