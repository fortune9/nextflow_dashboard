# -----------------------------------------------------------------------------
# Refresh controls — manual button + timer for periodic re-parsing.
#
# The design (§5.4) calls for a `Refresh now` button, a minute-scale
# interval slider (default 5, range 0.5–60), an auto-refresh checkbox,
# and a `Last updated: <ts>` label. The module owns the label but the
# app server decides *when* to update it by calling `set_last_updated()`.
#
# Server contract:
#   list(
#     trigger        = reactive()  # bumped on click OR timer tick
#     auto           = reactive()  # checkbox state
#     interval_min   = reactive()  # numeric minutes
#     set_last_updated = function(t)  # call after every successful parse
#   )
#
# The app server merges `trigger` with the source-panel path change to
# decide when to re-run the parser.
# -----------------------------------------------------------------------------

#' UI for the Refresh panel
#' @noRd
mod_refresh_ui <- function(id) {
	ns <- NS(id)
	tagList(
		actionButton(ns("refresh"), "Refresh now", icon = icon("rotate")),
		checkboxInput(ns("auto"), "Auto-refresh", value = FALSE),
		sliderInput(
			ns("interval"), "Interval (minutes)",
			min = 0.5, max = 60, value = 5, step = 0.5
		),
		div(style = "margin-top: 6px; font-size: 0.9em; color: #666;",
			textOutput(ns("last_updated"))),
		div(style = "margin-top: 6px; font-style: italic;",
			textOutput(ns("status")))
	)
}

#' Server for the Refresh panel
#' @noRd
mod_refresh_server <- function(id) {
	moduleServer(id, function(input, output, session) {
		last_rv <- reactiveVal(NULL)
		status_rv <- reactiveVal("")

		# Merge manual-refresh clicks with timer ticks into a single
		# "trigger" reactiveVal that the caller can observe.
		trigger_rv <- reactiveVal(0L)
		observeEvent(input$refresh, trigger_rv(trigger_rv() + 1L),
					 ignoreInit = TRUE)

		# invalidateLater emits NULL on every tick regardless of whether
		# `auto` is TRUE, so we gate it on `auto` inside the observer.
		observe({
			if (isTRUE(input$auto)) {
				invalidateLater(input$interval * 60 * 1000)
				# Bump the trigger from within the reactive context so
				# downstream observers on trigger() re-fire.
				isolate(trigger_rv(trigger_rv() + 1L))
			}
		})

		output$last_updated <- renderText({
			ts <- last_rv()
			if (is.null(ts)) "Last updated: —"
			else paste("Last updated:", format(ts, "%Y-%m-%d %H:%M:%S", usetz = TRUE))
		})

		output$status <- renderText(status_rv())

		list(
			trigger = reactive(trigger_rv()),
			auto = reactive(input$auto),
			interval_min = reactive(input$interval),
			set_last_updated = function(t) last_rv(t),
			set_status = function(msg) status_rv(msg)
		)
	})
}
