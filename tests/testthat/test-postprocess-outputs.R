## The mode = "multi" outputs (parquet aggregates, envelope CSVs, animation, figures) are written
## outside the simList, so they reach a targets `_files` manifest only if registered with
## registerOutputs(). Until 2.0.0.9025 none were: the stage's `_files` target tracked 0 files.

test_that("postprocess registers the files the postprocess events wrote", {
  withr::local_package("SpaDES.core") ## as at run time: module code calls SpaDES.core unqualified
  mod <- new.env()
  f <- file.path(testPaths$outputPath, c("a.parquet", "b.csv"))
  file.create(f)
  mod$ppFiles <- c(f, f[1], file.path(testPaths$outputPath, "never-written.csv"))

  register <- moduleFn(".registerPostprocessOutputs", mod)
  sim <- register(SpaDES.core::simInit(paths = testPaths))

  registered <- normalizePath(SpaDES.core::outputs(sim)$file, winslash = "/", mustWork = FALSE)
  expect_setequal(registered, normalizePath(f, winslash = "/"))
  expect_length(mod$ppFiles, 0L) ## reset, so a second call does not register twice
})

test_that("the envelope CSVs record the files they write", {
  withr::local_package("SpaDES.core")
  mod <- new.env()
  mod$ppFiles <- character(0)
  writeCSVs <- moduleFn(".writeNrvSummaryCSVs", mod)
  sim <- SpaDES.core::simInit(paths = testPaths)
  env <- data.frame(metric = c("m1", "m2"), value = c(1, 2))

  writeCSVs(sim, env, "lm_ANSR", "ANSR")

  expect_length(mod$ppFiles, 3L) ## the combined CSV + one per metric
  expect_true(all(file.exists(mod$ppFiles)))
})

test_that("the plot event keeps the sim plotFun() returns", {
  ## plotFun() registers the PNGs on the sim it returns; calling it without assigning the result
  ## discarded every figure registration.
  doEvent <- get0(paste0("doEvent.", moduleName), mode = "function")
  body <- if (is.null(doEvent)) {
    readLines(file.path(moduleRoot, paste0(moduleName, ".R")))
  } else {
    deparse(doEvent)
  }
  expect_true(any(grepl("sim <- plotFun(sim)", body, fixed = TRUE)))
})

test_that("the masked current-condition maps keep the <rep>/<prefix>_year<YYYY>.tif path nrvtools parses", {
  ## nrvtools labels each per-map result `<rep>.<prefix>_year<YYYY>_<polyName>` from the file path
  ## and stops on anything else; `_cc/cc_vegTypeMap.tif` stopped the summaries in 2.0.0.9025.
  src <- file.path(testPaths$outputPath, "maskCC", "rep01", "vegTypeMap_year0000.tif")
  dir.create(dirname(src), recursive = TRUE, showWarnings = FALSE)
  r <- terra::rast(nrows = 2, ncols = 2, xmin = 0, xmax = 2, ymin = 0, ymax = 2, crs = "EPSG:3857",
                   vals = 1:4)
  terra::writeRaster(r, src, overwrite = TRUE, datatype = "INT2U")
  urbanMask <- terra::rast(r, vals = c(1L, NA, 1L, 1L)) ## cell 2 is urban

  maskCC <- moduleFn(".maskCC", new.env())
  ccDir <- file.path(testPaths$outputPath, "maskCC", "_cc")
  out <- maskCC(src, urbanMask, ccDir)

  expect_identical(normalizePath(out), normalizePath(file.path(ccDir, "rep01", "vegTypeMap_year0000.tif")))
  label <- paste0(basename(dirname(out)), ".", tools::file_path_sans_ext(basename(out)), "_ANC")
  expect_match(label, "^(.*?)\\.(.*)_year([0-9]+)_(.*)$") ## nrvtools' .parse_metric_labels() pattern
  expect_identical(terra::values(terra::rast(out), mat = FALSE), c(1L, NA, 3L, 4L))

  ## a grid mismatch leaves the map uncorrected, loudly, and returns the original path
  other <- terra::rast(nrows = 3, ncols = 3, xmin = 0, xmax = 3, ymin = 0, ymax = 3, crs = "EPSG:3857",
                       vals = 1L)
  expect_warning(same <- maskCC(src, other, ccDir), "does not match")
  expect_identical(same, src)
})

