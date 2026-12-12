## nrvWorkers: how many local workers compute the replicates of each reporting layer (lm, pm, lw,
## sspm). .useNrvWorkers() sets them up for an event and returns the function that undoes it.

test_that("nrvWorkers is an integer parameter that defaults to 1", {
  p <- SpaDES.core::moduleMetadata(module = moduleName, path = modulePath)$parameters
  row <- p[p$paramName == "nrvWorkers", ]
  expect_identical(row$paramClass[[1]], "integer")
  expect_identical(row$default[[1]], 1L)
})

test_that("nrvWorkers starts min(nrvWorkers, replicates) workers, and restore undoes it", {
  old <- future::plan(future::sequential)
  withr::defer(future::plan(old))
  useNrvWorkers <- moduleFn(".useNrvWorkers", new.env())

  restore <- useNrvWorkers(nWorkers = 4L, nUnits = 3L)
  cl <- attr(restore, "cluster")
  expect_length(cl, 3L)
  expect_identical(unlist(parallel::clusterEvalQ(cl, 1L)), rep(1L, 3L))
  restore()
  expect_s3_class(future::plan(), "sequential")
  expect_error(parallel::clusterEvalQ(cl, 1))
})

test_that("while its workers are up, an event's own futures run in-line, and the caller's plan comes back", {
  ## the replicates go to the workers directly (.clusterLapply()); a future started in the event (the
  ## current condition's per-year futures) would send the calls on the stack, the simList among them
  skip_if_not(parallelly::supportsMulticore(), "multicore futures not supported here")
  old <- future::plan(future::multicore, workers = 2L)
  withr::defer(future::plan(old))
  useNrvWorkers <- moduleFn(".useNrvWorkers", new.env())

  restore <- useNrvWorkers(nWorkers = 4L, nUnits = 3L)
  expect_equal(future::nbrOfWorkers(), 1)
  restore()
  expect_equal(future::nbrOfWorkers(), 2)
})

test_that("nrvWorkers = 1 leaves a sequential plan alone", {
  old <- future::plan(future::sequential)
  withr::defer(future::plan(old))
  useNrvWorkers <- moduleFn(".useNrvWorkers", new.env())

  expect_no_warning(restore <- useNrvWorkers(nWorkers = 1L, nUnits = 50L))
  expect_equal(future::nbrOfWorkers(), 1)
  expect_null(attr(restore, "cluster"))
  restore()
  expect_s3_class(future::plan(), "sequential")
})

test_that("nrvWorkers = 1 sets a caller's parallel plan to the cap for all the event's files, as before", {
  skip_if_not(parallelly::supportsMulticore(), "multicore futures not supported here")
  old <- future::plan(future::multicore, workers = 2L)
  withr::defer(future::plan(old))
  useNrvWorkers <- moduleFn(".useNrvWorkers", new.env())

  restore <- useNrvWorkers(nWorkers = 1L, nUnits = 2L, nFiles = 14L)
  expect_equal(future::nbrOfWorkers(), pemisc::optimalClusterNum(5000, 14L))
  expect_null(attr(restore, "cluster"))
  restore()
  expect_equal(future::nbrOfWorkers(), 2)
})

