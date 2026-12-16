## FireSense additions: the 'lm' event on forest / non-forest maps (`landscapeMap = "forest"`), for forest
## edge density. Kept apart from NRV_summary.R (FOR-CAST's code), whose postprocess_lm event calls
## fireSenseForestMetrics() instead of landscapeMetrics() only when `landscapeMap = "forest"`.
##
## landscapeMetrics() reads the vegetation-type maps and nrvtools::default_landscape_metrics(), both fixed, so
## this repeats its per-layer loop with the forest maps, `landscapeMetricFuns`, and the forest class as a
## landscape metric. The replicates run one after another (no `nrvWorkers`). If landscapeMetrics() takes the
## maps, `funList` and a transform of the raw rows as arguments upstream, this reduces to a call to it.

## The forest / non-forest maps of every replicate and of the current condition, then the landscape
## metrics of their forest class (`forest_<metric>`) per reporting layer, written as landscapeMetrics() writes
## its own: parquet aggregates, envelope CSVs and lm_nrvComparison.csv.
fireSenseForestMetrics <- function(sim) {
  if (!identical(P(sim)$landscapeMap, "forest")) {
    stop("fireSenseForestMetrics() is for landscapeMap = 'forest'", call. = FALSE)
  }
  ## year 0 from the replicate's own (unmasked) stand-age map, then the urban pixels left out as for the
  ## vegetation-type map (InitMulti())
  sam0 <- .repYearFile(mod$rep1Dir, P(sim)$simTimes[1], "standAgeMap", "tif",
                       padL = ceiling(log10(P(sim)$simTimes[2] + 1)))
  outRoot <- file.path(.ppRoot(sim), "_forestMaps")
  ff <- .fsBuildForestMaps(c(sam0, mod$sam), outRoot, P(sim)$fragmentationAgeThreshold, sim$studyAreaReporting)
  fnf0 <- ff[[1L]]
  urbanMask <- .urbanMask(sim$LandTypeCC_reporting)
  if (!is.null(urbanMask)) {
    fnf0 <- .maskCC(fnf0, urbanMask, file.path(outRoot, "_cc"))
  }
  fnfByRep <- .filesByRep(ff[-1L])
  mod$ppFiles <- c(mod$ppFiles, ff, fnf0)

  funList <- P(sim)$landscapeMetricFuns
  studyArea <- sf::st_as_sf(sim$studyAreaReporting)
  for (p in mod$rptPolyNames) {
    message(crayon::magenta("Calculating forest landscape metrics for", p, "..."))
    rptPoly <- sim$reportingPolygons[[p]]
    if (is(rptPoly, "Spatial")) {
      rptPoly <- sf::st_as_sf(rptPoly)
    } else if (is(rptPoly, "sf") && sf::st_geometry_type(rptPoly, by_geometry = FALSE) != "POLYGON") {
      rptPoly <- sf::st_collection_extract(rptPoly, "POLYGON")
    }
    rptPoly <- .cropToStudyArea(rptPoly, studyArea)
    rptPolyCol <- "Name"
    rptPoly <- rptPoly[!is.na(rptPoly[[rptPolyCol]]), ]
    if (nrow(rptPoly) == 0) next
    refCode <- LandWebUtils::refCodeFor("lm", p)
    refCodeCC <- paste0(refCode, "_CC")

    lmRaw <- function(fnf) {
      raw <- Cache(nrv_metrics_landscape, summaryPolys = rptPoly, polyCol = rptPolyCol, vtm = fnf,
                   funList = funList, .cacheExtra = file.info(fnf)[, c("size", "mtime")])
      .fsForestClassRows(raw)
    }
    mod[[refCodeCC]] <- suppressWarnings(
      .buildRepDataset(.nrvAggRoot(sim, refCodeCC), repIDs = "CC",
                       compute_fn = function(repID) lmRaw(fnf0), perReplicate = TRUE)
    )
    mod[[refCode]] <- .buildRepDataset(.nrvAggRoot(sim, refCode), repIDs = names(fnfByRep),
                                       compute_fn = function(repID) lmRaw(fnfByRep[[repID]]),
                                       perReplicate = TRUE)
    .writeNrvSummaryCSVs(sim, mod[[refCode]], refCode, p)
    .writeNrvSummaryCSVs(sim, mod[[refCodeCC]], refCodeCC, p)
    .writeNrvComparisonCSV(sim, mod[[refCode]], mod[[refCodeCC]], "lm", p)
    ## nrvtools has no title for the forest metrics; the current-condition figures read this one
    k <- paste("lm", p)
    if (!is.null(mod$nrvComparisons[[k]])) {
      mod$nrvComparisons[[k]]$label <- .fsForestMetricLabel(mod$nrvComparisons[[k]]$metric)
    }
  }
  invisible(sim)
}

