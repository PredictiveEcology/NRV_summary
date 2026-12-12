## FireSense (R/fireSense_stand.R): the stand-level measures of the `st` event with `standGroupsCol` set.

fsFn <- function(name) moduleFn(name, new.env())
ageCut <- c(0, 40, 80, 120)
ageCls <- c("Young", "Immature", "Mature", "Old")

test_that("a snapshot's row: age classes of forest, forested share, cover as share of the forested area, biomass", {
  ## 6 reporting-area pixels: 4 forested (ages 10, 50, 90, 150), one with no age, one with pixel group 0
  sam <- c(10, 50, 90, 150, NA, 30)
  pgm <- c(1L, 1L, 2L, 2L, 3L, 0L)
  vtm <- c("Conifer", "Conifer", "Mixed", "Conifer", NA, NA)
  cd <- data.frame(pixelGroup = c(1L, 1L, 2L), B = c(100, 200, 1000)) ## g/m2: 300 in group 1, 1000 in group 2
  r <- fsFn(".fsStandRow")(sam, vtm, pgm, cd, pixelHa = 6.25, ageClassCutOffs = ageCut, ageClasses = ageCls)
  v <- setNames(r$value, r$metric)
  expect_equal(unname(v[paste0("age_", ageCls)]), rep(25, 4))
  expect_equal(v[["forested"]], 100 * 4 / 6)
  ## cover types are shares of the forested pixels (4)
  expect_equal(v[["lead_Conifer"]], 100 * 3 / 4)
  expect_equal(v[["lead_Mixed"]], 100 * 1 / 4)
  ## B over the pixels: 2 x 300 + 2 x 1000 g/m2, x 6.25 ha x 1e4 m2/ha, in Tg
  expect_equal(v[["biomassTg"]], (2 * 300 + 2 * 1000) * 6.25 * 1e4 / 1e12)
})

test_that("a snapshot's big-treed old, young and recently burned shares", {
  ## 4 forested pixels (ages 10, 50, 130, 150) of 5; old (>= 120): pixel groups 3 (B 500) and 4 (B 900)
  sam <- c(10, 50, 130, 150, NA)
  pgm <- c(1L, 2L, 3L, 4L, 0L)
  cd <- data.frame(pixelGroup = 1:4, B = c(100, 200, 500, 900))
  expect_equal(fsFn(".fsBigTreedThreshold")(sam, pgm, cd, oldAge = 120, q = 0.75), 800) ## of 500 and 900
  row <- fsFn(".fsStandRow")
  r <- row(sam, rep("Conifer", 5), pgm, cd, pixelHa = 6.25, ageClassCutOffs = ageCut, ageClasses = ageCls,
           bigTreedB = 800, recentYears = 40L, recentBurn = c(TRUE, FALSE, FALSE, FALSE, TRUE))
  v <- setNames(r$value, r$metric)
  expect_equal(v[["bigOld"]], 100 * 1 / 4)       ## of the forested
  expect_equal(v[["youngRecent"]], 100 * 1 / 5)  ## of the area
  expect_equal(v[["burnedRecent"]], 100 * 2 / 5) ## of the area
  r0 <- row(sam, rep("Conifer", 5), pgm, cd, 6.25, ageCut, ageCls)
  expect_false(any(c("bigOld", "youngRecent", "burnedRecent") %in% r0$metric))
})

test_that("one pixel-group lookup serves the biomass of a pixel and the share of a species", {
  cd <- data.frame(pixelGroup = c(3L, 3L, 7L), speciesCode = c("A", "B", "A"), B = c(10, 30, 60))
  expect_equal(fsFn(".fsPixelB")(c(3L, 7L, 9L, 3L), cd), c(40, 60, NA, 40))
  ## pixels: two of group 3 (A 20, B 60), one of group 7 (A 60): A 80, B 60 of 140; group 0 and NA are no forest
  expect_equal(fsFn(".fsBiomassShares")(c(3L, 3L, 7L, 0L, NA), cd), c(A = 100 * 80 / 140, B = 100 * 60 / 140))
})

