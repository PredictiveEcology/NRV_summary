## FireSense's additions live in R/fireSense_*.R, apart from FOR-CAST's code in NRV_summary.R.
## SpaDES.core evaluates R/*.R after NRV_summary.R into the same environment, so a function there
## with a name used in NRV_summary.R would silently replace it. These tests keep the two apart.

.definedFunctions <- function(file) {
  ex <- parse(file, keep.source = FALSE)
  nms <- vapply(ex, function(x) {
    if (is.call(x) && as.character(x[[1L]]) %in% c("<-", "=") && is.call(x[[3L]]) &&
          identical(x[[3L]][[1L]], as.name("function"))) as.character(x[[2L]]) else NA_character_
  }, character(1))
  nms[!is.na(nms)]
}

test_that("FireSense functions are prefixed and do not replace any in NRV_summary.R", {
  src <- moduleSources()
  skip_if_not(file.exists(src[1L]), "module source not found")
  fs <- src[-1L]
  skip_if(length(fs) == 0L, "no R/ files")
  expect_true(all(grepl("^fireSense_.*\\.R$", basename(fs))), label = "R/ file names start with fireSense_")
  main <- .definedFunctions(src[1L])
  ours <- unlist(lapply(fs, .definedFunctions))
  expect_true(all(grepl("^(\\.fs|fireSense)[A-Z]", ours)), label = paste(ours, collapse = ", "))
  expect_length(intersect(ours, main), 0L)
  expect_false(anyDuplicated(ours) > 0L)
})