## The title of a forest metric (`forest_<metric>`): forest edge density's or interior forest's, else the metric's name.
## Interior forest (`forest_cpland`, from lsm_c_cpland): forest more than one cell from non-forest and from the unit's
## boundary, as a share of the unit.
.fsForestMetricLabel <- function(metric) {
  labels <- c(forest_ed = "Forest edge density (m/ha)", forest_cpland = "Interior forest (% of area)")
  ifelse(metric %in% names(labels), labels[metric], metric)
}

## Forest / non-forest maps (`<outRoot>/<rep>/forestMap_year<YYYY>.tif`, the `<rep>/<prefix>_year<YYYY>`
## tail nrvtools labels its results from; 1 forest, 0 non-forest) from the stand-age maps `sam`
## (`<rep>/standAgeMap_year<YYYY>.tif`). Non-forest is an age below `ageThreshold`, or no age (no cohorts)
## inside `studyArea`; outside it is NA. `outRoot` is cleared first. Returns the new paths in the order of `sam`.
.fsBuildForestMaps <- function(sam, outRoot, ageThreshold, studyArea) {
  stopifnot(all(grepl("^standAgeMap_year[0-9]+\\.tif$", basename(sam))))
  out <- file.path(outRoot, basename(dirname(sam)), sub("^standAgeMap", "forestMap", basename(sam)))
  unlink(outRoot, recursive = TRUE)
  area <- terra::vect(sf::st_as_sf(studyArea))
  for (i in seq_along(sam)) {
    age <- terra::rast(sam[i])
    inside <- terra::rasterize(terra::project(area, age), age, field = 1)
    m <- terra::mask(terra::ifel(is.na(age), 0, age >= ageThreshold), inside)
    dir.create(dirname(out[i]), recursive = TRUE, showWarnings = FALSE)
    terra::writeRaster(m, out[i], datatype = "INT1U", overwrite = TRUE)
  }
  out
}

## The forest class (1) of the metrics computed on a forest / non-forest map, as landscape metrics named
## `forest_<metric>` (`forest_ed`, forest edge density): the class-1 rows of each metric of `raw`, a list of
## nrvtools::nrv_metrics_landscape()'s tables. landscapemetrics returns no class-1 row for a map x polygon
## without forest, so a polygon that has cells but no forest gets 0 for the metrics that are 0 without the
## class (edge density, class area, edge length, core area share); a missing row would drop its test from
## lm_nrvComparison.csv. A polygon with no cells has no rows at all.
.fsForestClassRows <- function(raw) {
  key <- c("rep", "time", "poly")
  zeroWithoutClass <- c("ed", "ca", "te", "cpland")
  lapply(raw, function(d) {
    forest <- d[d$class %in% 1, , drop = FALSE]
    if (nrow(d) && d$metric[1L] %in% zeroWithoutClass) {
      cells <- unique(d[, key, drop = FALSE])
      none <- cells[!do.call(paste, cells) %in% do.call(paste, forest[, key, drop = FALSE]), , drop = FALSE]
      if (nrow(none)) {
        zero <- cbind(d[rep(1L, nrow(none)), setdiff(names(d), c(key, "value")), drop = FALSE],
                      value = 0, none)
        forest <- rbind(forest, zero[, names(d), drop = FALSE])
      }
    }
    forest$level <- rep("landscape", nrow(forest))
    forest$class <- rep(NA_integer_, nrow(forest))
    forest$id <- rep(NA_integer_, nrow(forest))
    forest$metric <- rep_len(paste0("forest_", forest$metric), nrow(forest)) ## paste0() of nothing is "forest_"
    forest
  })
}