test_that("cover types are the group of the leading species; Mixed stays and an unknown code warns", {
  eq <- data.table::data.table(LandR = c("Pice_mar", "Popu_tre"), Type = c("Conifer", "Deciduous"))
  map <- LandWebUtils::sppEquiv_groups(eq, "LandR", "Type")$map
  cover <- fsFn(".fsCoverTypes")
  expect_identical(cover(c("Pice_mar", "Popu_tre", "Mixed", NA), map), c("Conifer", "Deciduous", "Mixed", NA))
  expect_warning(r <- cover(c("Pice_mar", "Zzzz_zzz"), map), "no group for vegetation type.*Zzzz_zzz")
  expect_identical(r, c("Conifer", "Zzzz_zzz"))
})

test_that("the order is biomass, age classes young to old, big-treed old, forested, disturbance, then cover", {
  m <- c("lead_Conifer", "forested", "age_Old", "biomassTg", "age_Young", "bigOld", "youngRecent")
  expect_identical(m[order(fsFn(".fsStandOrder")(m, m))],
                   c("biomassTg", "age_Young", "age_Old", "bigOld", "forested", "youngRecent", "lead_Conifer"))
})

test_that("weighted pieces combine to the unit: weights per pixel and the unit's area", {
  r <- fsFn(".fsStandRow")(c(10, 130), c("Conifer", "Conifer"), 1:2, data.frame(pixelGroup = 1:2, B = 100), 6.25,
                           ageCut, ageCls, w = c(1, 0.5))
  v <- setNames(r$value, r$metric)
  expect_equal(v[["age_Young"]], 100 * 1 / 1.5)
  expect_equal(v[["biomassTg"]], 1.5 * 100 * 6.25e-8)
  s <- data.frame(rep = 1L, time = 0, metric = r$metric, value = r$value)
  w <- fsFn(".fsUnitWeights")(s, r, 1.5 * 6.25)
  expect_identical(w$rep, c("1", "CC"))
  expect_equal(w$forestedHa, rep(1.5 * 6.25, 2))
})

## ---- the event, run through SpaDES ----------------------------------------------------------------------
## 4 x 4 pixels of 6.25 ha, one pixel group each, two reps with snapshots at years 0 and 100; the left half is a
## `Protected` unit, `ELFlayer` the whole reporting area. Returns the postprocess folder.
fsStandRun <- function(params = list(), species = rep("Pice_mar", 16), objects = list(), env = parent.frame(),
                       events = c("init", "postprocess_st"),
                       sppEquiv = data.table::data.table(LandR = unique(species), Type = "Conifer")) {
  r0 <- terra::rast(nrows = 4, ncols = 4, xmin = 0, xmax = 1000, ymin = 0, ymax = 1000, crs = "EPSG:3978")
  out <- withr::local_tempdir(.local_envir = env)
  w <- function(vals, f, cat = FALSE) {
    r <- terra::setValues(r0, vals)
    if (cat) levels(r) <- data.frame(ID = seq_along(unique(species)), code = unique(species))
    terra::writeRaster(r, f, overwrite = TRUE)
    f
  }
  ages0 <- rep(c(150, 10, 60, 130), each = 4) ## rows: old, young, mature, old
  B <- c(100, 200, 300, 400, rep(50, 8), 500, 600, 700, 800)
  files <- character(0)
  for (rp in c("rep1", "rep2")) {
    d <- file.path(out, rp)
    dir.create(d)
    for (yr in c("000", "100")) {
      files <- c(files,
        w(1:16, file.path(d, paste0("pixelGroupMap_year", yr, ".tif"))),
        w(match(species, unique(species)), file.path(d, paste0("vegTypeMap_year", yr, ".tif")), cat = TRUE),
        w(if (yr == "000") ages0 else ages0 + 100, file.path(d, paste0("standAgeMap_year", yr, ".tif"))),
        ## year 0: no time since fire in pixel 1; year 100: the top row burned 10 years before
        w(if (yr == "000") c(NA, rep(50, 15)) else c(rep(10, 4), rep(200, 12)),
          file.path(d, paste0("rstTimeSinceFire_year", yr, ".tif"))))
      f <- file.path(d, paste0("cohortData_year", yr, ".qs2"))
      qs2::qs_save(data.table::data.table(pixelGroup = 1:16, speciesCode = species, B = B), f)
      files <- c(files, f)
    }
  }
  sq <- function(x1) sf::st_sf(Name = c(ELFlayer = "ELF", Protected = "Protected")[[x1]],
                               geometry = sf::st_as_sfc(sf::st_bbox(c(xmin = 0, ymin = 0, ymax = 1000,
                                 xmax = if (x1 == "ELFlayer") 1000 else 500), crs = 3978)))
  sim <- SpaDES.core::simInit(
    times = list(start = 0, end = 100),
    params = list(NRV_summary = utils::modifyList(
      list(mode = "multi", reps = 1:2, .plots = "png", .studyAreaName = "ELF", postprocessEvents = "st",
           simTimes = c(0, 100), summaryPeriod = c(0L, 100L), summaryInterval = 100L, timeSeriesTimes = 1:2,
           nrvWindow = 0.5, standGroupsCol = "Type"),
      params)),
    modules = moduleName,
    paths = list(modulePath = modulePath, outputPath = file.path(out, "mainSim"),
                 cachePath = file.path(out, "cache"), inputPath = file.path(out, "in")),
    objects = c(list(outputsDF = data.frame(file = files),
                     reportingPolygons = list(ELFlayer = sq("ELFlayer"), Protected = sq("Protected")),
                     studyAreaReporting = sq("ELFlayer"), sppEquiv = sppEquiv), objects)
  )
  suppressWarnings(SpaDES.core::spades(sim, events = list(NRV_summary = events), debug = FALSE))
  file.path(out, "postprocess")
}

