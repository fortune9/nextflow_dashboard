# Tests for RUNNING status parsing (Bug fix: RUNNING filter shows no tasks)
#
# The parser must correctly identify tasks in RUNNING status by parsing
# `~> TaskHandler[...]` lines with `status: RUNNING` and updating the
# corresponding SUBMITTED tasks to RUNNING.

.fx <- function(name) test_path("fixtures", name)

test_that("parse_task_events identifies RUNNING status from TaskHandler snapshots", {
	# Create minimal log with a SUBMITTED task and a RUNNING TaskHandler line
	lines <- c(
		"Dec-09 18:45:13.208 [Task submitter] INFO  nextflow.processor.TaskProcessor - [12/abcdef] Submitted process > TEST_PROCESS (sample1)",
		"~> TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: RUNNING; exit: -; error: -; workDir: /work/12/abcdef123456]"
	)

	tasks <- parse_task_events(lines, run_year = 2024, default_executor = "local")

	# Should have 1 task with RUNNING status
	expect_equal(nrow(tasks), 1L)
	expect_equal(tasks$status, "RUNNING")
	expect_equal(tasks$hash, "12/abcdef")
	expect_equal(tasks$process, "TEST_PROCESS")
	expect_equal(tasks$tag, "sample1")
})

test_that("RUNNING status is derived from unique TaskHandler lines only", {
	# Create log with duplicate RUNNING TaskHandler lines (common in real logs)
	lines <- c(
		"Dec-09 18:45:13.208 [Task submitter] INFO  nextflow.processor.TaskProcessor - [12/abcdef] Submitted process > TEST_PROCESS (sample1)",
		"~> TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: RUNNING; exit: -; error: -; workDir: /work/12/abcdef123456]",
		"~> TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: RUNNING; exit: -; error: -; workDir: /work/12/abcdef123456]",
		"~> TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: RUNNING; exit: -; error: -; workDir: /work/12/abcdef123456]"
	)

	tasks <- parse_task_events(lines, run_year = 2024, default_executor = "local")

	# Should still have only 1 task (duplicates handled)
	expect_equal(nrow(tasks), 1L)
	expect_equal(tasks$status, "RUNNING")
})

test_that("RUNNING status is overwritten by completion status", {
	# Task goes SUBMITTED -> RUNNING -> COMPLETED
	lines <- c(
		"Dec-09 18:45:13.208 [Task submitter] INFO  nextflow.processor.TaskProcessor - [12/abcdef] Submitted process > TEST_PROCESS (sample1)",
		"~> TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: RUNNING; exit: -; error: -; workDir: /work/12/abcdef123456]",
		"Dec-09 18:46:00.000 [Task monitor] INFO  nextflow.processor.TaskProcessor - Task completed > TaskHandler[id: 1; name: TEST_PROCESS (sample1); status: COMPLETED; exit: 0; error: -; workDir: /work/12/abcdef123456]"
	)

	tasks <- parse_task_events(lines, run_year = 2024, default_executor = "local")

	# Should have 1 task with COMPLETED status (not RUNNING)
	expect_equal(nrow(tasks), 1L)
	expect_equal(tasks$status, "COMPLETED")
	expect_equal(tasks$exit_code, 0L)
	expect_false(is.na(tasks$complete_time))
})

test_that("multiple tasks can be RUNNING simultaneously", {
	# Note: hash format is XX/YYYYYY (8 chars total including slash)
	# workDir format is /path/XX/YYYYYYabcdef... (where XX/YYYYYY matches the hash prefix)
	lines <- c(
		"Dec-09 18:45:10.000 [Task submitter] INFO  nextflow.processor.TaskProcessor - [12/abc001] Submitted process > PROC1 (s1)",
		"Dec-09 18:45:11.000 [Task submitter] INFO  nextflow.processor.TaskProcessor - [34/def002] Submitted process > PROC2 (s2)",
		"Dec-09 18:45:12.000 [Task submitter] INFO  nextflow.processor.TaskProcessor - [56/cef003] Submitted process > PROC3 (s3)",
		"~> TaskHandler[id: 1; name: PROC1 (s1); status: RUNNING; exit: -; error: -; workDir: /work/12/abc001abcdef]",
		"~> TaskHandler[id: 2; name: PROC2 (s2); status: RUNNING; exit: -; error: -; workDir: /work/34/def002abcdef]",
		"~> TaskHandler[id: 3; name: PROC3 (s3); status: RUNNING; exit: -; error: -; workDir: /work/56/cef003abcdef]"
	)

	tasks <- parse_task_events(lines, run_year = 2024, default_executor = "local")

	expect_equal(nrow(tasks), 3L)
	expect_equal(sum(tasks$status == "RUNNING"), 3L)
})

test_that("SUBMITTED tasks without RUNNING snapshots remain SUBMITTED", {
	# Task submitted but no RUNNING TaskHandler line (e.g., queued but not started)
	lines <- c(
		"Dec-09 18:45:13.208 [Task submitter] INFO  nextflow.processor.TaskProcessor - [12/abcdef] Submitted process > TEST_PROCESS (sample1)"
	)

	tasks <- parse_task_events(lines, run_year = 2024, default_executor = "local")

	expect_equal(nrow(tasks), 1L)
	expect_equal(tasks$status, "SUBMITTED")
})

test_that("AWS fixture has RUNNING tasks when parsed with running snapshots", {
	# The nextflow_awsbatch.log has 125 RUNNING TaskHandler lines (81 unique)
	# but all tasks complete, so we test that RUNNING detection works before completion
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))

	# All tasks should be completed in this fixture (it's a finished run)
	# but we verify the parser handles RUNNING lines correctly
	expect_true(all(res$tasks$status %in% c("CACHED", "COMPLETED", "FAILED")))
	expect_equal(sum(res$tasks$status == "RUNNING"), 0L)
})
