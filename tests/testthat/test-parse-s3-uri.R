# parse_s3_uri() has no I/O and is the only piece of the S3 utility we
# can unit-test hermetically. Everything else (download_s3, listing
# profiles) is exercised manually.

test_that("parse_s3_uri splits bucket and key", {
	out <- parse_s3_uri("s3://my-bucket/path/to/log.nextflow.log")
	expect_equal(out$bucket, "my-bucket")
	expect_equal(out$key, "path/to/log.nextflow.log")
})

test_that("parse_s3_uri handles keys with a single segment", {
	out <- parse_s3_uri("s3://bucket/key.log")
	expect_equal(out$bucket, "bucket")
	expect_equal(out$key, "key.log")
})

test_that("parse_s3_uri errors on non-s3 schemes", {
	expect_error(parse_s3_uri("https://example.com/file"),
				 "Invalid S3 URI")
	expect_error(parse_s3_uri("s3:/missing-slash/file"),
				 "Invalid S3 URI")
})

test_that("parse_s3_uri errors when the key is missing", {
	expect_error(parse_s3_uri("s3://bucket-only"), "Invalid S3 URI")
	expect_error(parse_s3_uri("s3://bucket-only/"), "Invalid S3 URI")
})

test_that("parse_s3_uri rejects NA / non-scalar / non-character input", {
	expect_error(parse_s3_uri(NA_character_))
	expect_error(parse_s3_uri(c("s3://a/b", "s3://c/d")))
	expect_error(parse_s3_uri(123L))
})

test_that("s3_credentials_mode picks profile when supplied", {
	withr::with_envvar(c(AWS_ACCESS_KEY_ID = ""), {
		out <- s3_credentials_mode("prod")
		expect_equal(out$mode, "profile")
		expect_equal(out$detail, "prod")
	})
})

test_that("s3_credentials_mode falls back to env vars when no profile", {
	withr::with_envvar(c(AWS_ACCESS_KEY_ID = "AKIAEXAMPLE"), {
		out <- s3_credentials_mode(NULL)
		expect_equal(out$mode, "env")
	})
	withr::with_envvar(c(AWS_ACCESS_KEY_ID = "AKIAEXAMPLE"), {
		out <- s3_credentials_mode("")
		expect_equal(out$mode, "env")
	})
})

test_that("s3_credentials_mode falls back to default chain last", {
	withr::with_envvar(c(AWS_ACCESS_KEY_ID = ""), {
		out <- s3_credentials_mode(NULL)
		expect_equal(out$mode, "default")
	})
})
