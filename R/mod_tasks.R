# -----------------------------------------------------------------------------
# Tasks tab — filterable per-attempt table + task detail panel.
#
# Layout (design §5.3):
#   * Left sidebar: filters (status checkboxes, process/tag regex, exit
#     code radio, reset button).
#   * Main area: DT::datatable of the filtered tasks, single-row selection.
#   * Below the table: task-detail panel with core fields + a retry-history
#     sub-table showing every attempt sharing (process, tag).
#
# Invalid regex in filter inputs is caught with tryCatch; the table
# falls back to unfiltered rather than erroring, and an inline red
# message appears under the offending input.
# -----------------------------------------------------------------------------

# Columns shown in the main DT table (subset of tasks schema). The
# reserved-for-later columns are always hidden in v1.
.TASKS_TBL_COLS <- c(
	"task_id", "process", "tag", "status", "exit_code", "attempt",
	"submit_time", "duration_sec", "work_dir"
)

# Statuses that may appear in the parsed tibble. Order matches
# checkboxGroupInput display order.
.TASK_STATUSES <- c("SUBMITTED", "RUNNING", "COMPLETED", "FAILED",
					"CACHED", "ABORTED")

#' UI for the Tasks tab
#' @noRd
mod_tasks_ui <- function(id) {
	ns <- NS(id)
	bslib::layout_sidebar(
		sidebar = bslib::sidebar(
			title = "Filters",
			checkboxGroupInput(
				ns("status"), "Status",
				choices = .TASK_STATUSES,
				selected = .TASK_STATUSES
			),
			textInput(ns("process"), "Process (regex)", value = ""),
			div(style = "color:#c00; font-size:0.85em;",
				textOutput(ns("process_err"), inline = TRUE)),
			textInput(ns("tag"), "Tag (regex)", value = ""),
			div(style = "color:#c00; font-size:0.85em;",
				textOutput(ns("tag_err"), inline = TRUE)),
			radioButtons(
				ns("exit"), "Exit code",
				choices = c("All" = "all",
							"0 only" = "zero",
							"Non-zero only" = "nonzero"),
				selected = "all"
			),
			actionButton(ns("reset"), "Reset filters")
		),
		DT::dataTableOutput(ns("table")),
		conditionalPanel(
			condition = "output.detail_visible",
			ns = ns,
			bslib::card(
				bslib::card_header(
					"Task detail",
					actionButton(ns("detail_close"), "Close",
								 class = "btn-sm btn-outline-secondary float-end")
				),
				uiOutput(ns("detail"))
			)
		)
	)
}

