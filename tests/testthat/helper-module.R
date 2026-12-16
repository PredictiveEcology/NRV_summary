## Shared by the test files; testthat sources helper-*.R before them.

## A module function, with `mod` bound to `modEnv`. In CI the tests run against the package
## rendition (convertToPackage()), where the functions are in the namespace but `mod` is not; run
## by hand from the module, they are parsed out of <module>.R and R/*.R (with source references if
## `keepSource`, as an installed package or a parsed module keeps them).
moduleFn <- function(name, modEnv, keepSource = FALSE) {
  fn <- get0(name, mode = "function")
  if (is.null(fn)) {
    src <- moduleSources()
    skip_if_not(file.exists(src[1L]), "module source not found")
    defs <- new.env(parent = globalenv())
    for (x in unlist(lapply(src, parse, keep.source = keepSource))) {
      if (is.call(x) && identical(x[[1L]], as.name("<-")) && is.call(x[[3L]]) &&
            identical(x[[3L]][[1L]], as.name("function"))) {
        eval(x, defs)
      }
    }
    fn <- get(name, envir = defs)
  }
  e <- new.env(parent = environment(fn))
  e$mod <- modEnv
  environment(fn) <- e
  fn
}

## The module's source files: <module>.R, then R/*.R in the order SpaDES.core reads them. The module folder is
## found here, from testthat's working directory (tests/testthat), as setup.R finds it: a helper does not see
## setup.R's objects in the package rendition CI tests.
## The package rendition adds R/imports.R and R/READONLYFromMainModuleFile.R (SpaDES.core::convertToPackage()), which
## are not the module's.
moduleSources <- function(root = normalizePath(file.path("..", ".."), winslash = "/", mustWork = TRUE)) {
  r <- dir(file.path(root, "R"), pattern = "\\.[Rr]$", full.names = TRUE)
  c(file.path(root, paste0(basename(root), ".R")),
    r[!basename(r) %in% c("imports.R", "READONLYFromMainModuleFile.R")])
}

## The objects of a small mode = "single" run: two species on a 2 x 2 landscape, with the year-0
## cohorts. `objects` is ready for simInit(); `cohortData` is a fresh copy each call.
singleRunFixture <- function() {
  crs <- "EPSG:3400"
  rtm <- terra::rast(nrows = 2, ncols = 2, xmin = 0, xmax = 500, ymin = 0, ymax = 500, crs = crs)
  spp <- c("Pice_gla", "Popu_tre")
  sppEquiv <- LandR::sppEquivalencies_CA
  sppEquiv <- sppEquiv[sppEquiv[["LandR"]] %in% spp, ]
  cohortData <- data.table::data.table(
    pixelGroup = c(1L, 1L, 2L, 3L),
    speciesCode = factor(c("Pice_gla", "Popu_tre", "Pice_gla", "Popu_tre"), levels = spp),
    age = c(80L, 40L, 150L, 20L),
    B = c(6000L, 2000L, 9000L, 1500L)
  )
  speciesLayers <- c(terra::rast(rtm, vals = c(60L, 60L, 100L, 0L)),
                     terra::rast(rtm, vals = c(40L, 40L, 0L, 100L)))
  names(speciesLayers) <- spp
  list(
    cohortData = cohortData,
    objects = list(
      cohortData = data.table::copy(cohortData),
      pixelGroupMap = terra::rast(rtm, vals = c(1L, 1L, 2L, 3L)),
      speciesLayers = speciesLayers,
      sppEquiv = sppEquiv,
      sppColorVect = LandR::sppColors(sppEquiv, "LandR", newVals = "Mixed", palette = "Accent"),
      studyAreaReporting = terra::as.polygons(terra::ext(rtm), crs = crs),
      flammableMap = terra::rast(rtm, vals = 1L)
    )
  )
}
