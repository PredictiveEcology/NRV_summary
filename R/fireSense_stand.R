## FireSense additions: the stand-level measures of the `st` event as FireSense reports them. Kept apart from
## NRV_summary.R (FOR-CAST's code), whose postprocess_st event calls fireSenseStandMetrics() instead of
## standMetrics() only when `standGroupsCol` is set (NA by default).
##
## What differs from standMetrics():
## - cover types: `lead_<group>` is the share of the FORESTED area led by each cover type (`standGroupsCol` of
##   `sppEquiv` groups the leading species, e.g. Conifer, Deciduous, and Mixed), not each vegetation-type code's
##   share of all pixels (FOR-CAST #26);
## - `biomass_<species>`: each species' share of the tree biomass, the `standTopSpecies` largest kept;
## - with `sofIndicators`: `bigOld` (big-treed old forest), `youngRecent` and `burnedRecent` (the last
##   `recentFireYears` years), and a `sofIndicator` column;
## - the same tables and figures for each unit of each reporting layer (csv/st/<layer>/<unit>/), with units.csv,
##   the unit's area and forested area, that mode = "region" combines across ELFs (R/fireSense_region.R);
## - `reportingWeights`: a unit's pixels weighted by how much of each belongs to this ELF's report;
## - the `tested` and `order` columns of st_nrvComparison.csv, and nrvInside.csv (R/fireSense_nrvInside.R).
## It reads the same snapshots and writes the same files and figure names as standMetrics(), and sets
## mod$standSeries and the recorded "st" comparison the stability and cc events read.