nbacTopLeft <- function(study_area, fire_years, dest, ...) {
  ## one fire over the top-left two pixels (pixel 1 has no time since fire, so only pixel 2 counts)
  terra::vect("POLYGON ((0 750, 500 750, 500 1000, 0 1000, 0 750))", crs = "EPSG:3978")
}
readSt <- function(pp, ...) utils::read.csv(file.path(pp, "csv", "st", ...))
byMetric <- function(d) setNames(d$value, d$metric)

test_that("the event reports the reporting area and each unit of each layer, with the SoF measures", {
  testthat::local_mocked_bindings(fetch_nbac_polys = nbacTopLeft, .package = "fireregimetools")
  pp <- fsStandRun(list(sofIndicators = TRUE))
  ## the reporting area: old is 8 of 16 pixels; the threshold is the 0.75 quantile of their B (625)
  ccSA <- byMetric(readSt(pp, "ELF", "st_CC.csv"))
  expect_equal(ccSA[["bigOld"]], 100 * 2 / 16)       ## B 700 and 800
  expect_equal(ccSA[["youngRecent"]], 100 * 4 / 16)  ## the age-10 row
  expect_equal(ccSA[["burnedRecent"]], 100 * 1 / 16) ## NBAC pixel 2
  ## the protected half: pixels 1, 2, 5, 6, 9, 10, 13, 14
  ccP <- byMetric(readSt(pp, "Protected", "Protected", "st_CC.csv"))
  expect_equal(ccP[["bigOld"]], 0)
  expect_equal(ccP[["youngRecent"]], 100 * 2 / 8)
  expect_equal(ccP[["burnedRecent"]], 100 * 1 / 8)
  s <- readSt(pp, "Protected", "Protected", "st.csv")
  expect_equal(unique(s$value[s$metric == "burnedRecent" & s$time == 100]), 100 * 2 / 8) ## year 100: the top row
  w <- readSt(pp, "Protected", "Protected", "units.csv")
  expect_equal(w$unitHa, rep(8 * 6.25, nrow(w)))
  expect_equal(w$forestedHa[w$rep == "CC"], 8 * 6.25)
  expect_equal(readSt(pp, "ELF", "units.csv")$unitHa[1], 16 * 6.25)
  ## the layer that is the reporting area itself is not reported again
  expect_false(dir.exists(file.path(pp, "csv", "st", "ELFlayer")))
  cmp <- readSt(pp, "Protected", "Protected", "st_nrvComparison.csv")
  expect_identical(cmp$sofIndicator[cmp$metric == "bigOld"], "SoF-1 old growth; SoF-3 protected areas")
  expect_true("order" %in% names(cmp))
  expect_true(file.exists(file.path(pp, "figures", "st", "Protected", "Protected", "current_condition_overview_p1.png")))
  expect_true(file.exists(file.path(pp, "figures", "st", "ELF", "stand_disturbance.png")))
})

