## One NRV for a region that several ELFs share: the per-ELF stand tables of each reporting-layer unit are combined
## into one table per unit (and one for the whole layer), by each metric's own weight.

## An ELF's report folder with the stand tables of its units of layer "L". `u` is a list per unit: ha (unit area),
## forestedFrac, and the series values per metric (the same at both times and both reps unless `rep2` is given).
writePart <- function(root, elf, units, layer = "L", cutoffs = NULL, lm = NULL, rep2Shift = 0, lmLayer = layer) {
  for (nm in names(units)) {
    u <- units[[nm]]
    d <- file.path(root, elf, "postprocess", "csv", "st", layer, nm)
    dir.create(d, recursive = TRUE)
    grid <- expand.grid(metric = names(u$v), rep = 1:2, time = c(0, 100), stringsAsFactors = FALSE)
    grid$value <- unlist(u$v)[grid$metric] + ifelse(grid$rep == 2, rep2Shift, 0)
    grid$label <- grid$metric
    utils::write.csv(grid[c("rep", "time", "metric", "value", "label")], file.path(d, "st.csv"), row.names = FALSE)
    utils::write.csv(data.frame(metric = names(u$v), label = names(u$v), value = unlist(u$v)),
                     file.path(d, "st_CC.csv"), row.names = FALSE)
    utils::write.csv(data.frame(poly = nm, metric = names(u$v), lo = 0, hi = 100, mid = 50, current = unlist(u$v),
                                position = "inside", tested = TRUE, label = names(u$v), order = 1),
                     file.path(d, "st_nrvComparison.csv"), row.names = FALSE)
    utils::write.csv(data.frame(rep = c(1, 2, 1, 2, "CC"), time = c(0, 0, 100, 100, NA), unitHa = u$ha,
                                forestedHa = u$ha * u$v[["forested"]] / 100), file.path(d, "units.csv"), row.names = FALSE)
  }
  if (!is.null(lm)) {
    d <- file.path(root, elf, "postprocess", "csv", "lm", lmLayer)
    dir.create(d, recursive = TRUE)
    utils::write.csv(lm, file.path(d, "lm_nrvComparison.csv"), row.names = FALSE)
  }
  if (!is.null(cutoffs)) writeLines(paste("ageClassCutOffs", cutoffs), file.path(root, elf, "DONE.txt"))
  file.path(root, elf)
}

unitA <- list(ha = 100, v = c(age_Young = 20, age_Old = 80, forested = 50, biomassTg = 10, biomass_Pice_mar = 60,
                              lead_Conifer = 70, youngRecent = 10))
unitB <- list(ha = 300, v = c(age_Young = 80, age_Old = 20, forested = 100, biomassTg = 30, biomass_Pice_mar = 20,
                              lead_Conifer = 10, youngRecent = 40))

test_that("two parts of one unit combine by each metric's weight: forested area, unit area, biomass, or a sum", {
  root <- withr::local_tempdir()
  fA <- writePart(root, "A", list(u1 = unitA)); fB <- writePart(root, "B", list(u1 = unitB))
  parts <- lapply(c(fA, fB), function(f) .readStandPart(file.path(f, "postprocess", "csv", "st", "L", "u1")))
  r <- .combineStandParts(parts)
  v <- function(m) r$series$value[r$series$metric == m & r$series$rep == 1 & r$series$time == 100]
  ## shares of the forested area: forested ha are 50 and 300
  expect_equal(v("age_Old"), (80 * 50 + 20 * 300) / 350)
  expect_equal(v("lead_Conifer"), (70 * 50 + 10 * 300) / 350)
  ## % of the unit area: unit ha are 100 and 300
  expect_equal(v("forested"), (50 * 100 + 100 * 300) / 400)
  expect_equal(v("youngRecent"), (10 * 100 + 40 * 300) / 400)
  ## a total is summed; a share of the biomass is weighted by the biomass (10 and 30 Tg)
  expect_equal(v("biomassTg"), 40)
  expect_equal(v("biomass_Pice_mar"), (60 * 10 + 20 * 30) / 40)
  ## the current condition combines the same way, and the weights add up
  expect_equal(r$cc$value[r$cc$metric == "age_Old"], (80 * 50 + 20 * 300) / 350)
  expect_equal(r$weights$unitHa[r$weights$rep == "CC"], 400)
  expect_equal(r$weights$forestedHa[r$weights$rep == "CC"], 350)
})

test_that("replicate i of every part is paired with replicate i of the others", {
  root <- withr::local_tempdir()
  fA <- writePart(root, "A", list(u1 = unitA)) ## rep 2 is 5 higher in B only
  fB <- writePart(root, "B", list(u1 = unitB), rep2Shift = 5)
  parts <- lapply(c(fA, fB), function(f) .readStandPart(file.path(f, "postprocess", "csv", "st", "L", "u1")))
  r <- .combineStandParts(parts)
  at <- function(rp) r$series$value[r$series$metric == "age_Old" & r$series$rep == rp & r$series$time == 0]
  expect_equal(at(1), (80 * 50 + 20 * 300) / 350)
  expect_equal(at(2), (80 * 50 + 25 * 300) / 350)
})

