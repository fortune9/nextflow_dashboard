# Dispatch that turns the Source-panel state into a local file path
# consumable by parse_nextflow_log(). Kept tiny on purpose: the modules
# do input validation, this file just picks a branch.

#' Resolve a Source-panel selection to a local file path and display name
#'
#' @param mode        `"upload"`, `"server"`, or `"s3"`.
#' @param upload_path Local path from `input$file$datapath` (upload mode).
#'   This is the actual tempfile path where Shiny stored the upload.
#' @param upload_name Original filename from `input$file$name` (upload mode).
#'   This is the user's original filename, used for display purposes.
#' @param server_path File path on the server filesystem (server mode).
#' @param s3_uri      `"s3://..."` URI (s3 mode).
#' @param profile     Optional AWS profile name; passed through to
#'   `download_s3()`. NULL / "" defers to env vars / IAM role.
#' @return A list with two elements: `path` (local file path for parsing)
#'   and `display_name` (user-friendly filename to show in UI).
#' @noRd
resolve_source <- function(mode, upload_path = NULL, upload_name = NULL,
						   server_path = NULL, s3_uri = NULL, profile = NULL) {
	switch(mode,
		upload = {
			if (is.null(upload_path) || !nzchar(upload_path)) {
				stop("No file uploaded.")
			}
			# For upload mode: path is the tempfile, display_name is original filename
			list(
				path = upload_path,
				display_name = if (!is.null(upload_name) && nzchar(upload_name)) {
					upload_name
				} else {
					# Fallback to basename if name not provided (shouldn't happen)
					basename(upload_path)
				}
			)
		},
		server = {
			if (is.null(server_path) || !nzchar(server_path)) {
				stop("No server path provided.")
			}
			# Expand ~ to home directory
			server_path <- path.expand(server_path)
			if (!file.exists(server_path)) {
				stop("File not found on server: ", server_path)
			}
			# For server mode: use the path directly, display basename
			list(
				path = server_path,
				display_name = basename(server_path)
			)
		},
		s3 = {
			if (is.null(s3_uri) || !nzchar(s3_uri)) {
				stop("No S3 URI provided.")
			}
			# For S3 mode: download to tempfile, display the S3 key basename
			list(
				path = download_s3(s3_uri, profile = profile),
				display_name = basename(s3_uri)
			)
		},
		stop("Unknown source mode: ", mode)
	)
}
