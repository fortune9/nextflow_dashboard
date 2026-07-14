# -----------------------------------------------------------------------------
# S3 fetch utility — pure R via paws.storage.
#
# The UI's `Load` action reaches this module when the user picks the
# S3-URI input mode. Four helpers:
#
#   * list_aws_profiles() enumerates profile names from ~/.aws/credentials
#     so the Source panel can populate its selectInput.
#   * parse_s3_uri()      splits an "s3://bucket/key..." URI into its
#     bucket + key parts (validation only, no I/O).
#   * s3_credentials_mode() decides which auth strategy applies right
#     now, so the UI can surface it and download_s3() can stay simple.
#   * download_s3()       fetches the object to a tempfile using the
#     resolved credentials and returns the local path.
#
# Credential resolution (design deviation, robustness): pass an explicit
# profile ONLY when the user supplied one. In every other case build
# paws.storage::s3() with no `credentials` config so paws walks its own
# discovery chain — AWS_ACCESS_KEY_ID env vars first, then IMDS
# (EC2 instance profile / IAM role). This means the app works on:
#   1. dev laptops using named profiles from ~/.aws/credentials
#   2. CI machines using AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY
#   3. EC2 / ECS hosts with an attached IAM role (no keys, no profile)
# without any code branches beyond the profile check.
#
# Errors bubble up unchanged so the calling Shiny observer can turn
# them into a modal (design §6).
# -----------------------------------------------------------------------------


#' List profile names from `~/.aws/credentials` and `~/.aws/config`
#'
#' Returns a character vector of profile names from both AWS
#' configuration files. In `~/.aws/config`, profiles are named
#' `[profile <name>]` except for `[default]`. This function handles
#' both conventions and returns a merged, deduplicated list.
#'
#' Missing or unreadable files are silently skipped. An empty vector
#' means no profiles are available.
#'
#' @noRd
list_aws_profiles <- function() {
	profiles <- character()

	# Read ~/.aws/credentials - section names are profile names directly
	creds_path <- path.expand("~/.aws/credentials")
	if (file.exists(creds_path)) {
		cfg <- tryCatch(ini::read.ini(creds_path), error = function(e) NULL)
		if (!is.null(cfg)) {
			profiles <- c(profiles, names(cfg))
		}
	}

	# Read ~/.aws/config - section names are [default] or [profile <name>]
	config_path <- path.expand("~/.aws/config")
	if (file.exists(config_path)) {
		cfg <- tryCatch(ini::read.ini(config_path), error = function(e) NULL)
		if (!is.null(cfg)) {
			section_names <- names(cfg)
			# Extract profile names: "default" stays as-is,
			# "profile staging" becomes "staging"
			for (section in section_names) {
				if (section == "default") {
					profiles <- c(profiles, "default")
				} else if (grepl("^profile ", section)) {
					# Extract the profile name after "profile "
					profile_name <- sub("^profile ", "", section)
					profiles <- c(profiles, profile_name)
				}
			}
		}
	}

	# Return unique, sorted profiles
	unique(sort(profiles))
}


#' Split an `s3://bucket/key` URI into its bucket + key parts
#'
#' Errors on any input that does not start with the `s3://` scheme,
#' has an empty bucket, or has no key. The parser is intentionally
#' strict — malformed URIs should surface early in the UI, not later
#' as an opaque paws error.
#'
#' @return `list(bucket = <chr>, key = <chr>)`
#' @noRd
parse_s3_uri <- function(uri) {
	if (length(uri) != 1L || is.na(uri) || !is.character(uri)) {
		stop("S3 URI must be a single non-NA character string.")
	}
	m <- stringr::str_match(uri, "^s3://([^/]+)/(.+)$")
	if (is.na(m[1L, 1L])) {
		stop("Invalid S3 URI (expected 's3://bucket/key'): ", uri)
	}
	list(bucket = m[1L, 2L], key = m[1L, 3L])
}


#' Decide which S3 credential mode is in effect
#'
#' Ordered check:
#'   1. Non-empty `profile`  → mode = "profile" (the argument wins).
#'   2. `AWS_ACCESS_KEY_ID` env var set → mode = "env".
#'   3. Otherwise               → mode = "default" (paws will try IMDS
#'      for an EC2 instance profile / IAM role).
#'
#' Returned as a list so the UI can display `mode` alongside a
#' human-readable `detail` string.
#'
#' @noRd
s3_credentials_mode <- function(profile = NULL) {
	if (!is.null(profile) && length(profile) == 1L &&
			!is.na(profile) && nzchar(profile)) {
		return(list(mode = "profile", detail = profile))
	}
	if (nzchar(Sys.getenv("AWS_ACCESS_KEY_ID"))) {
		return(list(mode = "env", detail = "AWS_ACCESS_KEY_ID"))
	}
	list(mode = "default", detail = "instance IAM role / default chain")
}


# Build a paws.storage::s3 client using the credential strategy above.
# Kept internal — callers use download_s3().
.s3_client <- function(profile = NULL) {
	mode <- s3_credentials_mode(profile)
	if (mode$mode == "profile") {
		paws.storage::s3(config = list(
			credentials = list(profile = profile)
		))
	} else {
		# env-var and IMDS/default both use paws' built-in discovery.
		paws.storage::s3()
	}
}


#' Download an S3 object to a local tempfile
#'
#' Credential resolution follows `s3_credentials_mode()`:
#' explicit profile → env vars → IMDS/IAM role. Only the profile path
#' consults `~/.aws/credentials`; the other paths rely on paws.storage's
#' own discovery chain.
#'
#' Errors (invalid URI, missing object, permission denied, network) all
#' propagate unchanged.
#'
#' @param uri     S3 URI, e.g. `"s3://bucket/path/.nextflow.log"`.
#' @param profile Optional AWS profile name. NULL / "" → use env vars
#'   or the default credential chain.
#' @return Local file path (`character(1)`).
#' @noRd
download_s3 <- function(uri, profile = NULL) {
	parts <- parse_s3_uri(uri)
	client <- .s3_client(profile)
	obj <- client$get_object(Bucket = parts$bucket, Key = parts$key)
	# `Body` is a raw vector; write verbatim. Preserve the source
	# extension so an inspector can tell what the file is.
	ext <- tools::file_ext(parts$key)
	suffix <- if (nzchar(ext)) paste0(".", ext) else ""
	dest <- tempfile(fileext = suffix)
	writeBin(obj$Body, dest)
	dest
}