test_that("a metric a part lacks is 0 there for a type, and dropped for a species share", {
  root <- withr::local_tempdir()
  uB <- unitB; uB$v <- uB$v[names(uB$v) != "biomass_Pice_mar"]
  uA <- unitA; uA$v[["lead_Deciduous"]] <- 30
  fA <- writePart(root, "A", list(u1 = uA)); fB <- writePart(root, "B", list(u1 = uB))
  parts <- lapply(c(fA, fB), function(f) .readStandPart(file.path(f, "postprocess", "csv", "st", "L", "u1")))
  expect_message(r <- .combineStandParts(parts), "biomass_Pice_mar")
  expect_false("biomass_Pice_mar" %in% r$series$metric)
  expect_equal(r$cc$value[r$cc$metric == "lead_Deciduous"], 30 * 50 / 350)
})

test_that("a report folder written before units.csv existed stops with what to do", {
  root <- withr::local_tempdir()
  f <- writePart(root, "A", list(u1 = unitA))
  unlink(file.path(f, "postprocess", "csv", "st", "L", "u1", "units.csv"))
  expect_error(.readStandPart(file.path(f, "postprocess", "csv", "st", "L", "u1")), "units.csv.*[Rr]erun")
})

test_that("the stand event writes units.csv: unit area and forested area per rep, time and the current condition", {
  w <- .unitWeights(data.frame(rep = c(1L, 1L), time = c(0, 100), metric = "forested", value = c(50, 80)),
                    data.frame(rep = "CC", time = 0, metric = "forested", value = 25), unitHa = 200)
  expect_identical(names(w), c("rep", "time", "unitHa", "forestedHa"))
  expect_equal(w$forestedHa, c(100, 160, 50))
  expect_equal(w$unitHa, rep(200, 3))
  expect_true(is.na(w$time[w$rep == "CC"]))
})

test_that("forest edge density combines by unit area; the envelope ends are approximate", {
  lmA <- data.frame(poly = "u1", metric = "forest_ed", lo = 2, hi = 4, mid = 3, current = 5)
  lmB <- data.frame(poly = "u1", metric = "forest_ed", lo = 6, hi = 8, mid = 7, current = 1)
  r <- .combineLandscapeParts(list(list(lm = lmA, unitHa = 100), list(lm = lmB, unitHa = 300)), "u1", c(0, 1000))
  cmp <- .nrvComparison(r$env, r$cc, c(0, 1000))
  expect_equal(cmp$mid, (3 * 100 + 7 * 300) / 400)
  expect_equal(cmp$current, (5 * 100 + 1 * 300) / 400)
  expect_equal(cmp$lo, (2 * 100 + 6 * 300) / 400)
  expect_equal(cmp$hi, (4 * 100 + 8 * 300) / 400)
  expect_identical(cmp$position, "below") ## 2 is under the combined range 5-7
  ## a metric that is not per hectare is not combined
  lmA$metric <- lmB$metric <- "ed_count"
  expect_null(.combineLandscapeParts(list(list(lm = lmA, unitHa = 100), list(lm = lmB, unitHa = 300)), "u1", c(0, 1000)))
})

## runs the region event on report folders; `mod` and P are bound as in the stand event's tests
runRegion <- function(folders, params = list(), env = parent.frame()) {
  out <- withr::local_tempdir(.local_envir = env)
  mod <- new.env()
  mod$ppFiles <- character(0)
  testthat::local_mocked_bindings(P = function(sim, ...) SpaDES.core::params(sim)$NRV_summary, .env = env)
  fn <- moduleFn("regionMetrics", mod)
  environment(fn)$P <- P
  ## the functions that read and write `mod`, and the recorder they call
  for (nm in c(".standZoneOutputs", ".writeNrvComparisonCSV")) {
    g <- moduleFn(nm, mod)
    environment(g)$.recordComparison <- moduleFn(".recordComparison", mod)
    environment(fn)[[nm]] <- g
  }
  sim <- SpaDES.core::simInit(
    times = list(start = 0, end = 100),
    params = list(NRV_summary = utils::modifyList(
      list(mode = "region", .plots = "png", .studyAreaName = "R", summaryPeriod = c(0L, 100L), nrvWindow = 0.5,
           regionLayer = "L", regionFolders = folders), params)),
    modules = moduleName, paths = utils::modifyList(testPaths, list(outputPath = file.path(out, "mainSim"))))
  fn(sim)
  file.path(out, "postprocess")
}

