## FireSense (R/fireSense_forestMaps.R): landscapeMap = "forest" with landscapeMetricFuns = "lsm_c_ed": the 'lm' event reports forest
## edge density, from forest / non-forest maps built from the saved stand-age maps; its rows travel the path of every other
## landscape metric (envelope, lm_nrvComparison.csv, figures).

## a 4 x 4 map of 10 m cells: left half old stand (100 years), right half `right` years: with 10, one 40 m edge
## over 0.16 ha is 250 m/ha.
fragAge <- function(right) {
  terra::rast(matrix(rep(c(100, 100, right, right), 4), 4, 4, byrow = TRUE), crs = "EPSG:32611",
              extent = terra::ext(0, 40, 0, 40))
}
fragSquare <- function() {
  sf::st_sf(Name = "A", geometry = sf::st_sfc(
    sf::st_polygon(list(rbind(c(0, 0), c(40, 0), c(40, 40), c(0, 40), c(0, 0)))), crs = 32611))
}

## the files of one replicate under `root`, saved as a run does: the maps of 2020 (current condition) and of
## each analysis year; the stand-age maps are the ones the forest maps are made from
fragFiles <- function(root, times = c(2720, 2820)) {
  d <- file.path(root, "rep1")
  dir.create(d, recursive = TRUE)
  for (yr in c(2020, times)) {
    ## the vegetation-type map is a placeholder: only its path is used
    terra::writeRaster(fragAge(10), file.path(d, sprintf("vegTypeMap_year%04d.tif", yr)), datatype = "INT1U")
    ## stand age in years: old everywhere today, the right half young in the simulated years
    terra::writeRaster(fragAge(if (yr == 2020) 100 else 10), file.path(d, sprintf("standAgeMap_year%04d.tif", yr)))
  }
  ## InitMulti() requires these; the lm event does not read them
  file.create(file.path(d, c(sprintf("cohortData_year%04d.qs2", times), sprintf("pixelGroupMap_year%04d.tif", times))))
  data.table::data.table(file = list.files(d, full.names = TRUE), saveTime = max(times))
}

fragSim <- function(root, ...) {
  SpaDES.core::simInit(
    times = list(start = 2020, end = 2820),
    params = list(NRV_summary = list(mode = "multi", reps = 1L, summaryPeriod = c(2720L, 2820L),
                                     summaryInterval = 100L, timeSeriesTimes = 2721:2722,
                                     postprocessEvents = c("lm", "st"), ...)),
    modules = moduleName,
    objects = list(outputsDF = fragFiles(root), reportingPolygons = list(ELF = fragSquare()),
                   studyAreaReporting = fragSquare()),
    paths = list(modulePath = modulePath, outputPath = file.path(root, "_all"),
                 cachePath = file.path(root, "cache"), inputPath = file.path(root, "in"))
  )
}
fragLm <- function(sim) {
  suppressWarnings(SpaDES.core::spades(sim, events = list(NRV_summary = c("init", "postprocess_lm")), debug = FALSE))
}

test_that("the FireSense lm parameters default to the module's own lm event", {
  p <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)$parameters
  expect_identical(p$default[[which(p$paramName == "landscapeMap")]], "vegType")
  expect_identical(p$default[[which(p$paramName == "landscapeMetricFuns")]],
                   unlist(nrvtools::default_landscape_metrics()))
  expect_identical(p$default[[which(p$paramName == "fragmentationAgeThreshold")]], 20)
})

test_that("the forest maps keep the <rep>/<prefix>_year<YYYY>.tif path nrvtools parses", {
  root <- withr::local_tempdir()
  fragFiles(root)
  sam <- file.path(root, "rep1", sprintf("standAgeMap_year%04d.tif", c(2020, 2720)))
  build <- moduleFn(".fsBuildForestMaps", new.env())
  out <- build(sam, file.path(root, "pp", "_forestMaps"), 20, fragSquare())
  expect_identical(basename(out), sprintf("forestMap_year%04d.tif", c(2020, 2720)))
  expect_identical(basename(dirname(out)), c("rep1", "rep1"))
  expect_equal(as.vector(terra::values(terra::rast(out[[2]]))), rep(c(1, 1, 0, 0), 4))
  ## the threshold is the parameter's: with 5 years the 10-year stands are forest too
  out5 <- build(sam[2], file.path(root, "pp", "_f5"), 5, fragSquare())
  expect_equal(unique(as.vector(terra::values(terra::rast(out5)))), 1)
  expect_error(build(file.path(root, "rep1", "vegTypeMap_year2020.tif"), file.path(root, "pp", "x"), 20, fragSquare()))
})

