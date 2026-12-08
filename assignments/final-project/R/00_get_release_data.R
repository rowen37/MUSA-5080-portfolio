release_url <- paste0(
  "https://github.com/rowen37/MUSA-5080-portfolio/releases/download/",
  "final-project-data-v0.1.0/final-project-data-v0.1.0.zip"
)

data_dir <- file.path("assignments", "final-project", "data")
dir.create(data_dir, recursive = TRUE, showWarnings = FALSE)

options(timeout = max(600, getOption("timeout")))
archive <- tempfile(fileext = ".zip")
download.file(release_url, archive, mode = "wb", quiet = FALSE)
# Keep the repository's own data instructions when restoring the release.
entries <- unzip(archive, list = TRUE)$Name
unzip(archive, files = entries[!grepl("(^|/)README[.]md$", entries)], exdir = data_dir)

required <- c(
  file.path(data_dir, "raw", "collision_crash_2020_2024.csv"),
  file.path(data_dir, "raw", "traffic_calming_status_by_segment.geojson"),
  file.path(data_dir, "raw", "traffic_calming_devices.geojson"),
  file.path(data_dir, "derived", "traffic_calming_status_counts.csv")
)

missing <- required[!file.exists(required)]
if (length(missing) > 0) {
  stop("Missing expected release files: ", paste(missing, collapse = ", "))
}

message("Starter data ready in ", normalizePath(data_dir))