## The `postprocess_st` event with the FireSense measures: st.csv, st_CC.csv, st_nrvComparison.csv and units.csv
## (csv/st/<studyArea>/, csv/st/<layer>/<unit>/) and the figures (figures/st/...).
fireSenseStandMetrics <- function(sim) {
  .clearFigDirs(sim, "st")
  sa <- .studyAreaLabel(sim)
  padL <- ceiling(log10(P(sim)$simTimes[2] + 1))
  ccYear <- P(sim)$simTimes[1]
  snaps <- .snapshotTable(mod$sam, mod$vtm, mod$pgm, mod$cd)
  ## the time since fire saved beside each snapshot's pixel group map (burnSummaries)
  snaps$tsf <- file.path(dirname(snaps$pgm), sub("^pixelGroupMap", "rstTimeSinceFire", basename(snaps$pgm)))
  cc <- data.frame(rep = "CC", time = ccYear, sam = mod$fsam0, vtm = mod$fvtm0,
                   pgm = .repYearFile(mod$rep1Dir, ccYear, "pixelGroupMap", "tif", .discoverOutputFiles(sim), padL),
                   cd = .cohortFile(mod$rep1Dir, ccYear, .yearFileName("cohortData", ccYear, "qs2", padL),
                                    files = mod$cohortFiles),
                   tsf = if (is.null(mod$ftsf0)) NA_character_ else mod$ftsf0)
  .checkCohortFile(cc$cd, "cannot take the stand-level measures of the current condition")
  pgm0 <- terra::rast(cc$pgm)
  pixelHa <- prod(terra::res(pgm0)) / 1e4
  cellW <- .fsCellWeights(sim$reportingWeights, pgm0)
  layers <- if (is.null(mod$fsStandPolyNames)) names(sim$reportingPolygons) else mod$fsStandPolyNames
  zones <- .fsStandZones(pgm0, sim$studyAreaReporting, sim$reportingPolygons[layers], sa, keepWhole = !is.null(cellW))
  saCells <- zones[[1L]]$cells
  ## the weights of a zone's pixels: those of a unit of a layer; the reporting area itself is not weighted
  zoneW <- function(z) if (is.null(cellW) || identical(z$layer, sa) && identical(z$poly, sa)) NULL else cellW[z$cells]

  ## each vegetation-type code (a species, or a reporting group when `sppEquivColReporting` is set) to its cover type
  coverMap <- unlist(lapply(stats::na.omit(c(P(sim)$sppEquivCol, P(sim)$sppEquivColReporting)), function(col) {
    LandWebUtils::sppEquiv_groups(sim$sppEquiv, col, P(sim)$standGroupsCol)$map
  }))
  read <- function(f) {
    list(sam = terra::values(terra::rast(f$sam), mat = FALSE),
         vtm = .fsCoverTypes(.vtmCodes(terra::rast(f$vtm)), coverMap),
         pgm = terra::values(terra::rast(f$pgm), mat = FALSE), cd = nrvtools::read_cohort_data(f$cd))
  }
  cc0 <- read(cc)
  ## the State of the Forest measures, only with `sofIndicators`
  sof <- isTRUE(P(sim)$sofIndicators)
  bigB <- if (sof) {
    .fsBigTreedThreshold(cc0$sam[saCells], cc0$pgm[saCells], cc0$cd, max(P(sim)$ageClassCutOffs),
                         P(sim)$bigTreedQuantile)
  } else NA_real_
  nRecent <- .fsRecentWindow(sim)
  ## burned within the window: simulated, from the time since fire; current, from the NBAC fires of `recentFireYears`
  useFire <- sof && !is.na(cc$tsf) && all(file.exists(c(cc$tsf, snaps$tsf)))
  if (sof && !useFire) {
    message("NRV_summary: no rstTimeSinceFire beside every snapshot (burnSummaries' output); ",
            "the stand-level measures have no burnedRecent")
  }
  burnCC <- if (useFire) {
    .fsRecentBurnCC(pgm0, terra::values(terra::rast(cc$tsf), mat = FALSE), P(sim)$recentFireYears, inputPath(sim))
  }

  rowsOf <- function(f, v, burn) {
    do.call(rbind, lapply(zones, function(z) {
      data.frame(layer = z$layer, poly = z$poly, rep = f$rep, time = f$time,
                 .fsStandRow(v$sam[z$cells], v$vtm[z$cells], v$pgm[z$cells], v$cd, pixelHa, P(sim)$ageClassCutOffs,
                             P(sim)$ageClasses, bigB, nRecent, if (!is.null(burn)) burn[z$cells], zoneW(z)))
    }))
  }
  series <- do.call(rbind, lapply(split(snaps, seq_len(nrow(snaps))), function(f) {
    burn <- if (useFire) {
      tsf <- terra::values(terra::rast(f$tsf), mat = FALSE)
      !is.na(tsf) & tsf < nRecent
    }
    rowsOf(f, read(f), burn)
  }))
  series$rep <- as.integer(sub("^\\D*", "", series$rep))
  ccRows <- rowsOf(cc, cc0, burnCC)
  if (!is.na(P(sim)$standTopSpecies)) {
    ## the species with most biomass in the current condition's reporting area; the others are dropped everywhere
    ccSA <- ccRows[ccRows$layer == sa & ccRows$poly == sa & .fsIsBiomass(ccRows$metric), ]
    keep <- LandWebUtils::top_species(stats::setNames(ccSA$value, ccSA$metric), P(sim)$standTopSpecies)
    series <- series[!.fsIsBiomass(series$metric) | series$metric %in% keep, ]
    ccRows <- ccRows[!.fsIsBiomass(ccRows$metric) | ccRows$metric %in% keep, ]
  }

  pngs <- character(0)
  for (z in zones) {
    isSA <- identical(z$layer, sa) && identical(z$poly, sa)
    in_z <- function(d) d[d$layer == z$layer & d$poly == z$poly, c("rep", "time", "metric", "value"), drop = FALSE]
    unitHa <- (if (is.null(zoneW(z))) length(z$cells) else sum(zoneW(z), na.rm = TRUE)) * pixelHa
    pngs <- c(pngs, .fsStandZoneOutputs(sim, in_z(series), in_z(ccRows), z$layer, z$poly, isSA, nRecent,
                                        .fsUnitWeights(in_z(series), in_z(ccRows), unitHa)))
  }
  .fsAnnotateComparisons(sim) ## nrvInside.csv and the lm tables' `tested` (R/fireSense_nrvInside.R)
  invisible(registerOutputs(pngs, sim))
}