test_that("with landscapeMap = 'forest' the lm event writes forest edge density", {
  withr::local_options(reproducible.useCache = TRUE)
  root <- withr::local_tempdir()
  withr::local_options(reproducible.cachePath = file.path(root, "cache"))
  sim <- fragLm(fragSim(root, landscapeMap = "forest", landscapeMetricFuns = "lsm_c_ed"))
  pp <- file.path(dirname(SpaDES.core::outputPath(sim)), "postprocess")
  expect_true(all(file.exists(file.path(pp, "_forestMaps", "rep1",
                                        sprintf("forestMap_year%04d.tif", c(2020, 2720, 2820))))))
  cmp <- utils::read.csv(file.path(pp, "csv", "lm", "ELF", "lm_nrvComparison.csv"))
  expect_identical(cmp$metric, "forest_ed") ## the forest class of lsm_c_ed
  expect_equal(cmp$current, 0) ## today: all forest, no edge
  expect_equal(cmp$mid, 250) ## the simulated years: one 40 m edge over 0.16 ha
  expect_identical(cmp$position, "below") ## today is below the simulated range
  m <- sim@.xData$.modObjs[[moduleName]]
  expect_identical(m$nrvComparisons[["lm ELF"]]$label, "Forest edge density (m/ha)")
})

test_that("a polygon with cells but no forest has forest edge density 0, not a missing row", {
  rows <- function(class, poly) {
    data.frame(layer = 1L, level = "class", class = class, id = NA_integer_, metric = "ed", value = 250,
               rep = 1L, time = 0L, poly = poly)
  }
  ## polygon A has forest; B has only non-forest (class 0)
  raw <- list(lsm_c_ed = rbind(rows(c(0L, 1L), "A"), rows(0L, "B")))
  out <- moduleFn(".fsForestClassRows", new.env())(raw)[[1]]
  expect_equal(out$poly, c("A", "B"))
  expect_equal(out$value, c(250, 0))
  expect_equal(unique(out$metric), "forest_ed")
  expect_equal(unique(out$level), "landscape")
  ## a metric that is undefined without the class stays missing
  raw2 <- list(lsm_c_area_mn = transform(rows(0L, "B"), metric = "area_mn"))
  expect_equal(nrow(moduleFn(".fsForestClassRows", new.env())(raw2)[[1]]), 0L)
})

test_that("lsm_c_ed on the forest maps gives the forest edge length per hectare", {
  root <- withr::local_tempdir()
  build <- moduleFn(".fsBuildForestMaps", new.env())
  edgeDensity <- function(age, rep, time, polys = fragSquare()) {
    f <- file.path(root, rep, sprintf("standAgeMap_year%04d.tif", time))
    dir.create(dirname(f), showWarnings = FALSE)
    terra::writeRaster(age, f)
    fnf <- build(f, file.path(root, "pp", rep), 20, fragSquare())
    raw <- nrvtools::nrv_metrics_landscape(polys, "Name", fnf, funList = list("lsm_c_ed"))
    moduleFn(".fsForestClassRows", new.env())(raw)[[1]]
  }
  ## one 40 m edge over 0.16 ha is 250 m/ha
  out <- edgeDensity(fragAge(10), "rep01", 0)
  expect_equal(out$value, 250)
  expect_equal(unique(out$metric), "forest_ed")
  ## a pixel inside non-forest (40 m) and a strip on the map border (20 m above, 10 m right; the border is no
  ## edge)
  age <- terra::rast(matrix(c(10, 10, 10, 10,  10, 100, 10, 10,  10, 10, 10, 10,  100, 100, 10, 10), 4, 4,
                            byrow = TRUE), crs = "EPSG:32611", extent = terra::ext(0, 40, 0, 40))
  out <- edgeDensity(age, "rep02", 100)
  expect_equal(out$value, 70 / 0.16)
  expect_equal(c(out$rep, out$time), c(2L, 100L))
  ## all forest: no edge; all non-forest: no forest class, so 0
  expect_equal(edgeDensity(fragAge(100), "rep03", 0)$value, 0)
  expect_equal(edgeDensity(terra::rast(fragAge(10), vals = 10), "rep04", 0)$value, 0)
})

