#' The application server-side
#'
#' Wires the four modules together. The parsed run data lives in a
#' `reactiveVal` so both tabs read the same snapshot. Re-parsing is
#' triggered whenever the source path changes OR the refresh module
#' pings its trigger reactive. Every parser call is wrapped in
#' tryCatch → modal on error (design §6).
#'
#' @param input,output,session Internal parameters for {shiny}.
#'   DO NOT REMOVE.
#' @import shiny
#' @noRd
app_server <- function(input, output, session) {
	src <- mod_source_server("source")
	rfr <- mod_refresh_server("refresh")

	# Shared parsed-data holder. NULL until Load succeeds.
	parsed <- reactiveVal(NULL)

	# Re-parse whenever the source path changes OR refresh trigger bumps.
	observe({
		path <- src$path()
		# Track refresh trigger so timer / button ticks re-fire this observer.
		rfr$trigger()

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
		}
	})

	# Wire the tabs to the same reactive snapshot.
	mod_overview_server("overview", reactive(parsed()))
	mod_tasks_server("tasks",       reactive(parsed()))
}
