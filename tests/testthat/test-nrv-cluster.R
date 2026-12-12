## .startNrvCluster(): the local workers for the replicate aggregation and the figures. They start
## without the project's .Rprofile (renv activation took minutes per worker on a busy node, and the
## figure workers then timed out), with this session's library paths, and run nested futures in-line.

test_that("workers skip the project .Rprofile and use this session's libraries", {
  dir <- withr::local_tempdir()
  writeLines("options(nrv.test.profile = TRUE)", file.path(dir, ".Rprofile"))
  withr::local_dir(dir)
  ## named explicitly: under `Rscript --vanilla` (how the tests may be run) R_PROFILE_USER is set
  ## empty, and child R processes inherit that and read no profile whatever their flags
  withr::local_envvar(R_PROFILE_USER = file.path(dir, ".Rprofile"))
  startNrvCluster <- moduleFn(".startNrvCluster", new.env())
  cl <- startNrvCluster(2L)
  withr::defer(parallel::stopCluster(cl))
  got <- parallel::clusterEvalQ(cl, list(opt = getOption("nrv.test.profile"), libs = .libPaths()))
  expect_length(got, 2L)
  for (g in got) {
    expect_null(g$opt)
    expect_identical(g$libs[seq_along(.libPaths())], .libPaths())
  }
})

test_that("a worker runs nested futures sequentially, with one data.table thread", {
  startNrvCluster <- moduleFn(".startNrvCluster", new.env())
  cl <- startNrvCluster(2L)
  withr::defer(parallel::stopCluster(cl))
  old <- future::plan(future::cluster, workers = cl)
  withr::defer(future::plan(old))
  inner <- future::value(future::future(c(future::nbrOfWorkers(), data.table::getDTthreads())))
  expect_identical(as.numeric(inner), c(1, 1))
})