test_that("the region event writes the three tables, units.csv and the figures, for each unit and the whole layer", {
  withr::local_package("SpaDES.core")
  root <- withr::local_tempdir()
  fA <- writePart(root, "A", list(u1 = unitA, u2 = unitB)); fB <- writePart(root, "B", list(u1 = unitB))
  pp <- runRegion(c(fA, fB))
  st <- file.path(pp, "csv", "st", "L")
  expect_setequal(list.files(st), c("u1", "u2", "L"))
  one <- function(...) file.path(root, "A", "postprocess", "csv", "st", "L", "u2", ...)
  for (f in c("st.csv", "st_CC.csv", "st_nrvComparison.csv")) {
    expect_true(file.exists(file.path(st, "u1", f)))
    expect_identical(names(utils::read.csv(file.path(st, "u1", f))), names(utils::read.csv(one(f))))
  }
  expect_true(file.exists(file.path(st, "L", "units.csv")))
  ## u1 is in both ELFs
  cc <- utils::read.csv(file.path(st, "u1", "st_CC.csv"))
  expect_equal(cc$value[cc$metric == "biomassTg"], 40)
  ## the whole layer is u1 + u2: 100 + 300 + 300 ha
  w <- utils::read.csv(file.path(st, "L", "units.csv"))
  expect_equal(w$unitHa[w$rep == "CC"], 700)
  expect_true(file.exists(file.path(pp, "figures", "st", "L", "u1", "current_condition_overview.png")))
})

test_that("a region of one part equals that part", {
  withr::local_package("SpaDES.core")
  root <- withr::local_tempdir()
  fA <- writePart(root, "A", list(u1 = unitA))
  pp <- runRegion(fA)
  a <- utils::read.csv(file.path(root, "A", "postprocess", "csv", "st", "L", "u1", "st.csv"))
  b <- utils::read.csv(file.path(pp, "csv", "st", "L", "u1", "st.csv"))
  expect_equal(b$value[order(b$rep, b$time, b$metric)], a$value[order(a$rep, a$time, a$metric)])
  whole <- utils::read.csv(file.path(pp, "csv", "st", "L", "L", "st.csv"))
  expect_equal(whole$value[order(whole$rep, whole$time, whole$metric)], a$value[order(a$rep, a$time, a$metric)])
})

test_that("regionUnits picks the units; a unit that fills a whole ELF is read from that ELF's own tables", {
  withr::local_package("SpaDES.core")
  root <- withr::local_tempdir()
  lmRow <- function(p, mid) data.frame(poly = p, metric = "forest_ed", lo = mid - 1, hi = mid + 1, mid = mid, current = mid,
                                       position = "inside", tested = TRUE)
  fA <- writePart(root, "A", list(u1 = unitA), lm = lmRow("u1", 3))
  ## ELF "B" lies inside u3: it has no u3 folder, its stand tables are the ELF's own, csv/st/B/ (layer "." = none)
  fB <- writePart(root, "B", list(B = unitB), layer = ".", lm = lmRow("u3", 7), lmLayer = "L")
  pp <- runRegion(c(fA, fB))
  expect_setequal(list.files(file.path(pp, "csv", "st", "L")), c("u1", "u3", "L"))
  cc <- utils::read.csv(file.path(pp, "csv", "st", "L", "u3", "st_CC.csv"))
  expect_equal(cc$value[cc$metric == "biomassTg"], 30) ## B alone: A does not reach u3
  lm <- utils::read.csv(file.path(pp, "csv", "lm", "L", "lm_nrvComparison.csv"))
  expect_equal(lm$current[lm$poly == "u3"], 7)
  pp2 <- runRegion(c(fA, fB), list(regionUnits = "u1"))
  expect_setequal(list.files(file.path(pp2, "csv", "st", "L")), c("u1", "L"))
})

test_that("different age-class cutoffs: the age metrics are left out, the rest combined, and it says so", {
  withr::local_package("SpaDES.core")
  root <- withr::local_tempdir()
  unitA$v[["bigOld"]] <- 5; unitB$v[["bigOld"]] <- 6
  fA <- writePart(root, "A", list(u1 = unitA), cutoffs = "0,40,80,120")
  fB <- writePart(root, "B", list(u1 = unitB), cutoffs = "0,32,64,96")
  expect_message(same <- .regionCheckCutOffs(c(fA, fB)), "A: 0,40,80,120; B: 0,32,64,96")
  expect_false(same)
  expect_message(pp <- runRegion(c(fA, fB)), "different age-class cutoffs")
  s <- utils::read.csv(file.path(pp, "csv", "st", "L", "u1", "st.csv"))
  expect_false(any(grepl("^age_|^bigOld$", s$metric)))
  expect_true("lead_Conifer" %in% s$metric)
  expect_equal(s$value[s$metric == "biomassTg" & s$rep == 1 & s$time == 0], 40)
  ## equal cutoffs: nothing is left out, no message
  fC <- writePart(root, "C", list(u1 = unitB), cutoffs = "0,40,80,120")
  expect_no_message(same <- .regionCheckCutOffs(c(fA, fC)))
  expect_true(same)
})
