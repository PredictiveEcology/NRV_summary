## .writeRepDataset(spec_fn = , cluster = ): given the event's cluster, each replicate of a dataset is a
## plain-data spec (an nrvtools producer and its arguments) computed on one of its workers; else
## compute_fn() computes them here, as before. Parallel output must equal sequential output, the worker
## must carry no module state, only its task may go to it, and a failing replicate must name its
## dataset and replicate.

## 3 replicates x 2 years of a 6 x 6 vegetation-type map, in repNN/ folders, and two subregions
parallelFixture <- function(dir) {
  lv <- data.frame(ID = 1:3, values = c("Decid", "Pine", "Fir"))
  files <- list()
  for (r in 1:3) {
    repID <- sprintf("rep%02d", r)
    rd <- file.path(dir, repID)
    dir.create(rd)
    files[[repID]] <- vapply(c(700L, 800L), function(y) {
      set.seed(r * 1000L + y)
      m <- terra::rast(nrows = 6, ncols = 6, xmin = 0, xmax = 600, ymin = 0, ymax = 600,
                       crs = "EPSG:3857", vals = sample(1:3, 36, replace = TRUE))
      levels(m) <- lv
      f <- file.path(rd, sprintf("vegTypeMap_year%04d.tif", y))
      terra::writeRaster(m, f, overwrite = TRUE)
      f
    }, character(1))
  }
  square <- function(x0) {
    sf::st_polygon(list(rbind(c(x0, 0), c(x0 + 300, 0), c(x0 + 300, 600), c(x0, 600), c(x0, 0))))
  }
  polys <- sf::st_sf(Name = c("A", "B"), geometry = sf::st_sfc(square(0), square(300), crs = "EPSG:3857"))
  list(files = files, polys = polys)
}

## landscape metrics of one replicate, as landscapeMetrics() builds them
lmSpecFn <- function(fx) {
  function(repID) {
    list(
      fun = "nrv_metrics_landscape",
      args = list(summaryPolys = fx$polys, polyCol = "Name", vtm = fx$files[[repID]],
                  funList = list("lsm_l_area_mn", "lsm_l_ai", "lsm_l_ed")),
      cacheExtra = NULL
    )
  }
}

## the same, computed in this process, as the events' compute_fn does (without Cache())
lmComputeFn <- function(fx) {
  function(repID) {
    sp <- lmSpecFn(fx)(repID)
    do.call(nrvtools::nrv_metrics_landscape, sp$args)
  }
}

## .writeRepDataset with the module's unqualified helpers bound, as in test-nrv-window.R
writeRepDatasetFn <- function() {
  wrd <- moduleFn(".writeRepDataset", new.env())
  environment(wrd)$tidy_nrv_metrics <- nrvtools::tidy_nrv_metrics
  environment(wrd)$write_nrv_parquet <- nrvtools::write_nrv_parquet
  wrd
}

## every partition of a dataset, rows sorted, keyed by partition path
readPartitions <- function(root) {
  files <- sort(list.files(root, "\\.parquet$", recursive = TRUE))
  stats::setNames(lapply(files, function(f) {
    d <- as.data.frame(arrow::read_parquet(file.path(root, f)))
    d <- d[do.call(order, c(unname(as.list(d)), method = "radix")), , drop = FALSE]
    rownames(d) <- NULL
    d
  }), files)
}

## a 2-worker cluster for the duration of the calling test
local2Cluster <- function(env = parent.frame()) {
  startNrvCluster <- moduleFn(".startNrvCluster", new.env())
  cl <- startNrvCluster(2L)
  withr::defer(parallel::stopCluster(cl), envir = env)
  cl
}

