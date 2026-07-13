# Dispatch that turns the Source-panel state into a local file path
# consumable by parse_nextflow_log(). Kept tiny on purpose: the modules
# do input validation, this file just picks a branch.

#' Resolve a Source-panel selection to a local file path
#'
#' @param mode        `"upload"` or `"s3"`.
#' @param upload_path Local path from `input$file$datapath` (upload
#'   mode).
#' @param s3_uri      `"s3://..."` URI (s3 mode).
#' @param profile     Optional AWS profile name; passed through to
#'   `download_s3()`. NULL / "" defers to env vars / IAM role.
#' @return A local file path suitable for `parse_nextflow_log()`.
#' @noRd
resolve_source <- function(mode, upload_path = NULL, s3_uri = NULL,
						   profile = NULL) {
	switch(mode,
		upload = {
			if (is.null(upload_path) || !nzchar(upload_path)) {
				stop("No file uploaded.")
			}
			upload_path
		},
		s3 = {
			if (is.null(s3_uri) || !nzchar(s3_uri)) {
				stop("No S3 URI provided.")
			}
			download_s3(s3_uri, profile = profile)
		},
		stop("Unknown source mode: ", mode)
	)
}