## One snapshot, from the values of the pixels of a unit: `sam` stand age, `vtmCode` cover type, `pgm` pixel
## group; `cohortData` (B in g/m2) and the pixel area in ha. Returns metric, value: age_<class> (% of forested),
## forested (% of the area), biomassTg, lead_<cover type> (% of the forested area), biomass_<species> (% of the
## biomass of the forested pixels; none when `cohortData` has no `speciesCode`); with `bigTreedB` (g/m2), bigOld
## (% of forested: in the oldest class with B at least `bigTreedB`); with `recentYears`, youngRecent (% of the
## area: forest younger than that); with `recentBurn` (a logical per pixel), burnedRecent (% of the area).
## `w` (default NULL: 1 for every pixel) is a weight per pixel, 0 to 1 (`reportingWeights`): every count above is
## then the sum of the weights, so a share is the weighted share and the total biomass the weighted total.
.fsStandRow <- function(sam, vtmCode, pgm, cohortData, pixelHa, ageClassCutOffs, ageClasses,
                        bigTreedB = NA_real_, recentYears = NA_integer_, recentBurn = NULL, w = NULL) {
  w <- if (is.null(w)) rep(1, length(pgm)) else ifelse(is.na(w), 0, w)
  n <- function(x) sum(w[which(x)]) ## the (weighted) number of pixels where `x`
  nOf <- function(den) max(den, .Machine$double.eps)
  forest <- !is.na(sam) & !is.na(pgm) & pgm > 0
  ac <- cut(sam[forest], c(ageClassCutOffs, Inf), right = FALSE, labels = ageClasses)
  B <- .fsPixelB(pgm, cohortData)
  hasType <- !is.na(vtmCode)
  lead <- tapply(w[hasType], vtmCode[hasType], sum)
  bySpp <- .fsBiomassShares(pgm[forest], cohortData, w[forest])
  out <- data.frame(
    metric = c(paste0("age_", ageClasses), "forested", "biomassTg", paste0("lead_", names(lead)),
               if (length(bySpp)) paste0("biomass_", names(bySpp))),
    value = c(100 * as.numeric(tapply(w[forest], ac, sum, default = 0)) / nOf(n(forest)), 100 * n(forest) / nOf(sum(w)),
              ## the forested pixels only, as standMetrics(): the current condition's urban pixels have no stand age
              ## but keep the cohorts of the forest the simulation imputed there
              sum(w[forest] * B[forest], na.rm = TRUE) * 0.01 * pixelHa / 1e6, ## as .annualSeriesRow()
              100 * as.numeric(lead) / nOf(n(forest)), unname(bySpp))
  )
  extra <- c(
    if (!is.na(bigTreedB)) c(bigOld = 100 * n(forest & sam >= max(ageClassCutOffs) & B >= bigTreedB) / nOf(n(forest))),
    if (!is.na(recentYears)) c(youngRecent = 100 * n(forest & sam < recentYears) / nOf(sum(w))),
    if (!is.null(recentBurn)) c(burnedRecent = 100 * n(recentBurn) / nOf(sum(w)))
  )
  if (length(extra)) out <- rbind(out, data.frame(metric = names(extra), value = unname(extra)))
  out
}

## A species' share of the biomass (`biomass_<species code>`)
.fsIsBiomass <- function(metric) startsWith(metric, "biomass_")

## Where the pixels `pgm` and the cohorts of `cohortData` sit among its pixel groups (sorted once): `pixel` and
## `cohort` are indices into them (NA for a pixel group with no cohort, for `pixel`), `n` their number.
.fsPgLookup <- function(pgm, cohortData) {
  pg <- sort(unique(cohortData$pixelGroup))
  list(pixel = match(pgm, pg), cohort = match(cohortData$pixelGroup, pg), n = length(pg))
}

