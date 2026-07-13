# Header assertions on both reference fixtures — literal values from
# design §3.1. bucket_dir is NA on the LOCAL fixture.

.fx <- function(name) test_path("fixtures", name)

test_that("parse_header extracts AWS fixture literals", {
	lines <- readLines(.fx("nextflow_awsbatch.log"), warn = FALSE)
	h <- parse_header(lines)
	expect_equal(h$session_uuid, "83f6bd40-8e1c-462a-ba8c-e9a6901e4e0a")
	expect_equal(h$run_name, "boring_mcclintock")
	expect_equal(h$nextflow_version, "25.10.0")
	expect_equal(h$profile, "batch")
	expect_equal(h$work_dir, "/opt/local_folder/nf-tmp")
	expect_equal(h$bucket_dir, "s3://s3-nxf-wdir")
	expect_length(h$config_files, 1L)
	expect_true(endsWith(h$config_files[[1]], "nextflow.config"))
	# start_time is still a raw line at this stage (parse_header returns
	# the first line so parse_nextflow_log can attach a year). Just make
	# sure the leading timestamp string is what we expect.
	expect_true(startsWith(h$start_time, "Nov-21 05:34:53.262"))
})

test_that("parse_header extracts LOCAL fixture literals", {
	lines <- readLines(.fx("nextflow_local.log"), warn = FALSE)
	h <- parse_header(lines)
	expect_equal(h$session_uuid, "6c80e61d-cf78-470d-a991-481597b6fbad")
	expect_equal(h$run_name, "maniac_celsius")
	expect_equal(h$nextflow_version, "25.10.0")
	expect_equal(h$profile, "test,docker")
	expect_equal(h$work_dir, "/home/ubuntu/work/temp/test_rna_pipeline/nf_work_test")
	expect_true(is.na(h$bucket_dir))
	expect_true(startsWith(h$start_time, "Dec-09 18:45:03.550"))
})
