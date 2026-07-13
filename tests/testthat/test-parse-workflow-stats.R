# WorkflowStats parsing — full named list on both fixtures. peakMemory
# stays chr; every *Count / peak* numeric is coerced to integer.

.fx <- function(name) test_path("fixtures", name)

test_that("parse_workflow_stats returns the AWS fixture values", {
	lines <- readLines(.fx("nextflow_awsbatch.log"), warn = FALSE)
	s <- parse_workflow_stats(lines)
	expect_equal(s$succeededCount, 186L)
	expect_equal(s$failedCount, 1L)
	expect_equal(s$cachedCount, 8L)
	expect_equal(s$ignoredCount, 0L)
	expect_equal(s$retriesCount, 1L)
	expect_equal(s$peakRunning, 24L)
	expect_equal(s$peakCpus, 218L)
	expect_equal(s$peakMemory, "856 GB")
	expect_type(s$peakMemory, "character")
})

test_that("parse_workflow_stats returns the LOCAL fixture values", {
	lines <- readLines(.fx("nextflow_local.log"), warn = FALSE)
	s <- parse_workflow_stats(lines)
	expect_equal(s$succeededCount, 16L)
	expect_equal(s$failedCount, 0L)
	expect_equal(s$cachedCount, 80L)
	expect_equal(s$retriesCount, 0L)
	expect_equal(s$peakRunning, 16L)
	expect_equal(s$peakCpus, 32L)
	expect_equal(s$peakMemory, "192 GB")
})

test_that("parse_workflow_stats returns NULL when the line is absent", {
	lines <- readLines(.fx("running.log"), warn = FALSE)
	expect_null(parse_workflow_stats(lines))
})
