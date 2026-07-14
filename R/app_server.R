#' The application server-side
#'
#' Wires the four modules together. The parsed run data lives in a
#' `reactiveVal` so both tabs read the same snapshot. Parsing is
#' triggered when the user clicks Parse button, or when Refresh
#' detects the source file has changed (by comparing mtime). Every
#' parser call is wrapped in tryCatch → modal on error (design §6).
#'
#' @param input,output,session Internal parameters for {shiny}.
#'   DO NOT REMOVE.
#' @import shiny
#' @noRd
app_server <- function(input, output, session) {
	src <- mod_source_server("source")
	rfr <- mod_refresh_server("refresh")

	# Shared parsed-data holder. NULL until Parse succeeds.
	parsed <- reactiveVal(NULL)

	# Track the last parsed file path and its mtime for smart refresh
	last_parsed_path <- NULL
	last_parsed_mtime <- NULL

	# Parse on Parse button click - always parse, no mtime check
	observeEvent(src$path(), {
		path <- src$path()
		if (is.null(path) || !nzchar(path) || !file.exists(path)) return()

		res <- tryCatch(
			parse_nextflow_log(path),
			error = function(e) {
				showModal(modalDialog(
					title = "Parser error",
					tags$pre(style = "white-space: pre-wrap;",
							 conditionMessage(e)),
					easyClose = TRUE
				))
				NULL
			}
		)
		if (!is.null(res)) {
			parsed(res)
			rfr$set_last_updated(Sys.time())
			# Track for future refresh checks
			last_parsed_path <<- path
			last_parsed_mtime <<- file.info(path)$mtime
		}
	}, ignoreInit = TRUE)

	# Smart refresh - only parse if file has changed since last parse
	observeEvent(rfr$trigger(), {
		# Check if we have a previously parsed source
		if (is.null(last_parsed_path)) {
			rfr$set_status("No source file loaded yet")
			return()
		}

		rfr$set_status("Checking for changes …")

		# Re-resolve the source to get the current file
		out <- tryCatch({
			resolve_source(
				mode = src$mode(),
				upload_path = src$upload_path(),
				upload_name = src$upload_name(),
				server_path = src$server_path(),
				s3_uri = src$s3_uri(),
				profile = src$profile()
			)
		}, error = function(e) {
			showModal(modalDialog(
				title = "Failed to refresh",
				tags$pre(style = "white-space: pre-wrap;",
						 conditionMessage(e)),
				easyClose = TRUE
			))
			NULL
		})

		if (is.null(out)) {
			rfr$set_status("")
			return()
		}

		new_path <- out$path
		if (!file.exists(new_path)) {
			rfr$set_status("Source file not found")
			return()
		}

		# Check if file has changed by comparing mtime
		new_mtime <- file.info(new_path)$mtime
		if (!is.null(last_parsed_mtime) && new_mtime <= last_parsed_mtime) {
			# File unchanged - skip parsing
			rfr$set_status("Source file unchanged, skipping parse")
			return()
		}

		# File has changed - parse it
		rfr$set_status("Parsing updated file …")
		res <- tryCatch(
			parse_nextflow_log(new_path),
			error = function(e) {
				showModal(modalDialog(
					title = "Parser error",
					tags$pre(style = "white-space: pre-wrap;",
							 conditionMessage(e)),
					easyClose = TRUE
				))
				NULL
			}
		)
		if (!is.null(res)) {
			parsed(res)
			rfr$set_last_updated(Sys.time())
			# Update tracking
			last_parsed_path <<- new_path
			last_parsed_mtime <<- new_mtime
			rfr$set_status(paste("Refreshed:", out$display_name))
		}
	}, ignoreInit = TRUE)

	# Wire the tabs to the same reactive snapshot.
	mod_overview_server("overview", reactive(parsed()))
	mod_tasks_server("tasks",       reactive(parsed()))
}
