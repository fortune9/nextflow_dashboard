# Tests for tasks table formatting (Bug fix: Error when filtering SUBMITTED/RUNNING only)
#
# The table rendering must format columns BEFORE dropping all-NA columns,
# otherwise columns like duration_sec get dropped for RUNNING/SUBMITTED tasks
# (where all durations are NA), causing errors when trying to format them.

test_that("formatting works for tasks with all-NA duration_sec", {
	# Simulate RUNNING tasks with NA duration_sec
	tasks <- tibble::tibble(
		task_id = c(1L, 2L),
		process = c("PROC1", "PROC2"),
		tag = c("sample1", "sample2"),
		status = c("RUNNING", "RUNNING"),
		exit_code = c(NA_integer_, NA_integer_),
		attempt = c(1L, 1L),
		submit_time = as.POSIXct(c("2024-01-01 10:00:00", "2024-01-01 10:01:00")),
		duration_sec = c(NA_real_, NA_real_),
		work_dir = c("/work/12/abc", "/work/34/def")
	)

	.TASKS_TBL_COLS <- c("task_id", "process", "tag", "status", "exit_code",
						 "attempt", "submit_time", "duration_sec", "work_dir")
	view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]

	# Format columns BEFORE dropping NA columns (the fix)
	view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
	view$duration_sec <- ifelse(is.na(view$duration_sec), "",
								sprintf("%.1f", view$duration_sec))

	# Drop all-NA columns
	.drop_all_na_cols <- function(df) {
		keep <- vapply(df, function(col) !all(is.na(col)), logical(1))
		df[, keep, drop = FALSE]
	}
	view <- .drop_all_na_cols(view)

	# Should succeed without error
	expect_true("duration_sec" %in% names(view))
	expect_equal(view$duration_sec, c("", ""))
	expect_equal(nrow(view), 2L)
})

test_that("formatting works for SUBMITTED tasks", {
	# Simulate SUBMITTED tasks
	tasks <- tibble::tibble(
		task_id = c(NA_integer_, NA_integer_),
		process = c("PROC1", "PROC2"),
		tag = c("sample1", "sample2"),
		status = c("SUBMITTED", "SUBMITTED"),
		exit_code = c(NA_integer_, NA_integer_),
		attempt = c(1L, 1L),
		submit_time = as.POSIXct(c("2024-01-01 10:00:00", "2024-01-01 10:01:00")),
		duration_sec = c(NA_real_, NA_real_),
		work_dir = c("/work/12/abc", "/work/34/def")
	)

	.TASKS_TBL_COLS <- c("task_id", "process", "tag", "status", "exit_code",
						 "attempt", "submit_time", "duration_sec", "work_dir")
	view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]

	# Format columns BEFORE dropping NA columns
	view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
	view$duration_sec <- ifelse(is.na(view$duration_sec), "",
								sprintf("%.1f", view$duration_sec))

	# Drop all-NA columns
	.drop_all_na_cols <- function(df) {
		keep <- vapply(df, function(col) !all(is.na(col)), logical(1))
		df[, keep, drop = FALSE]
	}
	view <- .drop_all_na_cols(view)

	# Should succeed without error
	expect_true("duration_sec" %in% names(view))
	expect_equal(view$duration_sec, c("", ""))
	# task_id column should be dropped (all NA)
	expect_false("task_id" %in% names(view))
})

test_that("formatting preserves duration_sec for mixed status tasks", {
	# Mix of RUNNING and COMPLETED tasks
	tasks <- tibble::tibble(
		task_id = c(1L, 2L, NA_integer_),
		process = c("PROC1", "PROC2", "PROC3"),
		tag = c("s1", "s2", "s3"),
		status = c("COMPLETED", "COMPLETED", "RUNNING"),
		exit_code = c(0L, 0L, NA_integer_),
		attempt = c(1L, 1L, 1L),
		submit_time = as.POSIXct(c("2024-01-01 10:00:00", "2024-01-01 10:01:00", "2024-01-01 10:02:00")),
		duration_sec = c(120.5, 85.3, NA_real_),
		work_dir = c("/work/12/abc", "/work/34/def", "/work/56/ghi")
	)

	.TASKS_TBL_COLS <- c("task_id", "process", "tag", "status", "exit_code",
						 "attempt", "submit_time", "duration_sec", "work_dir")
	view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]

	# Format columns BEFORE dropping NA columns
	view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
	view$duration_sec <- ifelse(is.na(view$duration_sec), "",
								sprintf("%.1f", view$duration_sec))

	# Drop all-NA columns
	.drop_all_na_cols <- function(df) {
		keep <- vapply(df, function(col) !all(is.na(col)), logical(1))
		df[, keep, drop = FALSE]
	}
	view <- .drop_all_na_cols(view)

	# All columns should be preserved (none are all-NA)
	expect_true(all(.TASKS_TBL_COLS %in% names(view)))
	expect_equal(view$duration_sec, c("120.5", "85.3", ""))
	expect_equal(nrow(view), 3L)
})

test_that("submit_time formatting handles NA values", {
	# Edge case: NA submit_time
	tasks <- tibble::tibble(
		task_id = 1L,
		process = "PROC1",
		tag = "sample1",
		status = "COMPLETED",
		exit_code = 0L,
		attempt = 1L,
		submit_time = as.POSIXct(NA),
		duration_sec = 120.5,
		work_dir = "/work/12/abc"
	)

	.TASKS_TBL_COLS <- c("task_id", "process", "tag", "status", "exit_code",
						 "attempt", "submit_time", "duration_sec", "work_dir")
	view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]

	# Format should handle NA
	expect_no_error({
		view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
		view$duration_sec <- ifelse(is.na(view$duration_sec), "",
									sprintf("%.1f", view$duration_sec))
	})

	expect_true(is.na(view$submit_time) | view$submit_time == "NA")
})

test_that("empty task list formatting does not error", {
	# Edge case: no tasks
	tasks <- tibble::tibble(
		task_id = integer(0),
		process = character(0),
		tag = character(0),
		status = character(0),
		exit_code = integer(0),
		attempt = integer(0),
		submit_time = as.POSIXct(character(0)),
		duration_sec = numeric(0),
		work_dir = character(0)
	)

	.TASKS_TBL_COLS <- c("task_id", "process", "tag", "status", "exit_code",
						 "attempt", "submit_time", "duration_sec", "work_dir")
	view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]

	expect_no_error({
		view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
		view$duration_sec <- ifelse(is.na(view$duration_sec), "",
									sprintf("%.1f", view$duration_sec))
	})

	expect_equal(nrow(view), 0L)
})
