# -----------------------------------------------------------------------------
# Overview tab — high-level run summary.
#
# Layout (design §5.2):
#   * Header cards       — run name, session UUID, status badge, times.
#   * Collapsible details — full command line + config files + profile.
#   * Workflow stats card — succeeded / failed / cached / ignored / retries.
#   * Peak resources card — peakRunning / peakCpus / peakMemory.
#   * Concurrent-tasks timeline plot (ggplotly).
#
# Data input is a `reactive` yielding `list(run_info, tasks)` from
# parse_nextflow_log(). All rendering handles the "no data yet" state
# by short-circuiting to a friendly message.
#
# The plot is intentionally the ONLY chart in v1 (§10 will add more).
# The tab uses natural vertical stacking so each card takes its natural height
# and the browser scrolls the whole page instead of individual cards.
# -----------------------------------------------------------------------------

#' UI for the Overview tab
#' @noRd
mod_overview_ui <- function(id) {
	ns <- NS(id)
	bslib::layout_column_wrap(
		width = 1,
		fill = FALSE, # allow cards to take their natural height
		heights_equal = "row", # allow cards to take their natural height
		# Row 1: header info + collapsible details.
		bslib::card(
			fill = FALSE,
			bslib::card_header("Run"),
			uiOutput(ns("header_cards"))
		),
		bslib::navset_card_tab(
			bslib::nav_panel("Command line",
				verbatimTextOutput(ns("command_line"))
			),
			bslib::nav_panel("Config",
				uiOutput(ns("config_ui"))
			),
			bslib::nav_panel("CLI args",
				DT::dataTableOutput(ns("cli_args_tbl"))
			)
		),
		# Row 2: two side-by-side cards for stats and peaks.
		bslib::layout_column_wrap(
			width = 1/2,
			fill = FALSE,
			bslib::card(
				bslib::card_header("Workflow stats"),
				uiOutput(ns("stats_cards"))
			),
			bslib::card(
				bslib::card_header("Peak resources"),
				uiOutput(ns("peak_cards"))
			)
		),
		# Row 3: timeline plot.
		bslib::card(
			fill = FALSE,
			bslib::card_header("Concurrent tasks over time"),
			plotly::plotlyOutput(ns("timeline"), height = "360px")
		)
	)
}

#' Server for the Overview tab
#' @param data A `reactive` returning `list(run_info, tasks)` or NULL.
#' @noRd
mod_overview_server <- function(id, data) {
	moduleServer(id, function(input, output, session) {

		# --- header cards -----------------------------------------------------
		output$header_cards <- renderUI({
			d <- data()
			if (is.null(d)) {
				return(div(
					style = "text-align: center; padding: 2rem; color: #666;",
					icon("file-alt", style = "font-size: 3em; margin-bottom: 1rem;"),
					h4("No data loaded"),
					p("Upload a Nextflow log file or provide an S3 URI to get started.")
				))
			}
			# Check for unknown status (failed/incomplete parse)
			if (identical(d$run_info$status, "unknown")) {
				return(div(style = "text-align: center; padding: 2rem; color: #dc3545;",
						   icon("exclamation-triangle", style = "font-size: 3em; margin-bottom: 1rem;"),
						   h4("Unable to parse log"), p("The log file may be incomplete or malformed.")))
			}
			ri <- d$run_info
			status_col <- switch(
				ri$status,
				succeeded = "success",
				failed = "danger",
				running = "info",
				"secondary"
			)
			tagList(
				bslib::layout_column_wrap(width = 1/4,
					.value_card("Run name", ri$run_name),
					.value_card("Status", ri$status, theme = status_col),
					.value_card("Nextflow", ri$nextflow_version),
					.value_card("Profile", ri$profile)
				),
				bslib::layout_column_wrap(width = 1/3, style = "margin-top: 8px;",
					.value_card("Start", .fmt_time(ri$start_time)),
					.value_card("End",   .fmt_time(ri$end_time)),
					.value_card("Duration", .fmt_duration(ri$start_time, ri$end_time))
				),
				div(style = "margin-top: 8px; font-family: monospace; font-size: 0.85em;",
					strong("Session UUID: "), ri$session_uuid)
			)
		})

		# --- command line + config --------------------------------------------
		output$command_line <- renderText({
			d <- data(); if (is.null(d)) return("")
			d$run_info$command_line %||% ""
		})
		output$config_ui <- renderUI({
			d <- data(); if (is.null(d)) return(em("No data loaded."))
			cfgs <- d$run_info$config_files[[1L]]
			if (length(cfgs) == 0L) return(em("No config files recorded."))
			tags$ul(lapply(cfgs, function(p) tags$li(tags$code(p))))
		})
		output$cli_args_tbl <- DT::renderDataTable({
			d <- data(); if (is.null(d)) return(NULL)
			DT::datatable(
				d$run_info$cli_args[[1L]],
				options = list(paging = FALSE, searching = FALSE, info = FALSE),
				rownames = FALSE
			)
		})

		# --- stats + peaks ----------------------------------------------------
		output$stats_cards <- renderUI({
			d <- data(); if (is.null(d)) return(em("No data loaded."))
			ri <- d$run_info
			bslib::layout_column_wrap(width = 1/3,
				.value_card("Succeeded", ri$succeeded_count),
				.value_card("Failed",    ri$failed_count),
				.value_card("Cached",    ri$cached_count),
				.value_card("Ignored",   ri$ignored_count),
				.value_card("Retries",   ri$retries_count),
				.value_card("Tasks",     nrow(d$tasks))
			)
		})
		output$peak_cards <- renderUI({
			d <- data(); if (is.null(d)) return(em("No data loaded."))
			ri <- d$run_info
			bslib::layout_column_wrap(width = 1/3,
				.value_card("Peak running", ri$peak_running),
				.value_card("Peak CPUs",    ri$peak_cpus),
				.value_card("Peak memory",  ri$peak_memory)
			)
		})

		# --- timeline plot ----------------------------------------------------
		output$timeline <- plotly::renderPlotly({
			d <- data()
			if (is.null(d) || nrow(d$tasks) == 0L) {
				# Empty plotly still needs a valid ggplot; render a blank.
				p <- ggplot2::ggplot() +
					ggplot2::annotate("text", x = 1, y = 1,
									  label = "No task data.") +
					ggplot2::theme_void()
				return(plotly::ggplotly(p))
			}
			tl <- .compute_concurrency(d$tasks)
			p <- ggplot2::ggplot(tl, ggplot2::aes(x = time, y = concurrent)) +
				ggplot2::geom_step(direction = "hv") +
				ggplot2::labs(x = NULL, y = "Concurrent tasks") +
				ggplot2::theme_minimal()
			plotly::ggplotly(p)
		})
	})
}


