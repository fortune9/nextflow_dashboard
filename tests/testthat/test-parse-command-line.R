# Golden expectations for parse_command_line() come from design §3.1.
# We feed the two `$>` command lines from the reference fixtures
# verbatim and assert every row (name, value, kind) in order.

test_that("parse_command_line tokenises the AWS reference $> line", {
	cmd <- paste(
		"nextflow run /home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf",
		"--genome hg38",
		"--samplesheet 's3:/s3-result-storage/example_projects/2026_RNAseq_project1/fastq/fastq_list_clean.csv'",
		"--outdir 's3:/s3-result-storage/example_projects/2026_RNAseq_project1'",
		"-profile batch",
		"--libtype SMARTseq_Pico_UMI",
		"-resume"
	)
	out <- parse_command_line(cmd)

	expect_equal(out$name, c(
		"nextflow", "subcommand", "script",
		"genome", "samplesheet", "outdir",
		"profile", "libtype", "resume"
	))
	expect_equal(out$kind, c(
		"positional", "positional", "positional",
		"param", "param", "param",
		"flag", "param", "flag"
	))
	expect_true(is.na(out$value[[1]]))
	expect_equal(out$value[[2]], "run")
	expect_equal(out$value[[3]], "/home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf")
	expect_equal(out$value[[4]], "hg38")
	expect_equal(out$value[[5]], "s3:/s3-result-storage/example_projects/2026_RNAseq_project1/fastq/fastq_list_clean.csv")
	expect_equal(out$value[[6]], "s3:/s3-result-storage/example_projects/2026_RNAseq_project1")
	expect_equal(out$value[[7]], "batch")
	expect_equal(out$value[[8]], "SMARTseq_Pico_UMI")
	expect_equal(out$value[[9]], "TRUE")
})

test_that("parse_command_line tokenises the LOCAL reference $> line", {
	cmd <- "nextflow run /home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf -profile test,docker -resume --outdir test_combine_star_results"
	out <- parse_command_line(cmd)
	expect_equal(out$name, c(
		"nextflow", "subcommand", "script", "profile", "resume", "outdir"
	))
	expect_equal(out$value[c(2, 3, 4, 5, 6)], c(
		"run",
		"/home/ubuntu/work/gitlab/rna_ngs_pipeline/main.nf",
		"test,docker",
		"TRUE",
		"test_combine_star_results"
	))
	expect_equal(out$kind, c(
		"positional", "positional", "positional", "flag", "flag", "param"
	))
})

test_that("parse_command_line returns empty tibble on NA / empty input", {
	empty <- parse_command_line(NA_character_)
	expect_s3_class(empty, "tbl_df")
	expect_equal(nrow(empty), 0L)
	expect_named(empty, c("name", "value", "kind"))
})