## The share (%) of the total biomass of pixels `pgm` (their pixel groups) that each species holds, named by
## species code (cohorts' B is g/m2, so a pixel group counts once per pixel; once per unit of the pixels' weights
## `w`, default 1). Empty without `cohortData$speciesCode`.
.fsBiomassShares <- function(pgm, cohortData, w = rep(1, length(pgm))) {
  if (!"speciesCode" %in% names(cohortData)) return(numeric(0))
  keep <- !is.na(pgm) & pgm > 0
  l <- .fsPgLookup(pgm[keep], cohortData)
  inGroup <- !is.na(l$pixel)
  nPixels <- numeric(l$n)
  byGroup <- rowsum(w[keep][inGroup], l$pixel[inGroup])
  nPixels[as.integer(rownames(byGroup))] <- byGroup[, 1L]
  w <- nPixels[l$cohort] * as.numeric(cohortData$B)
  b <- c(tapply(w, as.character(cohortData$speciesCode), sum))
  b <- b[!is.na(b)]
  100 * b[order(names(b))] / max(sum(b), .Machine$double.eps)
}

## The cover type of each vegetation-type code: `map` (named by code, from LandWebUtils::sppEquiv_groups()$map)
## gives its group; "Mixed" stays. A code in neither is left as it is, with a warning.
.fsCoverTypes <- function(vtmCode, map) {
  unmapped <- setdiff(unique(vtmCode[!is.na(vtmCode)]), c(names(map), "Mixed"))
  if (length(unmapped)) {
    warning("NRV_summary: no group for vegetation type(s) ", paste(unmapped, collapse = ", "),
            "; their cover type is the code itself.", call. = FALSE)
  }
  ifelse(vtmCode %in% names(map), map[vtmCode], vtmCode)
}

## The biomass (g/m2) of each pixel, from its pixel group's cohorts; NA for a pixel group with none
.fsPixelB <- function(pgm, cohortData) {
  l <- .fsPgLookup(pgm, cohortData)
  as.vector(rowsum(as.numeric(cohortData$B), l$cohort))[l$pixel]
}

## The biomass (g/m2) at quantile `q` of the forest pixels of age `oldAge` or more; NA when there are none
.fsBigTreedThreshold <- function(sam, pgm, cohortData, oldAge, q) {
  B <- .fsPixelB(pgm, cohortData)
  old <- !is.na(sam) & !is.na(pgm) & pgm > 0 & sam >= oldAge & !is.na(B)
  if (any(old)) unname(stats::quantile(B[old], q)) else NA_real_
}

## The number of years of the recent-disturbance measures (`youngRecent`, `burnedRecent`), NA without
## `sofIndicators`
.fsRecentWindow <- function(sim) {
  if (isTRUE(P(sim)$sofIndicators)) as.integer(diff(P(sim)$recentFireYears)) + 1L else NA_integer_
}

## The current condition of burnedRecent: the pixels of `pgm` inside an NBAC fire of the `years` window, among
## those with a time since fire (`tsf`, the saved year-0 map), as the simulated burned pixels are. NBAC is read by
## fireregimetools (FireSense installs it with burnSummaries); it is not in reqdPkgs.
.fsRecentBurnCC <- function(pgm, tsf, years, dest) {
  if (!requireNamespace("fireregimetools", quietly = TRUE)) {
    stop("NRV_summary: burnedRecent (sofIndicators) needs the fireregimetools package", call. = FALSE)
  }
  fetch <- getExportedValue("fireregimetools", "fetch_nbac_polys")
  fires <- fetch(pgm, fire_years = seq(years[1], years[2]), dest = dest)
  fires <- if (inherits(fires, "SpatVector")) fires else terra::vect(fires)
  burned <- seq_len(terra::ncell(pgm)) %in% .fsPolyCells(pgm, fires)
  burned & !is.na(tsf)
}

## The cells of raster `r` whose centres are in polygons `v` (projected to `r`'s CRS first)
.fsPolyCells <- function(r, v) {
  if (!nrow(v)) {
    return(integer(0))
  }
  which(!is.na(terra::values(terra::rasterize(terra::project(v, terra::crs(r)), r), mat = FALSE)))
}

## A unit name as a file or folder name
.fsSafeName <- function(x) gsub("[/\\]", "-", x)

## The weight of each pixel of `pgm` (a SpatRaster) from `weights`, a SpatRaster on the same grid
## (`reportingWeights`); NA is 0. NULL without weights.
.fsCellWeights <- function(weights, pgm) {
  if (is.null(weights)) {
    return(NULL)
  }
  if (!terra::compareGeom(weights, pgm, stopOnError = FALSE)) {
    stop("`reportingWeights` must be on the grid of `pixelGroupMap`", call. = FALSE)
  }
  w <- terra::values(weights, mat = FALSE)
  w[is.na(w)] <- 0
  pmin(pmax(w, 0), 1)
}

