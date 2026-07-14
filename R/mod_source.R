# -----------------------------------------------------------------------------
# Source panel — upload or S3-URI input for a single .nextflow.log file.
#
# UI: a radio switches between two input modes:
#   * "upload" — fileInput accepting .log / .nextflow.log, max 200 MB.
#   * "s3"     — text input + AWS-profile selectInput populated from
#                ~/.aws/credentials (empty profile = paws default chain).
# A `Load` action button triggers resolve_source().
#
# Server contract: returns a `list(path = reactive())`. `path()` is
# NULL until Load is clicked; on click it emits the local file path,
# resolving S3 URIs through download_s3(). Errors bubble up as modals
# rendered by the caller (design §6).
# -----------------------------------------------------------------------------

#' UI for the Source panel
#' @noRd
mod_source_ui <- function(id) {
	ns <- NS(id)
	tagList(
		radioButtons(
			ns("mode"), "Source",
			choices = c("Upload file" = "upload", "Server path" = "server", "S3 URI" = "s3"),
			selected = "upload", inline = TRUE
		),
		conditionalPanel(
			condition = sprintf("input['%s'] == 'upload'", ns("mode")),
			fileInput(
				ns("file"), "Log file",
				accept = c(".log", ".nextflow.log", "text/plain"),
				# Shiny's default is 5 MB; design allows up to 200 MB.
				# The MB cap itself is enforced app-wide in run_app()
				# via options(shiny.maxRequestSize = 200 * 1024^2).
			)
		),
		conditionalPanel(
			condition = sprintf("input['%s'] == 'server'", ns("mode")),
			textInput(ns("server_path"), "File path",
					  placeholder = "/path/to/.nextflow.log")
		),
		conditionalPanel(
			condition = sprintf("input['%s'] == 's3'", ns("mode")),
			textInput(ns("s3_uri"), "S3 URI", placeholder = "s3://bucket/path/.nextflow.log"),
			selectInput(
				ns("profile"), "AWS profile",
				# empty string is the "no explicit profile" option — the
				# S3 utility then falls back to env vars / IAM role.
				choices = c("(default chain)" = ""), selected = ""
			)
		),
		actionButton(ns("load"), "Parse", class = "btn-primary"),
		# Status/error line, updated by the server.
		div(style = "margin-top: 6px; font-style: italic;",
			textOutput(ns("status")))
	)
}

#' Server for the Source panel
#'
#' @return List with reactive accessors for path, mode, and all source inputs
#'   needed for re-resolving on refresh. Each element can be called like a
#'   function to get its current value.
#' @noRd
mod_source_server <- function(id) {
	moduleServer(id, function(input, output, session) {
		ns <- session$ns

		# Populate AWS profile choices once at session start. We prepend
		# the "(default chain)" empty-string option so a user without a
		# ~/.aws/credentials file (or on an EC2 host with an IAM role)
		# still has a valid selection.
		profs <- tryCatch(list_aws_profiles(), error = function(e) character())
		updateSelectInput(session, "profile",
			choices = c("(default chain)" = "", stats::setNames(profs, profs)),
			selected = ""
		)

		path_rv <- reactiveVal(NULL)
		display_name_rv <- reactiveVal(NULL)
		status_rv <- reactiveVal("")

		observeEvent(input$load, {
			status_rv("Parsing …")
			out <- tryCatch({
				resolve_source(
					mode = input$mode,
					upload_path = input$file$datapath,
					upload_name = input$file$name,
					server_path = input$server_path,
					s3_uri = input$s3_uri,
					profile = input$profile
				)
			}, error = function(e) {
				showModal(modalDialog(
					title = "Failed to load log",
					conditionalMessage(e), easyClose = TRUE
				))
				NULL
			})
			# out is now a list(path, display_name), so store both
			path_rv(if (!is.null(out)) out$path else NULL)
			display_name_rv(if (!is.null(out)) out$display_name else NULL)
			status_rv(if (!is.null(out)) paste("Loaded:", out$display_name) else "")
		}, ignoreInit = TRUE)

		output$status <- renderText(status_rv())

		# Return reactive accessors - reactiveVals are already reactive,
		# but input values need to be wrapped in reactive()
		list(
			path = path_rv,
			display_name = display_name_rv,
			mode = reactive(input$mode),
			upload_path = reactive(input$file$datapath),
			upload_name = reactive(input$file$name),
			server_path = reactive(input$server_path),
			s3_uri = reactive(input$s3_uri),
			profile = reactive(input$profile),
			status = status_rv
		)
	})
}


# Format an error condition into a readable modal message. Kept
# in this file because it's specific to the source-panel modals.
conditionalMessage <- function(e) {
	msg <- conditionMessage(e)
	if (!nzchar(msg)) msg <- "Unknown error."
	tags$pre(style = "white-space: pre-wrap; word-break: break-word;", msg)
}