test_that("without sofIndicators: cover by group, species as biomass shares, no SoF measure or fetch", {
  testthat::local_mocked_bindings(fetch_nbac_polys = function(...) stop("NBAC fetched"), .package = "fireregimetools")
  pp <- fsStandRun()
  cc <- readSt(pp, "ELF", "st_CC.csv")
  expect_setequal(cc$metric, c(paste0("age_", ageCls), "forested", "biomassTg", "lead_Conifer", "biomass_Pice_mar"))
  cmp <- readSt(pp, "ELF", "st_nrvComparison.csv")
  expect_false("sofIndicator" %in% names(cmp))
  figs <- list.files(file.path(pp, "figures", "st", "ELF"))
  expect_false("stand_disturbance.png" %in% figs)
  expect_true(all(c("stand_age.png", "stand_leading.png", "stand_speciesBiomass.png") %in% figs))
})

test_that("species are shares of the biomass; standTopSpecies keeps those with the most biomass today", {
  spp <- c(rep("Pice_mar", 6), rep("Pinu_con", 4), rep("Popu_tre", 3), rep("Betu_pap", 2), "Pice_gla")
  eq <- data.table::data.table(LandR = c("Pice_mar", "Pinu_con", "Popu_tre", "Betu_pap", "Pice_gla"),
                               Type = c("Conifer", "Conifer", "Deciduous", "Deciduous", "Conifer"))
  B <- c(100, 200, 300, 400, rep(50, 8), 500, 600, 700, 800)
  v <- byMetric(readSt(fsStandRun(list(standTopSpecies = NA_integer_), species = spp, sppEquiv = eq), "ELF", "st_CC.csv"))
  expect_equal(v[["lead_Conifer"]], 100 * 11 / 16)
  expect_equal(v[["lead_Deciduous"]], 100 * 5 / 16)
  b <- tapply(B, spp, sum)
  expect_equal(v[paste0("biomass_", names(b))], setNames(100 * as.numeric(b) / sum(b), paste0("biomass_", names(b))))
  v3 <- byMetric(readSt(fsStandRun(species = spp, sppEquiv = eq), "ELF", "st_CC.csv"))
  top <- paste0("biomass_", names(sort(b, decreasing = TRUE))[1:3])
  expect_setequal(names(v3)[grepl("^biomass_", names(v3))], top)
})

test_that("with reportingWeights a unit's area, shares and biomass are weighted; the reporting area is not", {
  testthat::local_mocked_bindings(fetch_nbac_polys = nbacTopLeft, .package = "fireregimetools")
  ## weights by row (row 1 on top): 0.2, 0.6, 1, 0.4 in every column
  rw <- terra::rast(nrows = 4, ncols = 4, xmin = 0, xmax = 1000, ymin = 0, ymax = 1000, crs = "EPSG:3978",
                    vals = rep(c(0.2, 0.6, 1, 0.4), each = 4))
  pp <- fsStandRun(list(sofIndicators = TRUE), objects = list(reportingWeights = rw))
  w <- readSt(pp, "Protected", "Protected", "units.csv")
  expect_equal(w$unitHa, rep(2 * 2.2 * 6.25, nrow(w)))
  ccP <- byMetric(readSt(pp, "Protected", "Protected", "st_CC.csv"))
  expect_equal(ccP[["youngRecent"]], 100 * 2 * 0.6 / (2 * 2.2)) ## the age-10 row is row 2
  expect_equal(ccP[["biomassTg"]], sum(c(100 + 200, 50 + 50, 50 + 50, 500 + 600) * c(0.2, 0.6, 1, 0.4)) * 6.25e-8)
  expect_equal(readSt(pp, "ELF", "units.csv")$unitHa[1], 16 * 6.25)
  ## the layer that is the whole reporting area is reported, weighted
  expect_equal(readSt(pp, "ELFlayer", "ELF", "units.csv")$unitHa[1], 4 * 2.2 * 6.25)
})

