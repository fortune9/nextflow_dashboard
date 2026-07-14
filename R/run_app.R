#' Run the Shiny Application
#'
#' @param ... arguments to pass to golem_opts.
#' See `?golem::get_golem_options` for more details.
#' @inheritParams shiny::shinyApp
#'
#' @export
#' @importFrom shiny shinyApp
#' @importFrom golem with_golem_options
run_app <- function(
	onStart = NULL,
	options = list(),
	enableBookmarking = NULL,
	uiPattern = "/",
	...
) {
	# Design §5.1 allows uploads up to 200 MB (Shiny defaults to 5 MB).
	# Chain into any user-supplied onStart so we don't clobber caller
	# customisation.
	set_max_upload <- function() {
		options(shiny.maxRequestSize = 200 * 1024^2)
	}
	combined_on_start <- if (is.null(onStart)) set_max_upload else function() {
		set_max_upload(); onStart()
	}

	with_golem_options(
		app = shinyApp(
			ui = app_ui,
			server = app_server,
			onStart = combined_on_start,
			options = options,
			enableBookmarking = enableBookmarking,
			uiPattern = uiPattern
		),
		golem_opts = list(...)
	)
}