test_that("replicates written in parallel equal those written one at a time", {
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  wrd <- writeRepDatasetFn()
  seqRoot <- file.path(dir, "_aggregates", "lm_seq")
  parRoot <- file.path(dir, "_aggregates", "lm_par")

  old <- future::plan(future::sequential)
  wrd(seqRoot, names(fx$files), lmComputeFn(fx), spec_fn = lmSpecFn(fx))
  future::plan(old)
  cl <- local2Cluster()
  wrd(parRoot, names(fx$files), lmComputeFn(fx), spec_fn = lmSpecFn(fx), cluster = cl)

  seqParts <- readPartitions(seqRoot)
  expect_identical(names(seqParts), paste0("replicate=", names(fx$files), "/part-0.parquet"))
  expect_gt(sum(vapply(seqParts, nrow, integer(1))), 0L)
  expect_identical(readPartitions(parRoot), seqParts)
})

test_that("the worker carries no module state", {
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  detachedFn <- moduleFn(".detachedFn", new.env())
  worker <- detachedFn(moduleFn(".repPartitionWorker", new.env()))
  expect_identical(parent.env(environment(worker)), globalenv())
  expect_lt(length(serialize(list(worker, lmSpecFn(fx)("rep01")), NULL)), 1e6)
})

test_that("the worker carries no source references", {
  ## parsed with keep.source (as an installed package or a code-checking parse keeps it), a function's
  ## srcref holds the whole parsed file, parse data included: MBs sent with every replicate
  detachedFn <- moduleFn(".detachedFn", new.env())
  f <- eval(parse(text = "function(x) {\n  x + 1\n}", keep.source = TRUE)[[1L]])
  expect_false(is.null(attr(f, "srcref")))
  g <- detachedFn(f)
  expect_null(attr(g, "srcref"))
  expect_identical(g(1), 2)
})

test_that("a failing replicate names its dataset and replicate", {
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  fx$files[["rep02"]] <- file.path(dir, "rep02", c("missing_year0700.tif", "missing_year0800.tif"))
  wrd <- writeRepDatasetFn()
  root <- file.path(dir, "_aggregates", "lm_bad")
  cl <- local2Cluster()
  expect_error(
    wrd(root, names(fx$files), lmComputeFn(fx), spec_fn = lmSpecFn(fx), cluster = cl),
    "nrv_metrics_landscape failed for lm_bad, replicate rep02"
  )
})

test_that("a single replicate is computed in this process, by compute_fn", {
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  wrd <- writeRepDatasetFn()
  ccSpec <- function(repID) lmSpecFn(fx)("rep01")
  calls <- 0L
  ccCompute <- function(repID) {
    calls <<- calls + 1L
    lmComputeFn(fx)("rep01")
  }
  seqRoot <- file.path(dir, "_aggregates", "lm_cc_seq")
  parRoot <- file.path(dir, "_aggregates", "lm_cc_par")

  old <- future::plan(future::sequential)
  wrd(seqRoot, "CC", ccCompute, spec_fn = ccSpec)
  future::plan(old)
  cl <- local2Cluster()
  wrd(parRoot, "CC", ccCompute, spec_fn = ccSpec, cluster = cl)
  expect_identical(calls, 2L)

  expect_identical(names(readPartitions(parRoot)), "replicate=CC/part-0.parquet")
  expect_identical(readPartitions(parRoot), readPartitions(seqRoot))
})

test_that("a caller's multi-worker plan computes the replicates here unless given the cluster", {
  ## nrvWorkers = 1 keeps the old code path whatever plan the caller set (the events pass a cluster
  ## only when they started the workers themselves)
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  wrd <- writeRepDatasetFn()
  calls <- 0L
  compute <- function(repID) {
    calls <<- calls + 1L
    lmComputeFn(fx)(repID)
  }
  cl <- local2Cluster()
  old <- future::plan(future::cluster, workers = cl)
  withr::defer(future::plan(old))
  wrd(file.path(dir, "_aggregates", "lm_caller_plan"), names(fx$files), compute, spec_fn = lmSpecFn(fx))
  expect_identical(calls, 3L)
})

