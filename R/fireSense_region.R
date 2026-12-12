## FireSense additions: mode = "region", one NRV per unit of a reporting layer across several ELFs. Kept apart
## from NRV_summary.R (FOR-CAST's code), which has two hooks for it: the init branch of mode "region" calls
## fireSenseRegionInit(), and the postprocess_region event calls fireSenseRegionMetrics().
##
## A region is a reporting layer's units seen across several ELFs, e.g. the Ontario boreal ecoregions, which several
## ELFs share. Each ELF's 'multi' run (with the FireSense stand measures, R/fireSense_stand.R) reported its own piece
## of each unit, with units.csv; the pieces are combined here, replicate i with replicate i (every ELF's replicate i
## used the same climate years), into one table per unit and one for the whole layer. The ELFs' reporting areas
## overlap (each includes a buffer shared with its neighbours), so a pixel can be in several pieces. Each ELF's run
## weighs its units' pixels (`reportingWeights`, weights that add to 1 over the ELFs that cover a pixel): a piece's
## unit area, forested area and biomass are then weighted sums, its shares weighted shares, and the pieces add up to
## the unit. Reports without weights count the overlap twice.

## Init of mode = "region": the region event, then the module's postprocess event, which registers the files.
fireSenseRegionInit <- function(sim) {
  mod$ppFiles <- character(0) ## see .registerPostprocessOutputs()
  sim <- scheduleEvent(sim, end(sim), "NRV_summary", "postprocess_region", .last())
  sim <- scheduleEvent(sim, end(sim), "NRV_summary", "postprocess", .last())
  invisible(sim)
}

## mode = "region": the units of `regionLayer` in the ELF reports `regionFolders`, each combined across ELFs
## (.fsCombineStandParts()), with the tables and figures of a unit of one ELF (.fsStandZoneOutputs()), under
## <outputPath>/../postprocess/{csv,figures}/st/<regionLayer>/<unit>/, and the whole layer in
## <regionLayer>/<regionLayer>/. The landscape metrics that combine by area (forest edge density) go to
## csv/lm/<regionLayer>/lm_nrvComparison.csv.
fireSenseRegionMetrics <- function(sim) {
  layer <- P(sim)$regionLayer
  folders <- P(sim)$regionFolders
  if (anyNA(layer) || anyNA(folders)) stop("mode = 'region' needs `regionLayer` and `regionFolders`", call. = FALSE)
  sameCutOffs <- .fsRegionCheckCutOffs(folders)
  parts <- .fsRegionParts(folders, layer, P(sim)$regionUnits)
  if (!length(parts)) stop("No stand tables of layer '", layer, "' in the report folders", call. = FALSE)
  unitOf <- vapply(parts, `[[`, "", "unit")
  groups <- c(split(parts, factor(unitOf, unique(unitOf))), stats::setNames(list(parts), layer))
  lm <- list()
  pngs <- character(0)
  for (u in names(groups)) {
    ps <- groups[[u]]
    message("NRV_summary region: ", layer, " ", u, " from ", length(ps), " piece(s) of ",
            paste(unique(vapply(ps, `[[`, "", "elf")), collapse = ", "))
    stand <- lapply(ps, function(p) .fsReadStandPart(p$dir))
    if (!sameCutOffs) {
      stand <- lapply(stand, function(p) {
        p$series <- p$series[!.fsCutoffMetrics(p$series$metric), ]
        p$cc <- p$cc[!.fsCutoffMetrics(p$cc$metric), ]
        p
      })
    }
    comb <- .fsCombineStandParts(stand)
    comb$cc$time <- min(comb$series$time) ## where the figures draw the current condition
    pngs <- c(pngs, .fsStandZoneOutputs(sim, comb$series, comb$cc, layer, u, FALSE, .fsRecentWindow(sim),
                                        comb$weights))
    lm[[u]] <- .fsCombineLandscapeParts(
      Map(function(p, s) list(lm = if (!is.na(p$lm)) {
        d <- utils::read.csv(p$lm)
        d[.fsSafeName(d$poly) == p$unit, ]
      }, unitHa = s$unitHa), ps, stand), u, .nrvPeriod(sim))
  }
  env <- do.call(rbind, lapply(lm, `[[`, "env"))
  cc <- do.call(rbind, lapply(lm, `[[`, "cc"))
  if (!is.null(env) && nrow(env)) {
    cmp <- .nrvComparison(env, cc, .nrvPeriod(sim))
    cmp$tested <- .fsNrvTested(cmp)
    if (isTRUE(P(sim)$sofIndicators)) cmp$sofIndicator <- .fsSofIndicator(cmp$metric, layer)
    f <- file.path(.ppCsvDir(sim, "lm", layer), "lm_nrvComparison.csv")
    utils::write.csv(cmp, f, row.names = FALSE)
    mod$ppFiles <- c(mod$ppFiles, f)
  }
  invisible(registerOutputs(pngs, sim))
}