## The weights that combine a unit's stand tables with those of the same unit in other ELFs (mode = "region"):
## per rep and time (rep "CC", time NA: the current condition), the unit's area and its forested area in ha.
## `series` and `cc` have rep, time, metric, value; `forested` is the % of the unit area.
.fsUnitWeights <- function(series, cc, unitHa) {
  f <- rbind(series[series$metric == "forested", c("rep", "time", "value")],
             data.frame(rep = "CC", time = NA_real_, value = cc$value[cc$metric == "forested"]))
  data.frame(rep = f$rep, time = f$time, unitHa = unitHa, forestedHa = unitHa * f$value / 100)
}

## The units the stand-level measures are reported for: the reporting area itself (layer and unit `sa`), then
## each named unit (`Name`) of each reporting layer, as its pixels of `pgm` within the reporting area. A unit that
## has no pixel there is left out, and so is one that is the whole reporting area (an ELF layer of the ELF) unless
## `keepWhole` (with `reportingWeights`: the unit's weighted tables are not those of the reporting area).
.fsStandZones <- function(pgm, studyAreaReporting, layers, sa, keepWhole = FALSE) {
  saCells <- which(.reportingCells(pgm, studyAreaReporting))
  zones <- list(list(layer = sa, poly = sa, cells = saCells))
  for (l in names(layers)) {
    v <- .cropToStudyArea(layers[[l]], studyAreaReporting)
    v <- v[!is.na(v$Name), ]
    if (!nrow(v)) next
    v <- terra::vect(v)
    for (nm in sort(unique(v$Name))) {
      cells <- intersect(.fsPolyCells(pgm, v[v$Name == nm, ]), saCells)
      if (length(cells) && (keepWhole || !identical(cells, saCells))) {
        zones[[length(zones) + 1L]] <- list(layer = l, poly = nm, cells = cells)
      }
    }
  }
  zones
}

## The class a stand-level metric is about, for a legend where the axis says what is measured: the age class,
## the cover type or species (by `sppEquiv`'s EN_generic_full when it has one), or the measure itself.
.fsStandClass <- function(metric, sppEquiv = NULL, sppEquivCol = "LandR") {
  code <- sub("^(lead_|biomass_)", "", metric)
  sp <- .sppFullNames(code, sppEquiv, sppEquivCol)
  sp <- ifelse(is.na(sp), .vegTypeLabels(code), sp)
  ifelse(metric == "biomassTg", "Total tree biomass",
  ifelse(metric == "forested", "Forested",
  ifelse(metric == "bigOld", "Big-treed old",
  ifelse(metric == "youngRecent", "Young",
  ifelse(metric == "burnedRecent", "Burned",
  ifelse(grepl("^age_", metric), sub("^age_", "", metric), sp))))))
}

## Readable names of the stand-level metrics (the CSV labels, the overview panels)
.fsStandLabel <- function(metric, sppEquiv = NULL, sppEquivCol = "LandR", recentYears = 40L) {
  cls <- .fsStandClass(metric, sppEquiv, sppEquivCol)
  ifelse(metric == "biomassTg", "Total tree biomass (Tg)",
  ifelse(metric == "forested", "Forested share of the area (%)",
  ifelse(metric == "bigOld", "Big-treed old forest, share of forested area (%)",
  ifelse(metric == "youngRecent", sprintf("Forest younger than %d years, share of the area (%%)", recentYears),
  ifelse(metric == "burnedRecent", sprintf("Burned in the last %d years, share of the area (%%)", recentYears),
  ifelse(grepl("^age_", metric), paste0(cls, " forest, share of forested area (%)"),
  ifelse(.fsIsBiomass(metric), paste0(cls, ", share of biomass (%)"), cls)))))))
}