# --- helpers ---------------------------------------------------------------

# Small value card: a title + a large value. `theme` optional
# bootstrap colour name (e.g. "success", "danger").
.value_card <- function(title, value, theme = NULL) {
	value <- if (is.null(value) || (length(value) == 1L && is.na(value))) "—"
			 else as.character(value)
	cls <- if (is.null(theme)) "" else paste0("text-bg-", theme)
	bslib::card(class = cls,
		bslib::card_body(
			div(style = "font-size: 0.85em; opacity: 0.75;", title),
			div(style = "font-size: 1.4em; font-weight: 600;", value)
		)
	)
}

.fmt_time <- function(t) {
	if (is.null(t) || length(t) == 0L || is.na(t)) return("—")
	format(t, "%Y-%m-%d %H:%M:%S")
}

.fmt_duration <- function(t0, t1) {
	if (is.null(t0) || is.null(t1) || is.na(t0) || is.na(t1)) return("—")
	secs <- as.numeric(difftime(t1, t0, units = "secs"))
	if (secs < 60)   return(sprintf("%.0fs", secs))
	if (secs < 3600) return(sprintf("%.1fm", secs / 60))
	sprintf("%.2fh", secs / 3600)
}

# Compute concurrent-tasks step-function data from the tasks tibble.
# A task contributes +1 at submit_time and -1 at complete_time.
# Cached rows (no complete_time) are excluded — they never "ran".
# Returns a tibble(time, concurrent) sorted by time.
.compute_concurrency <- function(tasks) {
	starts <- tasks$submit_time[!is.na(tasks$submit_time) &
								!is.na(tasks$complete_time)]
	ends   <- tasks$complete_time[!is.na(tasks$complete_time)]
	if (length(starts) == 0L && length(ends) == 0L) {
		return(tibble::tibble(time = as.POSIXct(character()),
							  concurrent = integer()))
	}
	events <- tibble::tibble(
		time = c(starts, ends),
		delta = c(rep(1L, length(starts)), rep(-1L, length(ends)))
	)
	events <- events[order(events$time), , drop = FALSE]
	events$concurrent <- cumsum(events$delta)
	tibble::tibble(time = events$time, concurrent = events$concurrent)
}

# NULL-coalescing operator; used above for optional strings.
`%||%` <- function(a, b) if (is.null(a) || is.na(a)) b else a