test_that("save_single registers each saved file with the name of the object it holds", {
  ## A replay loads the archived files back as inputs by objectName; it was NA for every data file.
  withr::local_package("SpaDES.core")
  mod <- new.env()
  r <- terra::rast(nrows = 2, ncols = 2, xmin = 0, xmax = 2, ymin = 0, ymax = 2, crs = "EPSG:3857",
                   vals = 1:4)
  mod$analysesOutputsTimes <- 0
  mod$initTimes <- 0
  mod$standAgeMap <- r
  mod$vegTypeMap <- r
  sim <- SpaDES.core::simInit(times = list(start = 0, end = 0), paths = testPaths)
  sim$sppColorVect <- c(a = "red")
  sim$sppEquiv <- data.frame(x = "a")
  sim$speciesLayers <- r
  sim$cohortData <- data.frame(pixelGroup = 1L)
  sim$pixelGroupMap <- r
  sim$flammableMap <- r

  saveSingle <- moduleFn(".saveSingle", mod)
  e <- environment(saveSingle)
  e$P <- function(sim) list(timeSeriesTimes = numeric(0), summaryPeriod = c(0, 0), summaryInterval = 10)
  sim <- saveSingle(sim)

  o <- SpaDES.core::outputs(sim)
  expect_false(anyNA(o$objectName))
  nm <- sub("_year.*$", "", basename(o$file))
  expect_identical(o$objectName, nm)
  expect_false(anyNA(o$fun))
  expect_true(all(o$package %in% c("qs2", "terra")))
  expect_setequal(nm, c("sppColorVect", "sppEquiv", "speciesLayers", "standAgeMap", "vegTypeMap",
                        "cohortData", "pixelGroupMap", "flammableMap"))
})

## makeSeralStageMapsBC() with `sieveThresh` `thr`, BC's inputs replaced by stubs: a seral map of four
## classes is written for each pixel-group map of the first replicate. Returns the module state.
bcSieveRun <- function(thr, root) {
  rep1 <- file.path(root, "rep01")
  dir.create(rep1, recursive = TRUE, showWarnings = FALSE)
  mod <- new.env()
  mod$cd <- file.path(rep1, "cohortData_year1000.qs2")
  mod$pgm <- file.path(rep1, "pixelGroupMap_year1000.tif")
  bc <- moduleFn("makeSeralStageMapsBC", mod)
  e <- environment(bc)
  e$P <- function(sim, ...) list(sieveThresh = thr)
  e$plan <- function(...) NULL
  e$rast <- terra::rast
  e$outputPath <- function(sim) root
  e$.cropToStudyArea <- function(x, y) x
  e$writeSeralStageMapBC <- function(cd, pgm, ndtbec) {
    ssm <- sub("pixelGroupMap", "seralStageMap", pgm)
    r <- terra::rast(nrows = 4, ncols = 4, xmin = 0, xmax = 4, ymin = 0, ymax = 4, crs = "EPSG:3005",
                     vals = rep(1:4, each = 4))
    for (f in ssm) terra::writeRaster(r, f, datatype = "INT1U", overwrite = TRUE)
    ssm
  }
  poly <- sf::st_sf(id = 1L, geometry = sf::st_as_sfc(sf::st_bbox(c(xmin = 0, ymin = 0, xmax = 4, ymax = 4),
                                                                  crs = sf::st_crs(3005))))
  suppressMessages(bc(list(studyAreaReporting = poly, reportingPolygons = list(ecoregionLayer = poly))))
  mod
}

test_that("bc sieves only with a sieveThresh of 2 or more, and its default does not", {
  ## terra::sieve() stops on a threshold below 2 (terra 1.9-50); a threshold of 1 merges nothing
  ## (FOR-CAST/NRV_summary@01e2314)
  p <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)$parameters
  default <- p$default[[which(p$paramName == "sieveThresh")]]
  for (thr in list(default, 1L, NA_integer_)) {
    root <- withr::local_tempdir()
    mod <- bcSieveRun(thr, root)
    expect_identical(basename(c(mod$ssm0, mod$ssm)),
                     c("seralStageMap_year0000.tif", "seralStageMap_year1000.tif"), info = paste("sieveThresh", thr))
    expect_identical(list.files(root, "sieve", recursive = TRUE), character(0), info = paste("sieveThresh", thr))
  }
  mod <- bcSieveRun(2L, withr::local_tempdir())
  expect_identical(basename(c(mod$ssm0, mod$ssm)),
                   c("seralStageMap_year0000-sieve2.tif", "seralStageMap_year1000-sieve2.tif"))
  expect_true(all(file.exists(c(mod$ssm0, mod$ssm))))
})