test_that("standGroupsCol NA (the default) runs the module's own stand measures", {
  pp <- fsStandRun(list(standGroupsCol = NA_character_))
  cc <- readSt(pp, "ELF", "st_CC.csv")
  expect_true("lead_Pice_mar" %in% cc$metric) ## the module's own: per vegetation-type code
  expect_false(file.exists(file.path(pp, "csv", "st", "ELF", "units.csv")))
})

## ---- nrvInside.csv and the `tested` column (R/fireSense_nrvInside.R) -------------------------------------

test_that("a comparison row is a test unless a cover type or species is 0 today and in the NRV", {
  cmp <- data.frame(metric = c("biomass_A", "lead_Mixed", "biomassTg", "lead_Conifer"),
                    current = c(0, 0, 0, 5), hi = c(0, 0, 0, 5))
  expect_identical(fsFn(".fsNrvTested")(cmp), c(FALSE, FALSE, TRUE, TRUE))
})

test_that("nrvInside counts the tests inside the NRV range, per polygon and group", {
  cmp <- data.frame(poly = c("A", "A", "A", "A", "B"), group = c("landscape", "landscape", "stand", "stand", "stand"),
                    position = c("inside", "above", "inside", "below", "inside"),
                    tested = c(TRUE, TRUE, TRUE, FALSE, TRUE))
  d <- fsFn(".fsNrvInside")(cmp)
  expect_identical(names(d), c("poly", "group", "nTests", "nInside", "pctInside"))
  expect_equal(d$nTests, c(2L, 1L, 1L))
  expect_equal(d$pctInside, c(50, 100, 100))
})

test_that("the st event writes nrvInside.csv and the tested column", {
  pp <- fsStandRun()
  cmp <- readSt(pp, "ELF", "st_nrvComparison.csv")
  expect_type(cmp$tested, "logical")
  expect_identical(cmp$tested, !(grepl("^(lead|biomass)_", cmp$metric) & cmp$current == 0 & cmp$hi == 0))
  d <- utils::read.csv(file.path(pp, "csv", "all", "nrvInside.csv"))
  expect_identical(d$poly, "ELF")
  expect_identical(d$group, "stand")
  expect_equal(d$nTests, sum(cmp$tested))
})

test_that("with the lm event too, nrvInside.csv has both groups and the lm table its tested column", {
  withr::local_options(reproducible.useCache = FALSE)
  pp <- fsStandRun(list(postprocessEvents = c("st", "lm"), landscapeMap = "forest", landscapeMetricFuns = "lsm_c_ed"),
                   events = c("init", "postprocess_lm", "postprocess_st"))
  d <- utils::read.csv(file.path(pp, "csv", "all", "nrvInside.csv"))
  expect_setequal(d$group, c("landscape", "stand"))
  lm <- utils::read.csv(file.path(pp, "csv", "lm", "ELFlayer", "lm_nrvComparison.csv"))
  expect_identical(lm$metric, "forest_ed")
  expect_type(lm$tested, "logical")
})

test_that("total biomass counts the forested pixels only (urban: no stand age, but cohorts)", {
  r <- fsFn(".fsStandRow")(c(50, NA), c("Conifer", NA), 1:2, data.frame(pixelGroup = 1:2, B = c(100, 900)), 6.25,
                           ageCut, ageCls)
  expect_equal(r$value[r$metric == "biomassTg"], 100 * 6.25e-8)
})
