## FireSense (R/fireSense_sof.R): the national reporting layers join the reporting polygons in mode
## "multi"; the State of the Forest indicator labels. The defaults leave InitMulti() as it is.

## a mode "multi" sim whose two replicates have their files, empty, under rep1/ and rep2/
fsMultiSim <- function(root, params = list()) {
  yrs <- c(700, 1000)
  files <- unlist(lapply(file.path(root, "mainSim", paste0("rep", 1:2)), function(d) c(
    file.path(d, sprintf("cohortData_year%04d.qs2", yrs)),
    file.path(d, sprintf("pixelGroupMap_year%04d.tif", yrs)),
    file.path(d, sprintf("standAgeMap_year%04d.tif", yrs)),
    file.path(d, sprintf("vegTypeMap_year%04d.tif", yrs)),
    file.path(d, "flammableMap_year1000.tif")
  )))
  for (d in unique(dirname(files))) dir.create(d, recursive = TRUE, showWarnings = FALSE)
  file.create(files)
  SpaDES.core::simInit(
    times = list(start = 0, end = 1000),
    params = list(NRV_summary = c(list(mode = "multi", reps = 1:2, summaryPeriod = c(700L, 1000L),
                                       summaryInterval = 300L, timeSeriesTimes = 701:702,
                                       simTimes = c(0, 1000)), params)),
    modules = moduleName,
    objects = list(reportingPolygons = list(ELF = "placeholder")),
    paths = list(modulePath = modulePath, outputPath = file.path(root, "mainSim"),
                 cachePath = file.path(root, "cache"), inputPath = file.path(root, "in"))
  )
}

fsRunInit <- function(sim) {
  suppressWarnings(SpaDES.core::spades(sim, events = list(NRV_summary = "init"), debug = FALSE))
}

fsModOf <- function(sim) sim@.xData$.modObjs[[moduleName]]

fsStudyArea <- function() {
  sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 10, ymax = 10), crs = 3978)))
}

test_that("by default no national layer is added and the layers are those given", {
  root <- withr::local_tempdir()
  sim <- fsRunInit(fsMultiSim(root))
  m <- fsModOf(sim)
  expect_identical(names(sim$reportingPolygons), "ELF")
  expect_identical(m$rptPolyNames, "ELF")
  expect_identical(m$fsStandPolyNames, "ELF")
  expect_false(dir.exists(file.path(root, "postprocess", "csv", "sof")))
})

test_that("national layers join the reporting polygons; standOnlyLayers get only the stand-level measures", {
  root <- withr::local_tempdir()
  sim <- fsMultiSim(root, list(nationalReportingLayers = c("Province", "Protected")))
  sim$studyAreaReporting <- fsStudyArea()
  asked <- NULL
  testthat::local_mocked_bindings(
    buildReportingPolygons = function(studyArea, destinationPath, targetCRS, layers, ...) {
      asked <<- layers$NAME_SHORT
      sapply(layers$NAME_SHORT, function(n) terra::vect(sf::st_sf(Name = n, geometry = sf::st_geometry(fsStudyArea()))),
             simplify = FALSE)
    },
    .package = "LandWebUtils"
  )
  sim <- fsRunInit(sim)
  m <- fsModOf(sim)
  expect_identical(asked, c("Province", "Protected"))
  expect_identical(names(sim$reportingPolygons), c("ELF", "Province", "Protected"))
  expect_s3_class(sim$reportingPolygons$Protected, "sf")
  expect_identical(m$fsStandPolyNames, c("ELF", "Province", "Protected"))
  expect_identical(m$rptPolyNames, c("ELF", "Province")) ## no landscape or patch metrics of the protected areas
})

test_that("an unknown national layer stops the run before any work", {
  root <- withr::local_tempdir()
  sim <- fsMultiSim(root, list(nationalReportingLayers = "Parks"))
  sim$studyAreaReporting <- fsStudyArea()
  expect_error(fsRunInit(sim), "unknown nationalReportingLayers.*Parks")
})

test_that("intact_extent.csv gives the intact area of each IFL year and its loss", {
  root <- withr::local_tempdir()
  sim <- fsMultiSim(root, list(nationalReportingLayers = c("Intact", "Intact2000"), sofIndicators = TRUE))
  sim$studyAreaReporting <- fsStudyArea() ## 100 m2
  half <- sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 5, ymax = 10), crs = 3978)))
  quarter <- sf::st_sf(geometry = sf::st_as_sfc(sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 5, ymax = 5), crs = 3978)))
  testthat::local_mocked_bindings(
    buildReportingPolygons = function(studyArea, destinationPath, targetCRS, layers, ...) {
      list(Intact = terra::vect(quarter), Intact2000 = terra::vect(half))[layers$NAME_SHORT]
    },
    .package = "LandWebUtils"
  )
  fsRunInit(sim)
  d <- utils::read.csv(file.path(root, "postprocess", "csv", "sof", "Intact", "intact_extent.csv"))
  expect_identical(d$layer, c("Intact2000", "Intact"))
  expect_identical(d$year, c(2000L, 2025L))
  expect_equal(d$share_pct, c(50, 25))
  expect_equal(d$loss_pct, c(0, 50))
})

test_that("SoF indicators are given by metric and by national layer", {
  .fsSofIndicator <- moduleFn(".fsSofIndicator", new.env())
  expect_identical(.fsSofIndicator(c("age_Old", "bigOld", "burnedRecent", "biomassTg", "age_Young")),
                   c("SoF-1 old growth", "SoF-1 old growth", "SoF-5 boreal caribou", "SoF-6 forest carbon", NA))
  expect_identical(.fsSofIndicator(c("bigOld", "age_Young"), "Protected"),
                   c("SoF-1 old growth; SoF-3 protected areas", "SoF-3 protected areas"))
})

test_that("an unknown landscapeMap stops init", {
  root <- withr::local_tempdir()
  expect_error(fsRunInit(fsMultiSim(root, list(landscapeMap = "Forest"))), "landscapeMap must be")
})

test_that("init on a simList that already has the national layers does not add them twice", {
  root <- withr::local_tempdir()
  sim <- fsMultiSim(root, list(nationalReportingLayers = "Province"))
  sim$studyAreaReporting <- fsStudyArea()
  testthat::local_mocked_bindings(
    buildReportingPolygons = function(studyArea, destinationPath, targetCRS, layers, ...) {
      list(Province = terra::vect(sf::st_sf(Name = "P", geometry = sf::st_geometry(fsStudyArea()))))
    },
    .package = "LandWebUtils"
  )
  sim$reportingPolygons <- c(sim$reportingPolygons, list(Province = "earlier"))
  sim <- fsRunInit(sim)
  expect_identical(names(sim$reportingPolygons), c("ELF", "Province"))
  expect_s3_class(sim$reportingPolygons$Province, "sf")
})
