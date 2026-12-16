## Bytes this process has sent on its TCP connections (to a cluster's workers, among others), read
## from `ss` (Linux). Skips the test where `ss` is missing or cannot see the connections to `cl`.
bytesSent <- function(cl) {
  testthat::skip_if_not(identical(Sys.info()[["sysname"]], "Linux"), "counts bytes with ss, on Linux only")
  testthat::skip_if(!nzchar(Sys.which("ss")), "ss is not available")
  out <- suppressWarnings(system2("ss", "-tnpi", stdout = TRUE, stderr = FALSE))
  i <- grep(sprintf("pid=%d,", Sys.getpid()), out, fixed = TRUE)
  testthat::skip_if(length(i) < length(cl), "ss does not show this process's connections to its workers")
  info <- out[pmin(i + 1L, length(out))]
  info <- info[grepl("bytes_sent:", info, fixed = TRUE)]
  sum(as.numeric(sub(".*bytes_sent:([0-9]+).*", "\\1", info)))
}
