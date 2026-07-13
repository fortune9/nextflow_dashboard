# Exercises the four rule branches from design §3.1.1 across four fixtures.

.fx <- function(name) test_path("fixtures", name)

test_that("AWS fixture returns 'succeeded' via rule 2 despite failedCount==1", {
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))
	expect_equal(res$run_info$status, "succeeded")
	expect_equal(res$run_info$failed_count, 1L)
})

test_that("LOCAL fixture returns 'succeeded' via rule 2", {
	res <- parse_nextflow_log(.fx("nextflow_local.log"))
	expect_equal(res$run_info$status, "succeeded")
})

test_that("failed_no_marker.log returns 'failed' via rule 4", {
	res <- parse_nextflow_log(.fx("failed_no_marker.log"))
	expect_equal(res$run_info$status, "failed")
	expect_equal(res$run_info$failed_count, 1L)
})

test_that("running.log returns 'running' via rule 5", {
	res <- parse_nextflow_log(.fx("running.log"))
	expect_equal(res$run_info$status, "running")
	expect_true(is.na(res$run_info$end_time))
	expect_gt(nrow(res$tasks), 0L)
})