## What a stand-level metric is a share or total of, hence what weights it when pieces combine: a total is summed;
## the share of the unit area (forested, youngRecent, burnedRecent) is weighted by the piece's area; a species' share
## of the biomass by the piece's biomass (biomassTg); every other (age_, lead_, bigOld) is a share of the forested area.
.fsStandWeightKind <- function(metric) {
  ifelse(metric == "biomassTg", "sum",
  ifelse(metric %in% c("forested", "youngRecent", "burnedRecent"), "unitHa",
  ifelse(.fsIsBiomass(metric), "biomassTg", "forestedHa")))
}

## One piece of a unit: its stand tables in `dir` (csv/st/<layer>/<unit>/ of one ELF's report). As a list: `series`
## (rep, time, metric, value), `cc` (metric, value), `weights` (.fsUnitWeights()) and `unitHa`.
.fsReadStandPart <- function(dir) {
  f <- function(x) file.path(dir, x)
  if (!file.exists(f("units.csv"))) {
    stop("No units.csv in ", dir, ": this report was made before the stand tables stored their areas. ",
         "Rerun its nrvreport (NRV_summary >= the regional NRV) before combining it.", call. = FALSE)
  }
  w <- utils::read.csv(f("units.csv"), colClasses = c(rep = "character"))
  list(series = utils::read.csv(f("st.csv"))[c("rep", "time", "metric", "value")],
       cc = utils::read.csv(f("st_CC.csv"))[c("metric", "value")], weights = w, unitHa = w$unitHa[w$rep == "CC"])
}

## The pieces of the units of `layer` in the ELF report folders `folders`: a list of `unit`, `elf`, `dir` (its stand
## tables) and `lm` (its landscape-metric comparison file, or NA). A unit that fills a whole ELF has no folder of its
## own (.fsStandZones() leaves it out): its stand tables are the ELF's, csv/st/<ELF>/, and the layer's
## lm_nrvComparison.csv names it. `units` (NA: all) are the units wanted.
.fsRegionParts <- function(folders, layer, units = NA_character_) {
  parts <- list()
  for (f in folders) {
    csv <- file.path(f, "postprocess", "csv")
    lmFile <- file.path(csv, "lm", layer, "lm_nrvComparison.csv")
    lmFile <- if (file.exists(lmFile)) lmFile else NA_character_
    own <- basename(list.dirs(file.path(csv, "st", layer), recursive = FALSE))
    whole <- if (!is.na(lmFile)) setdiff(.fsSafeName(utils::read.csv(lmFile)$poly), own) else character(0)
    dirs <- c(stats::setNames(file.path(csv, "st", layer, own), own),
              stats::setNames(rep(file.path(csv, "st", basename(f)), length(whole)), whole))
    for (u in names(dirs)) {
      if (is.na(units[1L]) || u %in% units) {
        parts[[length(parts) + 1L]] <- list(unit = u, elf = basename(f), dir = dirs[[u]], lm = lmFile)
      }
    }
  }
  parts
}

## Whether the reports used one set of age-class cutoffs (the ageClassCutOffs line of each DONE.txt of the
## nrvreport; a report without one is not counted). When they differ (northern ELFs use 80% of the default), the
## age classes are not the same classes: say so, naming each report's cutoffs and the metrics left out.
.fsRegionCheckCutOffs <- function(folders) {
  cut <- vapply(file.path(folders, "DONE.txt"), function(f) {
    l <- if (file.exists(f)) grep("^ageClassCutOffs", readLines(f), value = TRUE) else character(0)
    if (length(l)) sub("^ageClassCutOffs\\s*", "", l[1L]) else NA_character_
  }, character(1))
  same <- length(unique(stats::na.omit(cut))) <= 1L
  if (!same) {
    message("NRV_summary region: the ELF reports use different age-class cutoffs (",
            paste0(basename(folders), ": ", cut, collapse = "; "), "); the metrics that depend on them are left out: ",
            "age_<class> and bigOld. Everything else is combined.")
  }
  same
}

## The metrics that depend on the age-class cutoffs: the age classes, and bigOld (the oldest class's lower cutoff)
.fsCutoffMetrics <- function(metric) grepl("^age_", metric) | metric == "bigOld"