test_that("arguments every replicate shares go to the workers once, in a file", {
  ## a landbase layer's polygons serialize to ~150 MB; sent inside every replicate's future they
  ## made the calling process spend its time serializing while the workers waited
  shareSpecArgs <- moduleFn(".shareSpecArgs", new.env())
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  big <- fx$polys
  big$pad <- list(stats::runif(1e6), stats::runif(1e6)) ## ~16 MB, as a large layer would be
  specs <- lapply(c("rep01", "rep02", "rep03"), function(r) {
    list(fun = "nrv_metrics_landscape",
         args = list(summaryPolys = big, polyCol = "Name", vtm = paste0(r, ".tif")),
         cacheExtra = NULL)
  })

  sh <- shareSpecArgs(specs, dir = dir)

  expect_true(file.exists(sh$file))
  expect_null(sh$specs[[1]]$args$summaryPolys)
  expect_lt(length(serialize(sh$specs[[1]], NULL)), 1e5)
  expect_identical(vapply(sh$specs, function(s) s$args$vtm, ""), c("rep01.tif", "rep02.tif", "rep03.tif"))
  expect_identical(unique(vapply(sh$specs, function(s) s$shared, "")), sh$file)
  shared <- qs2::qs_read(sh$file)
  expect_identical(shared$summaryPolys, big)
  expect_identical(shared$polyCol, "Name")

  ## one spec, or nothing shared: unchanged, no file
  one <- shareSpecArgs(specs[1], dir = dir)
  expect_identical(one$specs, specs[1])
  expect_identical(one$file, character(0))
})

test_that("a replicate's worker gets its task, not the calling stack", {
  ## future (1.82.0) sends with every future the calls on the stack. Inside a SpaDES event they hold
  ## the simList, which went to a worker with every replicate (~3 GB each, for a few KB of task).
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  wrd <- writeRepDatasetFn()
  cl <- local2Cluster()
  root <- file.path(dir, "_aggregates", "lm_stack")
  caller <- function(big) wrd(root, names(fx$files), lmComputeFn(fx), spec_fn = lmSpecFn(fx), cluster = cl)

  before <- bytesSent(cl)
  do.call(caller, list(stats::runif(5e6))) ## 40 MB held by calls on the stack
  expect_lt(bytesSent(cl) - before, 5e6)
  expect_identical(names(readPartitions(root)), paste0("replicate=", names(fx$files), "/part-0.parquet"))
})

test_that("the dataset's folder is made before its replicates go to the workers", {
  ## workers making it at once raced on CI (EACCES on a folder another worker was making)
  dir <- withr::local_tempdir()
  fx <- parallelFixture(dir)
  wrd <- writeRepDatasetFn()
  root <- file.path(dir, "_aggregates", "lm_mkdir")
  made <- NA
  environment(wrd)$.clusterLapply <- function(cl, X, fun, ...) {
    made <<- dir.exists(root)
    list()
  }
  wrd(root, names(fx$files), lmComputeFn(fx), spec_fn = lmSpecFn(fx), cluster = list("a cluster"))
  expect_true(made)
})

test_that("messages and warnings on the workers reach the caller, and values come back in order", {
  clusterLapply <- moduleFn(".clusterLapply", new.env())
  cl <- local2Cluster()
  f <- function(x) {
    message("working on ", x)
    warning("odd ", x, call. = FALSE)
    x * 2
  }
  environment(f) <- globalenv()
  msgs <- character(0)
  warns <- character(0)

  out <- withCallingHandlers(
    clusterLapply(cl, list(1, 2, 3), f),
    message = function(m) {
      msgs <<- c(msgs, conditionMessage(m))
      invokeRestart("muffleMessage")
    },
    warning = function(w) {
      warns <<- c(warns, conditionMessage(w))
      invokeRestart("muffleWarning")
    }
  )

  expect_identical(out, list(2, 4, 6))
  expect_setequal(msgs, paste0("working on ", 1:3, "\n"))
  expect_setequal(warns, paste("odd", 1:3))
})
