#' The application User-Interface
#'
#' bslib::page_navbar shell with a persistent sidebar hosting the
#' Source + Refresh modules, and two navigable tabs: Overview and
#' Tasks. See design §5.
#'
#' @param request Internal parameter for `{shiny}`. DO NOT REMOVE.
#' @import shiny
#' @noRd
app_ui <- function(request) {
	tagList(
		golem_add_external_resources(),
		bslib::page_navbar(
			title = "Nextflow Dashboard",
			theme = bslib::bs_theme(version = 5),
			sidebar = bslib::sidebar(
				width = 320,
				bslib::card(
					bslib::card_header("Source"),
					mod_source_ui("source")
				),
				bslib::card(
					bslib::card_header("Refresh"),
					mod_refresh_ui("refresh")
				)
			),
			bslib::nav_panel("Overview", mod_overview_ui("overview")),
			bslib::nav_panel("Tasks",    mod_tasks_ui("tasks"))
		)
	)
}

#' Add external Resources to the Application
#'
#' Internally used by Golem to bundle static assets under
#' `inst/app/www/`.
#'
#' @import shiny
#' @importFrom golem add_resource_path activate_js favicon bundle_resources
#' @noRd
golem_add_external_resources <- function() {
	add_resource_path("www", app_sys("app/www"))
	tags$head(
		favicon(),
		bundle_resources(path = app_sys("app/www"),
						 app_title = "nextflowDashboard")
	)
}
