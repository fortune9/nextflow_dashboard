#' Strip ANSI escape sequences from a character vector
#'
#' Nextflow occasionally wraps status messages (e.g. task completion
#' lines) in ANSI color codes such as `\033[0;35m ... \033[0m`. This
#' helper removes any CSI (Control Sequence Introducer) escape
#' sequence — `ESC [ <params> <intermediate>* <final>` where the final
#' byte is any character in the range `@`–`~` — so downstream regex on
#' plain text does not need to account for coloring.
#'
#' Vectorized. `NA` inputs pass through as `NA`. Non-character input is
#' coerced with `as.character()`.
#'
#' @param x A character vector.
#' @return A character vector of the same length with ANSI CSI
#'   sequences removed.
#' @noRd
strip_ansi <- function(x) {
  if (length(x) == 0L) return(character(0))
  if (!is.character(x)) x <- as.character(x)
  # \033 == \x1b == ESC. Match ESC[ then any params/intermediates
  # (bytes 0x20-0x3F) followed by a final byte (0x40-0x7E).
  gsub("\033\\[[\x20-\x3f]*[\x40-\x7e]", "", x, perl = TRUE)
}