## Combine the pieces `parts` (.fsReadStandPart()) of one unit, or of several units as the whole layer, into one:
## for each rep and time (and the current condition), each metric by its .fsStandWeightKind(). Only the reps and
## times all pieces have are combined. A type that leads nowhere in a piece is absent there and counts 0; a
## species' share of the biomass is kept only when every piece has it (each ELF keeps its own top species, so a
## missing one is unknown). Returns the combined `series`, `cc` and `weights`, as a piece.
.fsCombineStandParts <- function(parts) {
  long <- do.call(rbind, lapply(seq_along(parts), function(i) {
    p <- parts[[i]]
    d <- rbind(data.frame(p$series, isCC = FALSE),
               data.frame(rep = "CC", time = NA_real_, metric = p$cc$metric, value = p$cc$value, isCC = TRUE))
    d$part <- i
    d$key <- paste(d$rep, d$time)
    w <- p$weights[match(d$key, paste(p$weights$rep, p$weights$time)), ]
    d$unitHa <- w$unitHa
    d$forestedHa <- w$forestedHa
    bio <- d[d$metric == "biomassTg", ]
    d$biomassTg <- bio$value[match(d$key, bio$key)]
    d
  }))
  n <- length(parts)
  common <- function(x, by) names(which(rowSums(table(x, by) > 0) == n))
  keys <- common(long$key, long$part)
  if (!length(keys)) stop("The pieces have no rep and time in common", call. = FALSE)
  isBio <- .fsIsBiomass(long$metric)
  bio <- unique(long$metric[isBio])
  keepBio <- intersect(bio, common(long$metric[isBio], long$part[isBio]))
  if (length(setdiff(bio, keepBio))) {
    message("NRV_summary region: species shares not in every piece are left out: ",
            paste(setdiff(bio, keepBio), collapse = ", "))
  }
  long <- long[long$key %in% keys & (!.fsIsBiomass(long$metric) | long$metric %in% keepBio), ]

  pieces <- unique(long[c("part", "key", "unitHa", "forestedHa", "biomassTg")])
  den <- rowsum(pieces[c("unitHa", "forestedHa", "biomassTg")], pieces$key, na.rm = TRUE)
  kind <- .fsStandWeightKind(long$metric)
  wt <- ifelse(kind == "sum", 1, ifelse(kind == "unitHa", long$unitHa,
               ifelse(kind == "forestedHa", long$forestedHa, long$biomassTg)))
  id <- paste(long$key, long$metric, sep = "\r")
  out <- long[!duplicated(id), c("rep", "time", "metric", "isCC", "key")]
  out$value <- rowsum(long$value * wt, id)[paste(out$key, out$metric, sep = "\r"), 1L]
  k <- .fsStandWeightKind(out$metric)
  d <- ifelse(k == "sum", 1, den[cbind(out$key, ifelse(k == "sum", "unitHa", k))])
  out$value <- ifelse(d > 0, out$value / d, 0)

  series <- out[!out$isCC, ]
  series$rep <- as.integer(series$rep)
  series <- series[order(series$rep, series$time, series$metric), c("rep", "time", "metric", "value")]
  w <- out[!duplicated(out$key), c("rep", "time", "key")]
  list(series = series, cc = out[out$isCC, c("rep", "time", "metric", "value")],
       weights = data.frame(w[c("rep", "time")], unitHa = den[w$key, "unitHa"], forestedHa = den[w$key, "forestedHa"],
                            row.names = NULL))
}

## The forest edge density (the landscape metrics that are per hectare of the unit) of one unit from its pieces,
## each a list of `lm` (its rows of lm_nrvComparison.csv: poly, metric, lo, hi, mid, current) and `unitHa`: the mean
## of each of lo, hi, mid and current weighted by the pieces' areas. Only the current condition and the median are
## exact: the lo and hi of the pieces' replicates do not add, so they are approximate, and wider than the combined
## replicates'. Edges along ELF borders are in neither piece. Returns `env` (one time, in `period`) and `cc` as
## .nrvComparison() takes them.
.fsCombineLandscapeParts <- function(parts, unit, period) {
  m <- Reduce(intersect, lapply(parts, function(p) p$lm$metric))
  m <- intersect(m, "forest_ed")
  if (!length(m)) {
    return(NULL)
  }
  w <- vapply(parts, function(p) p$unitHa, numeric(1))
  mean_ <- function(col) vapply(m, function(x) {
    stats::weighted.mean(vapply(parts, function(p) p$lm[[col]][p$lm$metric == x], numeric(1)), w)
  }, numeric(1))
  list(env = data.frame(poly = unit, metric = m, time = max(period), mean = mean_("mid"), min = mean_("lo"),
                        max = mean_("hi")),
       cc = data.frame(poly = unit, metric = m, mean = mean_("current")))
}
