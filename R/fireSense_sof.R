## FireSense additions: the national reporting layers and the State of the Forest (SoF) indicators.
## Kept apart from NRV_summary.R (FOR-CAST's code), which calls fireSenseInitMulti() once, after
## InitMulti(). With the defaults (no `nationalReportingLayers`, `sofIndicators = FALSE`) it does nothing.

## Mode "multi", after InitMulti(): add the national layers asked for to `sim$reportingPolygons`, so the
## landscape and patch metrics run on them too, except `standOnlyLayers`, which only the stand-level
## measures summarise (see R/fireSense_stand.R); and, with `sofIndicators`, write intact_extent.csv.
fireSenseInitMulti <- function(sim) {
  if (!P(sim)$landscapeMap %in% c("vegType", "forest")) {
    stop("landscapeMap must be 'vegType' or 'forest', not '", P(sim)$landscapeMap, "'", call. = FALSE)
  }
  national <- .fsNationalLayers(sim)
  if (length(national)) {
    ## replaced, not appended again, when the simList already has them (e.g. spades() run on a returned simList)
    sim$reportingPolygons <- c(sim$reportingPolygons[setdiff(names(sim$reportingPolygons), names(national))], national)
    mod$rptPolyNames <- setdiff(names(sim$reportingPolygons), intersect(names(national), P(sim)$standOnlyLayers))
  }
  ## every reporting layer gets the stand-level measures per unit
  mod$fsStandPolyNames <- names(sim$reportingPolygons)
  .fsIntactExtent(sim, national)
  invisible(sim)
}

## The national reporting layers asked for (`nationalReportingLayers`), from
## `LandWebUtils::nationalReportingLayers()`, clipped to `studyAreaReporting` in its CRS, as `sf`, named by layer.
.fsNationalLayers <- function(sim) {
  want <- P(sim)$nationalReportingLayers
  if (!length(want)) {
    return(list())
  }
  lyrs <- LandWebUtils::nationalReportingLayers()
  unknown <- setdiff(want, lyrs$NAME_SHORT)
  if (length(unknown)) {
    stop("NRV_summary: unknown nationalReportingLayers ", paste(sQuote(unknown), collapse = ", "),
         "; LandWebUtils::nationalReportingLayers() has ", paste(sQuote(lyrs$NAME_SHORT), collapse = ", "),
         call. = FALSE)
  }
  sar <- terra::vect(sf::st_as_sf(sim$studyAreaReporting))
  dest <- if (is.na(P(sim)$nationalReportingLayersPath)) inputPath(sim) else P(sim)$nationalReportingLayersPath
  rp <- LandWebUtils::buildReportingPolygons(sar, dest, targetCRS = terra::crs(sar),
                                             layers = lyrs[lyrs$NAME_SHORT %in% want, ])
  lapply(rp, sf::st_as_sf)
}

## The intact forest of each IFL year asked for (the national `Intact` layers: `Intact` 2025, `Intact2000`) in the
## reporting area: its area, its share of the reporting area, and the loss since the earliest of those years
## (SoF-2, primary forest). The loss is of land no longer intact, including landscapes split below the IFL size
## and width thresholds, not only forest cover lost. Written, with `sofIndicators`, to
## csv/sof/Intact/intact_extent.csv.
.fsIntactExtent <- function(sim, national) {
  want <- grep("^Intact", P(sim)$nationalReportingLayers, value = TRUE)
  if (!isTRUE(P(sim)$sofIndicators) || !length(want)) {
    return(invisible())
  }
  lyrs <- LandWebUtils::nationalReportingLayers()
  year <- as.integer(sub(".*IFL_([0-9]{4})\\.gpkg$", "\\1", lyrs$id[match(want, lyrs$NAME_SHORT)]))
  km2 <- function(x) sum(as.numeric(sf::st_area(x))) / 1e6
  ## a year with no intact forest in the reporting area has no layer
  area <- vapply(want, function(l) if (is.null(national[[l]])) 0 else km2(national[[l]]), numeric(1))
  d <- data.frame(layer = want, year = year, area_km2 = unname(area))
  d <- d[order(d$year), ]
  d$share_pct <- 100 * d$area_km2 / km2(sf::st_as_sf(sim$studyAreaReporting))
  d$loss_km2 <- d$area_km2[1] - d$area_km2
  d$loss_pct <- if (d$area_km2[1] > 0) 100 * d$loss_km2 / d$area_km2[1] else NA_real_
  f <- file.path(.ppCsvDir(sim, "sof", "Intact"), "intact_extent.csv")
  utils::write.csv(d, f, row.names = FALSE)
  mod$ppFiles <- c(mod$ppFiles, f)
  invisible(d)
}

## The indicators of "Measuring What Matters: State of the Forest (2026)" (stateoftheforest.ca) that the
## simulations speak to. By metric (old growth: the oldest of the default age classes and the big-treed old
## forest; boreal caribou: recent fire and young forest; carbon: tree biomass) and by reporting layer (the
## national `Intact`, `Intact2000`, `Protected` and `BorealCaribou` layers). "SoF-<n> <name>", several joined
## by "; ", or NA.
.fsSofIndicator <- function(metric, layer = "") {
  sofNames <- c(`SoF-1` = "old growth", `SoF-2` = "primary forest", `SoF-3` = "protected areas",
                `SoF-5` = "boreal caribou", `SoF-6` = "forest carbon")
  byMetric <- ifelse(metric %in% c("age_Old", "bigOld"), "SoF-1",
              ifelse(metric %in% c("burnedRecent", "youngRecent"), "SoF-5",
              ifelse(metric == "biomassTg", "SoF-6", NA_character_)))
  byLayer <- c(Intact = "SoF-2", Intact2000 = "SoF-2", Protected = "SoF-3", BorealCaribou = "SoF-5")[layer]
  vapply(byMetric, function(m) {
    k <- unique(stats::na.omit(c(m, byLayer)))
    if (length(k)) paste(k, sofNames[k], collapse = "; ") else NA_character_
  }, character(1), USE.NAMES = FALSE)
}