#' Server for the Tasks tab
#' @param data reactive returning list(run_info, tasks)
#' @noRd
mod_tasks_server <- function(id, data) {
	moduleServer(id, function(input, output, session) {

		# Track regex compile-errors so we can show them inline AND
		# gracefully skip filtering on that column.
		process_err <- reactiveVal("")
		tag_err <- reactiveVal("")

		observeEvent(input$reset, {
			updateCheckboxGroupInput(session, "status", selected = .TASK_STATUSES)
			updateTextInput(session, "process", value = "")
			updateTextInput(session, "tag", value = "")
			updateRadioButtons(session, "exit", selected = "all")
		}, ignoreInit = TRUE)

		# Close button clears the table selection
		observeEvent(input$detail_close, {
			proxy <- DT::dataTableProxy("table")
			DT::selectRows(proxy, NULL)
		})

		# Output for conditionalPanel to control card visibility
		output$detail_visible <- reactive({
			!is.null(input$table_rows_selected) && length(input$table_rows_selected) > 0
		})
		outputOptions(output, "detail_visible", suspendWhenHidden = FALSE)

		# Filtered tasks tibble — feeds the DT and the retry-history subtable.
		filtered <- reactive({
			d <- data()
			if (is.null(d)) return(NULL)
			tasks <- d$tasks
			if (nrow(tasks) == 0L) return(tasks)

			# Status filter.
			sel <- input$status
			if (length(sel) > 0L) tasks <- tasks[tasks$status %in% sel, , drop = FALSE]

			# Regex filters — try compiling; fall back to unfiltered on error.
			apply_regex <- function(col, pat, err_setter) {
				if (!nzchar(pat)) { err_setter(""); return(rep(TRUE, nrow(tasks))) }
				tryCatch({
					keep <- grepl(pat, col, perl = TRUE)
					err_setter("")
					keep | is.na(col)   # keep NA rows visible; user filter is regex-only
				}, error = function(e) {
					err_setter(paste("invalid regex:", conditionMessage(e)))
					rep(TRUE, length(col))
				})
			}
			tasks <- tasks[apply_regex(tasks$process, input$process, process_err), , drop = FALSE]
			tasks <- tasks[apply_regex(tasks$tag, input$tag, tag_err), , drop = FALSE]

			# Exit code filter.
			tasks <- switch(input$exit,
				all = tasks,
				zero = tasks[!is.na(tasks$exit_code) & tasks$exit_code == 0L, , drop = FALSE],
				nonzero = tasks[!is.na(tasks$exit_code) & tasks$exit_code != 0L, , drop = FALSE]
			)
			tasks
		})

		output$process_err <- renderText(process_err())
		output$tag_err <- renderText(tag_err())

		output$table <- DT::renderDataTable({
			tasks <- filtered()
			if (is.null(tasks)) {
				# No data loaded at all
				return(DT::datatable(
					data.frame(Message = "No data loaded. Upload a log file to see tasks."),
					options = list(dom = "t"), rownames = FALSE
				))
			}
			if (nrow(tasks) == 0L) {
				# Data loaded but filters exclude everything
				d <- data()
				msg <- if (!is.null(d) && nrow(d$tasks) == 0L) {
					"No tasks found in the log."
				} else {
					"No tasks match the current filters."
				}
				return(DT::datatable(
					data.frame(Message = msg),
					options = list(dom = "t"), rownames = FALSE
				))
			}
			# Filter out all-NA columns (reserved-for-later fields in v1).
			view <- tasks[, .TASKS_TBL_COLS, drop = FALSE]
			# Nicer display: pre-format the timestamp + duration BEFORE dropping NA columns.
			view$submit_time <- format(view$submit_time, "%Y-%m-%d %H:%M:%S")
			view$duration_sec <- ifelse(is.na(view$duration_sec), "",
										sprintf("%.1f", view$duration_sec))
			view <- .drop_all_na_cols(view)
			DT::datatable(
				view,
				selection = "single",
				rownames = FALSE,
				options = list(
					pageLength = 25, scrollX = TRUE,
					columnDefs = list(list(
						targets = which(names(view) == "work_dir") - 1L,
						render = DT::JS(
							"function(data, type){",
							"  if (type !== 'display' || data == null) return data;",
							"  if (data.length < 60) return data;",
							"  return data.substr(0, 25) + '…' + data.substr(data.length - 25);",
							"}"
						)
					))
				)
			)
		}, server = TRUE)

		# Selected row across (filtered table, full-log tasks).
		selected_row <- reactive({
			tasks <- filtered()
			row <- input$table_rows_selected
			if (is.null(tasks) || length(row) == 0L) return(NULL)
			tasks[row, , drop = FALSE]
		})

		# Task detail panel: three outputs — a header, core fields, retry history.
		output$detail <- renderUI({
			ns <- session$ns
			sel <- selected_row()
			if (is.null(sel)) return(em("Select a row to see task details."))
			tagList(
				h5("Core fields"),
				DT::dataTableOutput(ns("detail_core")),
				h5("Retry history"),
				DT::dataTableOutput(ns("detail_history"))
			)
		})

		output$detail_core <- DT::renderDataTable({
			sel <- selected_row()
			if (is.null(sel)) return(NULL)
			core <- data.frame(
				field = c("task_id", "process", "tag", "status", "exit_code",
						  "attempt", "retried_from_task_id",
						  "submit_time", "complete_time", "duration_sec",
						  "work_dir", "aws_batch_job_id", "executor",
						  "error_message"),
				value = c(
					as.character(sel$task_id),
					sel$process, sel$tag, sel$status,
					as.character(sel$exit_code),
					as.character(sel$attempt),
					as.character(sel$retried_from_task_id),
					.fmt_time(sel$submit_time),
					.fmt_time(sel$complete_time),
					if (is.na(sel$duration_sec)) "—" else sprintf("%.1f s", sel$duration_sec),
					sel$work_dir, sel$aws_batch_job_id, sel$executor,
					sel$error_message
				),
				stringsAsFactors = FALSE
			)
			DT::datatable(core,
				options = list(dom = "t", paging = FALSE, searching = FALSE),
				rownames = FALSE, colnames = c("", ""))
		})

		output$detail_history <- DT::renderDataTable({
			sel <- selected_row()
			if (is.null(sel)) return(NULL)
			all_tasks <- data()$tasks
			hist <- all_tasks[
				all_tasks$process == sel$process &
					((is.na(all_tasks$tag) & is.na(sel$tag)) |
					 all_tasks$tag == sel$tag),
				c("attempt", "task_id", "status", "exit_code",
				  "submit_time", "complete_time", "error_message"),
				drop = FALSE
			]
			DT::datatable(hist,
				options = list(dom = "t", paging = FALSE, searching = FALSE),
				rownames = FALSE)
		})
	})
}

# --- helpers ---------------------------------------------------------------

# Drop columns where every value is NA — used to hide reserved-for-later
# trace columns that are filled with NA in v1.
.drop_all_na_cols <- function(df) {
	keep <- vapply(df, function(col) !all(is.na(col)), logical(1))
	df[, keep, drop = FALSE]
}

# Format POSIXct for display; NA → "—"
.fmt_time <- function(t) {
	if (is.null(t) || length(t) == 0L || is.na(t)) return("—")
	format(t, "%Y-%m-%d %H:%M:%S")
}
