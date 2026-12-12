## The module's metadata is its public contract: a project using this module binds to these
## object names and classes, and `reqdPkgs` states what it needs to run at all. These are
## CHARACTERIZATION tests -- they pin today's contract so a change to it has to be deliberate,
## rather than describing behaviour that did not exist before.
##
## GENERATED from the module's live metadata, then reviewed. When a change is intended, update
## this file in the same commit and bump the module version to match: removed, renamed or
## retyped is a MAJOR bump.

test_that("module metadata parses", {
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  expect_type(md, "list")
  expect_identical(md$name, moduleName)
})

test_that("inputs are the expected names and classes", {
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  inputs <- stats::setNames(md$inputObjects$objectClass, md$inputObjects$objectName)
  inputs <- inputs[!is.na(names(inputs))]
  expect_identical(
    inputs[order(tolower(names(inputs)))],
    c(
      "cohortData"           = "data.table",
      "flammableMap"         = "SpatRaster",
      "LandTypeCC_reporting" = "SpatRaster",
      "outputsDF"            = "data.frame",
      "pixelGroupMap"        = "SpatRaster",
      "reportingPolygons"    = "list",
      "speciesLayers"        = "SpatRaster",
      "sppColorVect"         = "character",
      "sppColorVectReporting" = "character",
      "sppEquiv"             = "data.table",
      "standAgeMap"          = "SpatRaster",
      "studyAreaReporting"   = "SpatVector"
)
  )
})

test_that("the module declares no output objects", {
  ## By design, not by omission: NRV_summary is a post-processing module. Everything it
  ## produces -- the per-refCode parquet aggregates, the envelope CSVs and the figures --
  ## is written to `outputPath(sim)`, and nothing is handed back through the simList. A
  ## `createsOutput()` appearing here would be a real change in how it is consumed.
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  expect_equal(NROW(md$outputObjects), 0L)
})

test_that("parameters are the expected names", {
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  expect_identical(
    sort(md$parameters$paramName),
    c(
      ".plotInitialTime", ".plotInterval", ".plots", ".seed", ".studyAreaName",
      ".useCache", "ageClassCutOffs", "ageClasses", "ageClassMaxAge", "autocorrMaxLag", "ccStandAgeSource",
      "cohortDataFormat", "envelopeStyle", "mixedType",
      "mode", "nrvWindow", "nrvWorkers", "patchDirections", "plotWorkers", "postprocessEvents", "recordAnnualSeries", "reps",
      "reuseAggregates", "sieveThresh", "simTimes", "sppEquivCol", "sppEquivColReporting", "stabilityAlpha",
      "stabilityMinChange", "stabilityWindow", "summaryInterval",
      "summaryPeriod", "timeSeriesTimes", "vegLeadingProportion"
)
  )
})

test_that("every namespace the module calls is in reqdPkgs", {
  src <- file.path(moduleRoot, paste0(moduleName, ".R"))
  skip_if_not(file.exists(src), "module source not found")
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  declared <- unlist(md$reqdPkgs)
  declared <- sub("^.*/", "", declared) ## owner/
  declared <- sub("@.*$", "", declared) ## @ref
  declared <- trimws(sub("\\(.*$", "", declared)) ## (>= x)

  pd <- utils::getParseData(parse(src, keep.source = TRUE))
  called <- unique(pd$text[pd$token == "SYMBOL_PACKAGE"])
  called <- setdiff(
    called,
    c("base", "stats", "utils", "tools", "methods", "grDevices", "graphics", "parallel")
  )
  expect_identical(sort(setdiff(called, declared)), character(0))
})

test_that("reqdPkgs asks for nrvtools 0.5.2, whose patchStats() masks the vegetation-type map by the flammable map", {
  md <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)
  spec <- grep("/nrvtools\\b", unlist(md$reqdPkgs), value = TRUE)
  expect_length(spec, 1L)
  floor <- sub("^.*\\(>= *([0-9.-]+)\\).*$", "\\1", spec)
  expect_true(package_version(floor) >= "0.5.2", label = spec)
})
