# Golden counts for the LOCAL reference log (design §3.2).

.fx <- function(name) test_path("fixtures", name)

test_that("LOCAL fixture produces 96 rows split 80 CACHED / 16 COMPLETED", {
	res <- parse_nextflow_log(.fx("nextflow_local.log"))
	tasks <- res$tasks
	expect_equal(nrow(tasks), 96L)
	expect_equal(sum(tasks$status == "CACHED"), 80L)
	expect_equal(sum(tasks$status == "COMPLETED"), 16L)
	expect_equal(sum(tasks$status == "FAILED"), 0L)
	expect_equal(sum(!is.na(tasks$complete_time)), 16L)
	# every non-cached row is `local`; no AWS Batch job ids anywhere.
	expect_true(all(tasks$executor[tasks$status != "CACHED"] == "local"))
	expect_true(all(is.na(tasks$aws_batch_job_id)))
})
