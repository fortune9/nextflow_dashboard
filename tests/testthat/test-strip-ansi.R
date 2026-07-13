test_that("strip_ansi removes CSI sequences from a colored completion line", {
  colored <- "\033[0;35mtask completed\033[0m"
  expect_equal(strip_ansi(colored), "task completed")
})

test_that("strip_ansi is a no-op on plain strings", {
  plain <- "Nov-21 05:34:53.262 [main] DEBUG nextflow.Session - Session UUID: abc"
  expect_equal(strip_ansi(plain), plain)
})

test_that("strip_ansi handles bare reset and multiple codes on one line", {
  s <- "\033[m red \033[31mword\033[0m end"
  expect_equal(strip_ansi(s), " red word end")
})

test_that("strip_ansi is vectorized and preserves NA and length", {
  x <- c("\033[32mok\033[0m", NA_character_, "plain")
  out <- strip_ansi(x)
  expect_length(out, 3L)
  expect_equal(out[[1]], "ok")
  expect_true(is.na(out[[2]]))
  expect_equal(out[[3]], "plain")
})

test_that("strip_ansi returns character(0) on empty input", {
  expect_identical(strip_ansi(character(0)), character(0))
})
