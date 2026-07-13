# Golden counts and key rows for the AWS Batch reference log (§3.2).

.fx <- function(name) test_path("fixtures", name)

test_that("AWS fixture yields 8 CACHED + 186 COMPLETED + 1 FAILED", {
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))
	tasks <- res$tasks
	expect_equal(sum(tasks$status == "CACHED"), 8L)
	expect_equal(sum(tasks$status == "COMPLETED"), 186L)
	expect_equal(sum(tasks$status == "FAILED"), 1L)
})

test_that("AWS fixture flags task 187 as the OOM FAILED attempt", {
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))
	failed <- res$tasks[res$tasks$status == "FAILED", ]
	expect_equal(nrow(failed), 1L)
	expect_equal(failed$task_id, 187L)
	expect_equal(failed$exit_code, 137L)
	expect_true(startsWith(
		failed$error_message,
		"nextflow.exception.ProcessException: Essential container in task exited - OutOfMemoryError"
	))
})

test_that("AWS fixture links the retry (task 191) back to task 187", {
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))
	retries <- res$tasks[res$tasks$attempt == 2L, ]
	expect_equal(nrow(retries), 1L)
	expect_equal(retries$task_id, 191L)
	expect_equal(retries$retried_from_task_id, 187L)
	expect_equal(retries$work_dir, "s3://s3-nxf-wdir/2c/bcebade987520f720ace24f6955e94")
	expect_equal(retries$full_hash, "2c/bcebade987520f720ace24f6955e94")
})

test_that("every non-cached AWS row has an aws_batch_job_id set", {
	res <- parse_nextflow_log(.fx("nextflow_awsbatch.log"))
	non_cached <- res$tasks[res$tasks$status != "CACHED", ]
	expect_true(all(!is.na(non_cached$aws_batch_job_id)))
	expect_true(all(non_cached$executor == "awsbatch"))
})
