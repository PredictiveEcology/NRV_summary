## `init` in mode "single" must queue map_generators and save_single once per distinct time: they
## are wanted at the start, at the start of the summary period, at the end and at each
## timeSeriesTimes year, and those times can coincide.

singleSim <- function(summaryPeriod, timeSeriesTimes, end = 10, interval = 5L) {
  r <- terra::rast(nrows = 4, ncols = 4, vals = 1L)
  suppressMessages(SpaDES.core::simInit(
    times = list(start = 0, end = end),
    modules = moduleName,
    paths = testPaths,
    params = stats::setNames(
      list(list(mode = "single", summaryPeriod = summaryPeriod, summaryInterval = interval,
                timeSeriesTimes = timeSeriesTimes, .plots = NA, .useCache = FALSE)),
      moduleName),
    objects = list(cohortData = data.table::data.table(pixelGroup = 1L), pixelGroupMap = r,
                   speciesLayers = r, sppColorVect = c(Abie_bal = "red"),
                   sppEquiv = data.table::data.table(LandR = "Abie_bal"), studyAreaReporting = r)
  ))
}

queuedAfterInit <- function(...) {
  sim <- suppressMessages(SpaDES.core::spades(
    singleSim(...), events = stats::setNames(list("init"), moduleName)))
  ev <- SpaDES.core::events(sim)
  ev[ev$moduleName == moduleName, c("eventTime", "eventType")]
}

timesOf <- function(ev, type) sort(ev$eventTime[ev$eventType == type])

test_that("events are queued once per distinct time when the summary period starts at the start", {
  ev <- queuedAfterInit(c(0L, 10L), timeSeriesTimes = 0)
  expect_identical(timesOf(ev, "map_generators"), c(0, 10))
  expect_identical(timesOf(ev, "save_single"), c(0, 10))
})

test_that("events are queued once per distinct time when the summary period starts at the end", {
  ev <- queuedAfterInit(c(10L, 10L), timeSeriesTimes = 10)
  expect_identical(timesOf(ev, "map_generators"), c(0, 10))
  expect_identical(timesOf(ev, "save_single"), c(0, 10))
})

test_that("distinct times are all kept", {
  ev <- queuedAfterInit(c(5L, 10L), timeSeriesTimes = c(2, 5))
  expect_identical(timesOf(ev, "map_generators"), c(0, 2, 5, 10))
  expect_identical(timesOf(ev, "save_single"), c(0, 2, 5, 10))
})

## A short mode = "single" run on a 2 x 2 landscape (two species, year-0 cohorts); returns the
## completed events.
runSchedule <- function(timeSeriesTimes, out = withr::local_tempdir()) {
  crs <- "EPSG:3400"
  rtm <- terra::rast(nrows = 2, ncols = 2, xmin = 0, xmax = 500, ymin = 0, ymax = 500, crs = crs)
  spp <- c("Pice_gla", "Popu_tre")
  sppEquiv <- LandR::sppEquivalencies_CA
  sppEquiv <- sppEquiv[sppEquiv[["LandR"]] %in% spp, ]
  speciesLayers <- c(terra::rast(rtm, vals = c(60L, 60L, 100L, 0L)),
                     terra::rast(rtm, vals = c(40L, 40L, 0L, 100L)))
  names(speciesLayers) <- spp
  sim <- suppressMessages(suppressWarnings(SpaDES.core::simInitAndSpades(
    times = list(start = 0, end = 30),
    params = stats::setNames(list(list(
      mode = "single", summaryPeriod = c(10, 30), summaryInterval = 10,
      timeSeriesTimes = timeSeriesTimes, ccStandAgeSource = "cohortData",
      recordAnnualSeries = FALSE, .plots = NA, .useCache = FALSE
    )), moduleName),
    modules = moduleName,
    objects = list(
      cohortData = data.table::data.table(
        pixelGroup = c(1L, 1L, 2L, 3L),
        speciesCode = factor(c("Pice_gla", "Popu_tre", "Pice_gla", "Popu_tre"), levels = spp),
        age = c(80L, 40L, 150L, 20L),
        B = c(6000L, 2000L, 9000L, 1500L)
      ),
      pixelGroupMap = terra::rast(rtm, vals = c(1L, 1L, 2L, 3L)),
      speciesLayers = speciesLayers,
      sppEquiv = sppEquiv,
      sppColorVect = LandR::sppColors(sppEquiv, "LandR", newVals = "Mixed", palette = "Accent"),
      studyAreaReporting = terra::as.polygons(terra::ext(rtm), crs = crs),
      flammableMap = terra::rast(rtm, vals = 1L)
    ),
    paths = utils::modifyList(testPaths, list(outputPath = out))
  )))
  cmp <- as.data.frame(SpaDES.core::completed(sim))
  cmp$eventTime <- as.numeric(cmp$eventTime)
  cmp
}

test_that("a timeSeriesTimes year off the summaryInterval grid is a one-off, not a second chain", {
  ## 15 is inside summaryPeriod but not on 10, 20, 30: it runs once and reschedules nothing, so 25
  ## never appears (FOR-CAST/NRV_summary@42e6b29)
  cmp <- runSchedule(timeSeriesTimes = c(5, 15))
  for (type in c("map_generators", "save_single")) {
    times <- cmp$eventTime[cmp$eventType == type]
    expect_identical(sort(times), c(0, 5, 10, 15, 20, 30), info = type)
  }
})

test_that("a saved year's vegTypeMap is INT1U and keeps its colour table", {
  ## INT2U dropped the colour table, with a writeRaster warning (FOR-CAST/NRV_summary@42e6b29)
  out <- withr::local_tempdir()
  runSchedule(timeSeriesTimes = 5, out = out)
  f <- list.files(out, "^vegTypeMap_year[0-9]+\\.tif$", full.names = TRUE)
  expect_gt(length(f), 0L)
  for (x in f) {
    r <- terra::rast(x)
    expect_identical(terra::datatype(r), "INT1U", info = x)
    expect_true(terra::has.colors(r), info = x)
  }
})

test_that("a vegTypeMap code of 255 or more cannot be saved as INT1U", {
  r <- terra::rast(nrows = 1, ncols = 2, vals = c(1L, 255L))
  expect_error(.checkByteCodes(r), "below 255")
  expect_silent(.checkByteCodes(terra::rast(nrows = 1, ncols = 2, vals = c(1L, NA))))
})