## Order of the stand-level rows: biomass, the age classes young to old, the big-treed old forest, the forested
## share, the recent disturbance, then the cover types and species.
.fsStandRank <- function(metric, ageClasses = NULL) {
  ord <- .ccAllAgeOrder(ageClasses)
  age <- match(sub("^age_", "", metric), ord, nomatch = length(ord) + 1L)
  ifelse(metric == "biomassTg", 1, ifelse(grepl("^age_", metric), 2 + age / (length(ord) + 2),
         ifelse(metric == "bigOld", 2.9, ifelse(metric == "forested", 3,
         ifelse(metric %in% c("burnedRecent", "youngRecent"), 3.5, 4)))))
}

## The position of each stand-level row (`metric`, `label`) in the order above, ties by label: 1, 2, ... (the
## `order` column of st_nrvComparison.csv)
.fsStandOrder <- function(metric, label, ageClasses = NULL) order(order(.fsStandRank(metric, ageClasses), label))

## The data of one figure per cover type and species (`lead_*` and `biomass_*` metrics that are above 0
## somewhere), for `.standSeriesPanels()`: the replicates' series, the current condition with its `position` from
## `cmp`, named by metric.
.fsSpeciesFigData <- function(series, ccRows, cmp, period, sa, sppEquiv = NULL, sppEquivCol = "LandR") {
  leadMax <- .leadMax(series, ccRows)
  m <- names(leadMax)[(grepl("^lead_", names(leadMax)) | .fsIsBiomass(names(leadMax))) & leadMax > 0]
  ccRows$position <- cmp$position[match(ccRows$metric, cmp$metric)]
  stats::setNames(lapply(m, function(x) {
    list(series = series[series$metric == x, , drop = FALSE], cc = ccRows[ccRows$metric == x, , drop = FALSE],
         period = period,
         ylab = if (.fsIsBiomass(x)) "Share of the tree biomass (%)" else "Share of the forested area (%)",
         title = paste(sa, "-", .fsStandClass(x, sppEquiv, sppEquivCol), if (.fsIsBiomass(x)) "biomass share"))
  }), m)
}

