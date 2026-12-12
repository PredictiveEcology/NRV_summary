## FireSense additions: which NRV comparisons are tests, and how many fall inside the NRV range (nrvInside.csv),
## for fireSense_summary's ELF map. Kept apart from NRV_summary.R (FOR-CAST's code). Called at the end of
## fireSenseStandMetrics() (R/fireSense_stand.R): the lm event runs before the st event (both at the end of the
## run, in the order init schedules them, as the module's own cc event relies on), so the lm and st comparisons
## are both recorded (mod$nrvComparisons) by then.

## Whether each row of comparisons is a test of the current condition: a cover type that leads nowhere, or a
## species with no biomass, that is 0 in the current condition and in the NRV is not. The one definition of the
## rule, for nrvInside.csv and the `tested` column readers take it from.
.fsNrvTested <- function(cmp) {
  !((grepl("^lead_", cmp$metric) | startsWith(cmp$metric, "biomass_")) & cmp$current == 0 & cmp$hi == 0)
}

## Per polygon and analysis group, the tests (`tested` rows) of `cmp` (poly, group, position, tested) and how
## many fall inside the NRV range: poly, group, nTests, nInside, pctInside (100 * nInside / nTests).
.fsNrvInside <- function(cmp) {
  cmp <- cmp[cmp$tested, , drop = FALSE]
  key <- unique(cmp[c("poly", "group")])
  n <- function(f) {
    vapply(seq_len(nrow(key)), function(i) sum(f(cmp) & cmp$poly == key$poly[i] & cmp$group == key$group[i]),
           integer(1))
  }
  out <- data.frame(poly = key$poly, group = key$group, nTests = n(function(d) rep(TRUE, nrow(d))),
                    nInside = n(function(d) d$position == "inside"))
  out$pctInside <- 100 * out$nInside / out$nTests
  out
}

## csv/all/nrvInside.csv from the recorded comparisons of the reporting area's own layers (not the national
## ones), and the `tested` column (and, with `sofIndicators`, `sofIndicator`) added to each layer's
## lm_nrvComparison.csv. The st tables have both already (R/fireSense_stand.R).
.fsAnnotateComparisons <- function(sim) {
  for (layer in mod$rptPolyNames) {
    f <- file.path(.ppRoot(sim), "csv", "lm", layer, "lm_nrvComparison.csv")
    if (!file.exists(f)) next
    d <- utils::read.csv(f, stringsAsFactors = FALSE)
    d$tested <- .fsNrvTested(d)
    if (isTRUE(P(sim)$sofIndicators)) d$sofIndicator <- .fsSofIndicator(d$metric, layer)
    utils::write.csv(d, f, row.names = FALSE)
  }
  keep <- vapply(mod$nrvComparisons, function(d) !unique(d$layer) %in% P(sim)$nationalReportingLayers, logical(1))
  cmps <- mod$nrvComparisons[keep]
  if (!length(cmps)) {
    return(invisible())
  }
  cmp <- do.call(rbind, lapply(cmps, function(d) d[c("poly", "group", "metric", "current", "hi", "position")]))
  cmp$tested <- .fsNrvTested(cmp)
  f <- file.path(reproducible::checkPath(file.path(.ppRoot(sim), "csv", "all"), create = TRUE), "nrvInside.csv")
  utils::write.csv(.fsNrvInside(cmp), f, row.names = FALSE)
  mod$ppFiles <- c(mod$ppFiles, f)
  invisible(f)
}