test_that("a stand age below the threshold, or none inside the study area, is non-forest", {
  root <- withr::local_tempdir()
  age <- terra::rast(matrix(c(100, 20, 19, 100,  NA, rep(100, 11)), 4, 4, byrow = TRUE), crs = "EPSG:32611",
                     extent = terra::ext(0, 40, 0, 40))
  f <- file.path(root, "rep1", "standAgeMap_year0000.tif")
  dir.create(dirname(f))
  terra::writeRaster(age, f)
  area <- sf::st_as_sf(terra::as.polygons(terra::ext(0, 30, 0, 40), crs = "EPSG:32611")) ## left three columns
  out <- moduleFn(".fsBuildForestMaps", new.env())(f, file.path(root, "pp"), 20, area)
  ## 20 is forest, 19 is not, the fourth column is outside, and no age inside (row 2) is not
  expect_equal(as.vector(terra::values(terra::rast(out)))[1:5], c(1, 1, 0, NA, 0))
})

test_that("forest edge density has its title", {
  expect_identical(moduleFn(".fsForestMetricLabel", new.env())(c("forest_ed", "forest_ca")),
                   c("Forest edge density (m/ha)", "forest_ca"))
})

## landscapeMetricFuns = "lsm_c_cpland": interior forest, the share of the unit that is forest more than one cell from
## non-forest and from the unit's boundary (landscapemetrics' core area, edge depth 1)
test_that("lsm_c_cpland on the forest maps gives interior forest as a share of the unit", {
  root <- withr::local_tempdir()
  build <- moduleFn(".fsBuildForestMaps", new.env())
  sq <- sf::st_sf(Name = "A", geometry = sf::st_sfc(
    sf::st_polygon(list(rbind(c(0, 0), c(60, 0), c(60, 60), c(0, 60), c(0, 0)))), crs = 32611))
  interior <- function(m, rep) {
    f <- file.path(root, rep, "standAgeMap_year0000.tif")
    dir.create(dirname(f), showWarnings = FALSE)
    terra::writeRaster(terra::rast(m, crs = "EPSG:32611", extent = terra::ext(0, 60, 0, 60)), f)
    fnf <- build(f, file.path(root, "pp", rep), 20, sq)
    raw <- nrvtools::nrv_metrics_landscape(sq, "Name", fnf, funList = list("lsm_c_cpland"))
    moduleFn(".fsForestClassRows", new.env())(raw)[[1]]
  }
  ## 6 x 6 cells, the left four columns forest: interior is rows 2-5 of columns 2-3, 8 of 36 cells
  m <- matrix(100, 6, 6); m[, 5:6] <- 10
  out <- interior(m, "rep01")
  expect_identical(out$metric, "forest_cpland")
  expect_equal(out$value, 100 * 8 / 36)
  ## all forest: only the unit's outer ring is edge, 16 of 36 cells interior
  expect_equal(interior(matrix(100, 6, 6), "rep02")$value, 100 * 16 / 36)
  ## no forest: 0, not a missing row
  out0 <- interior(matrix(10, 6, 6), "rep03")
  expect_equal(out0$value, 0)
  expect_identical(out0$metric, "forest_cpland")
})

test_that("interior forest is named on the figures", {
  lab <- moduleFn(".fsForestMetricLabel", new.env())
  expect_identical(lab(c("forest_cpland", "forest_ed", "forest_te")),
                   c("Interior forest (% of area)", "Forest edge density (m/ha)", "forest_te"))
})