## The tables and figures of one unit's stand-level measures: `series` (rep, time, metric, value) and `cc` (the
## current condition, same columns). The reporting area (`isSA`) writes csv/st/<sa>/ and figures/st/<sa>/, with
## the cover-type and species figures, and is the unit the stability and cc events read; a unit of a reporting
## layer writes csv/st/<layer>/<unit>/ and figures/st/<layer>/<unit>/. `weights` (.fsUnitWeights()) is written
## beside them as units.csv. Returns the figure files.
.fsStandZoneOutputs <- function(sim, series, cc, layer, poly, isSA, recentYears, weights) {
  sub <- if (isSA) character(0) else .fsSafeName(poly)
  title <- if (isSA) poly else paste(layer, poly, sep = ": ")
  ageClasses <- P(sim)$ageClasses
  label <- function(m) .fsStandLabel(m, sim$sppEquiv, P(sim)$sppEquivCol, recentYears)
  cls <- function(m) .fsStandClass(m, sim$sppEquiv, P(sim)$sppEquivCol)
  series <- .fillAbsentMetrics(series, cc$metric)
  cc <- .fillAbsentMetrics(cc, series$metric)
  series$label <- label(series$metric)
  cc$label <- label(cc$metric)
  ## the legend lists the classes in the figure's order, not by name
  metrics <- unique(c(series$metric, cc$metric))
  lev <- unique(cls(metrics[order(.fsStandRank(metrics, ageClasses), label(metrics))]))
  series$class <- factor(cls(series$metric), lev)
  cc$class <- factor(cls(cc$metric), lev)

  env <- stats::aggregate(value ~ metric + time, series, function(v) c(mean = mean(v), min = min(v), max = max(v)))
  env <- data.frame(poly = poly, metric = env$metric, time = env$time, env$value)
  cmp <- .nrvComparison(env, data.frame(poly = poly, metric = cc$metric, mean = cc$value), .nrvPeriod(sim))
  cmp$label <- label(cmp$metric)
  if (isSA) {
    mod$standSeries <- series ## for the stability check, when it runs in the same run
    .recordComparison("st", cmp, poly) ## the columns of the module's own, which the cc event binds
  }
  cmp$tested <- .fsNrvTested(cmp)
  cmp <- cmp[c(setdiff(names(cmp), "label"), "label")] ## the column order of the earlier FireSense tables
  cmp$order <- .fsStandOrder(cmp$metric, cmp$label, ageClasses)
  if (isTRUE(P(sim)$sofIndicators)) cmp$sofIndicator <- .fsSofIndicator(cmp$metric, layer)

  d <- do.call(.ppCsvDir, c(list(sim, "st", layer), as.list(sub)))
  fs <- file.path(d, c("st.csv", "st_CC.csv", "st_nrvComparison.csv", "units.csv"))
  utils::write.csv(series[names(series) != "class"], fs[1], row.names = FALSE)
  utils::write.csv(cc[, c("metric", "label", "value")], fs[2], row.names = FALSE)
  utils::write.csv(cmp, fs[3], row.names = FALSE)
  utils::write.csv(weights, fs[4], row.names = FALSE)
  mod$ppFiles <- c(mod$ppFiles, fs)

  ## figures: age classes (and the big-treed old forest), recent disturbance, cover types (those leading at least
  ## 0.5% of the forested area in some snapshot), species biomass shares, total biomass
  figDir <- do.call(.ppFigDir, c(list(sim, "st", layer), as.list(sub)))
  save <- function(data, f, dir = figDir) {
    f <- file.path(dir, paste0(f, ".png"))
    ggplot2::ggsave(f, .standSeriesPanels(data), width = 9, height = 5, units = "in", device = ragg::agg_png)
    f
  }
  leadMax <- .leadMax(series, cc)
  groups <- list(
    age = list(m = c(paste0("age_", ageClasses), "bigOld"), ylab = "Share of forested area (%)",
               what = "forest age classes"),
    disturbance = list(m = c("burnedRecent", "youngRecent"), ylab = "Share of the area (%)",
                       what = paste("burned or younger than", recentYears, "years")),
    leading = list(m = names(leadMax)[grepl("^lead_", names(leadMax)) & leadMax >= 0.5],
                   ylab = "Share of the forested area (%)", what = "forest cover type"),
    speciesBiomass = list(m = names(leadMax)[.fsIsBiomass(names(leadMax)) & leadMax >= 0.5],
                          ylab = "Share of the tree biomass (%)", what = "species share of biomass"),
    biomass = list(m = "biomassTg", ylab = "Total tree biomass (Tg)", what = "tree biomass")
  )
  pngs <- character(0)
  for (g in names(groups)) {
    m <- intersect(groups[[g]]$m, series$metric)
    if (!length(m)) next
    pngs <- c(pngs, save(
      list(series = series[series$metric %in% m, ], cc = cc[cc$metric %in% m, ],
           period = .nrvPeriod(sim), title = paste(title, "-", groups[[g]]$what), ylab = groups[[g]]$ylab),
      paste0("stand_", g)
    ))
  }

  ## one figure per cover type (the mixed class too) and species: figures/st/<studyArea>/species/{lead,biomass}_<code>.png
  if (isSA) {
    spp <- .fsSpeciesFigData(series, cc, cmp, .nrvPeriod(sim), poly, sim$sppEquiv, P(sim)$sppEquivCol)
    for (m in names(spp)) {
      pngs <- c(pngs, save(spp[[m]], m, .ppFigDir(sim, "st", poly, "species")))
    }
  }

  ## where the current condition falls against the NRV, one panel per stand-level metric, in pages
  ov <- cmp[order(cmp$order), , drop = FALSE]
  ov$panel <- ov$label
  pages <- .ccOverviewPages(ov)
  for (pg in seq_along(pages)) {
    lay <- .ccOverviewLayout(length(unique(pages[[pg]]$panel)))
    f <- file.path(figDir, paste0("current_condition_overview_p", pg, ".png"))
    t <- .pageTitle(paste0("Current condition relative to the NRV: ", title), pg, length(pages))
    ggplot2::ggsave(f, .currentConditionOverview(pages[[pg]], title = t), width = lay$width, height = lay$height,
                    device = ragg::agg_png)
    pngs <- c(pngs, f)
  }
  pngs
}
