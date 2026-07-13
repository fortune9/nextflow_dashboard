# running.log is the LOCAL fixture truncated before WorkflowStats and
# the success marker; parsing must not throw and must yield status
# "running", end_time NA, and non-zero tasks (design §4.3 robustness).

.fx <- function(name) test_path("fixtures", name)

test_that("parse_nextflow_log tolerates a truncated in-progress log", {
	expect_no_error({
		res <<- parse_nextflow_log(.fx("running.log"))
	})
	expect_equal(res$run_info$status, "running")
	expect_true(is.na(res$run_info$end_time))
	expect_gt(nrow(res$tasks), 0L)
})
