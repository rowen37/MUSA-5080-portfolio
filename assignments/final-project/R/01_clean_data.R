# MUSA 5080 Final Project, Part 1: data cleaning.
#
# Run from the repository root after downloading the pinned release:
#   source("assignments/final-project/R/00_get_release_data.R")
#   source("assignments/final-project/R/01_clean_data.R")
#
# Inputs  (data/raw/, pinned release v0.1.0):
#   collision_crash_2020_2024.csv, traffic_calming_status_by_segment.geojson,
#   traffic_calming_devices.geojson
# Outputs (data/derived/, not committed; regenerate with this script):
#   crashes_clean.gpkg          one row per kept crash, with its assigned SEG_ID
#   segments_clean.gpkg         one row per SEG_ID, status group, length, device count
#   segment_year_outcomes.csv   SEG_ID x year (2020-2024) crash counts, zeros included
#   cleaning_log.csv            every exclusion step with counts
#
# This script cleans and links the data only. Lags, buffers, ACS features and
# model fitting are later steps.

suppressPackageStartupMessages({
  library(sf)
  library(dplyr)
  library(tidyr)
  library(readr)
})

# ---- Fixed settings ---------------------------------------------------------
data_dir    <- file.path("assignments", "final-project", "data")
raw_dir     <- file.path(data_dir, "raw")
out_dir     <- file.path(data_dir, "derived")
crs_ft      <- 2272        # NAD83 / Pennsylvania South (US survey feet)
philly_cnty <- 67          # PennDOT county code for Philadelphia
snap_ft     <- 75          # maximum crash-to-segment distance
device_ft   <- 50          # maximum device-to-segment distance
tie_ft      <- 1           # segments within 1 ft of the nearest count as tied
years       <- 2020:2024

activated <- c("In Review", "Awaiting Petition", "In Queue",
               "Scheduled", "Complete", "Not Warranted")

if (!file.exists(file.path(raw_dir, "collision_crash_2020_2024.csv")))
  stop("Run from the repository root after R/00_get_release_data.R.")
dir.create(out_dir, recursive = TRUE, showWarnings = FALSE)

log_rows <- list()
log_step <- function(dataset, step, n_in, n_out, rule) {
  log_rows[[length(log_rows) + 1]] <<- data.frame(
    dataset = dataset, step = step, n_in = n_in, n_out = n_out,
    n_removed = n_in - n_out, rule = rule)
}

# ---- 1. Street segments -----------------------------------------------------
seg_raw <- st_read(file.path(raw_dir, "traffic_calming_status_by_segment.geojson"),
                   quiet = TRUE)
stopifnot(nrow(seg_raw) == 41444, !anyNA(seg_raw$SEG_ID),
          all(st_geometry_type(seg_raw) == "LINESTRING"))

# The public layer stores "NULL" status as missing; treat both spellings alike.
seg_raw <- seg_raw |>
  mutate(SegmentStatus = na_if(SegmentStatus, "NULL"),
         status_group = case_when(
           SegmentStatus == "Eligible for review"   ~ "eligible_not_activated",
           SegmentStatus %in% activated             ~ "activated",
           SegmentStatus == "Potentially eligible"  ~ "potentially_eligible",
           SegmentStatus == "Ineligible for review" ~ "ineligible",
           is.na(SegmentStatus)                     ~ "missing"))
stopifnot(!anyNA(seg_raw$status_group))

# 192 SEG_IDs appear twice with identical geometry and block label; 178 of them
# carry two different statuses. Every pair falls inside the "activated" group,
# so the group is unambiguous. Keep one row per SEG_ID and record both statuses.
seg_status <- seg_raw |>
  st_drop_geometry() |>
  group_by(SEG_ID) |>
  summarise(n_records      = n(),
            n_groups       = n_distinct(status_group),
            status_group   = first(status_group),
            status_raw     = paste(sort(unique(coalesce(SegmentStatus, "missing"))),
                                   collapse = " | "),
            status_conflict = n_distinct(coalesce(SegmentStatus, "missing")) > 1,
            Hundred_Block  = first(Hundred_Block),
            .groups = "drop")
stopifnot(all(seg_status$n_groups == 1))   # a conflict across groups would stop here

segments <- seg_raw |>
  arrange(SEG_ID, OBJECTID) |>
  distinct(SEG_ID, .keep_all = TRUE) |>
  select(SEG_ID) |>
  left_join(select(seg_status, -n_groups), by = "SEG_ID") |>
  st_transform(crs_ft) |>
  mutate(length_ft = as.numeric(st_length(geometry)))
log_step("segments", "one row per SEG_ID", nrow(seg_raw), nrow(segments),
         "Duplicate SEG_ID records merged; statuses kept in status_raw")

# ---- 2. Crashes ---------------------------------------------------------------
crash_raw <- read_csv(file.path(raw_dir, "collision_crash_2020_2024.csv"),
                      show_col_types = FALSE, guess_max = 40000)
stopifnot(nrow(crash_raw) == 36303, !anyDuplicated(crash_raw$crn),
          !anyNA(crash_raw$dec_longitude), !anyNA(crash_raw$dec_latitude),
          all(crash_raw$crash_year %in% years))
flag_columns <- c("injury_or_fatal", "fatal_or_susp_serious_inj",
                  "vulnerable_road_user", "pedestrian", "bicycle")
stopifnot(all(vapply(crash_raw[flag_columns],
                     function(x) !anyNA(x) && all(x %in% c(0, 1)), logical(1))),
          !anyNA(crash_raw$relation_to_road))

# 2a. Keep crashes PennDOT codes to Philadelphia County.
crash <- filter(crash_raw, county == philly_cnty)
log_step("crashes", "Philadelphia County only", nrow(crash_raw), nrow(crash),
         "county == 67; drops crashes coded to Montgomery, Delaware and Bucks")

# 2b. Drop crashes whose first harmful event was outside the trafficway
#     (relation_to_road 5, private property); they do not belong to a street.
n_in <- nrow(crash)
crash <- filter(crash, relation_to_road != 5)
log_step("crashes", "on the trafficway", n_in, nrow(crash),
         "relation_to_road != 5 (outside trafficway)")

# 2c. Outcome flags, defined once here and reused everywhere.
#     max_severity_level 8 (injury of unknown severity) counts as an injury;
#     9 (unknown) does not.
crash <- crash |>
  mutate(inj_crash = as.integer(injury_or_fatal == 1),
         ksi_crash = as.integer(fatal_or_susp_serious_inj == 1),
         vru_inj_crash = as.integer(vulnerable_road_user == 1 & injury_or_fatal == 1),
         ped_crash = as.integer(pedestrian == 1),
         bike_crash = as.integer(bicycle == 1),
         severity_unknown = as.integer(max_severity_level == 9)) |>
  st_as_sf(coords = c("dec_longitude", "dec_latitude"), crs = 4326, remove = FALSE) |>
  st_transform(crs_ft)

# ---- 3. Assign each crash to one street segment ------------------------------
# Candidates: every segment within snap_ft. The nearest candidate wins. When
# several segments are within tie_ft of the nearest (typically the legs of an
# intersection), the smallest SEG_ID is taken so the result is reproducible, and
# n_tied_segments records how many legs were tied.
cand <- st_is_within_distance(crash, segments, dist = snap_ft)
pairs <- data.frame(i = rep(seq_along(cand), lengths(cand)), j = unlist(cand))
pairs$dist_ft <- as.numeric(st_distance(crash[pairs$i, ], segments[pairs$j, ],
                                        by_element = TRUE))
pairs$SEG_ID <- segments$SEG_ID[pairs$j]

assign <- pairs |>
  group_by(i) |>
  mutate(min_dist = min(dist_ft)) |>
  filter(dist_ft <= min_dist + tie_ft) |>
  summarise(n_tied_segments = n_distinct(SEG_ID),   # computed before SEG_ID is reduced
            nearest_dist_ft = first(min_dist),
            snap_dist_ft = dist_ft[which.min(SEG_ID)],
            SEG_ID = min(SEG_ID),
            .groups = "drop")

n_in <- nrow(crash)
crash$SEG_ID <- NA_integer_
crash$snap_dist_ft <- NA_real_
crash$nearest_dist_ft <- NA_real_
crash$n_tied_segments <- NA_integer_
crash$SEG_ID[assign$i] <- assign$SEG_ID
crash$snap_dist_ft[assign$i] <- assign$snap_dist_ft
crash$nearest_dist_ft[assign$i] <- assign$nearest_dist_ft
crash$n_tied_segments[assign$i] <- assign$n_tied_segments
unmatched <- crash |> filter(is.na(SEG_ID))
crash <- crash |> filter(!is.na(SEG_ID))
log_step("crashes", "matched to a street segment", n_in, nrow(crash),
         sprintf("selected segment within %d ft; unmatched records excluded", snap_ft))

# ---- 4. Traffic-calming devices (snapshot only) -----------------------------
# Devices have no installation date. Their count describes the 2026 snapshot and
# must not be used to predict 2020-2024 crashes.
dev_raw <- st_read(file.path(raw_dir, "traffic_calming_devices.geojson"), quiet = TRUE)
stopifnot(nrow(dev_raw) == 1925)
dev <- dev_raw |>
  filter(!st_is_empty(geometry), is.na(TYPE) | TYPE != "PLANNED") |>
  st_transform(crs_ft)
log_step("devices", "mapped, not planned", nrow(dev_raw), nrow(dev),
         "empty geometry and TYPE == PLANNED removed")
near_seg <- st_nearest_feature(dev, segments)
dev$SEG_ID <- segments$SEG_ID[near_seg]
dev$dist_ft <- as.numeric(st_distance(dev, segments[near_seg, ], by_element = TRUE))
n_in <- nrow(dev)
dev <- filter(dev, dist_ft <= device_ft)
log_step("devices", "matched to a street segment", n_in, nrow(dev),
         sprintf("nearest segment within %d ft", device_ft))

segments <- segments |>
  left_join(count(st_drop_geometry(dev), SEG_ID, name = "n_devices_2026"), by = "SEG_ID") |>
  mutate(n_devices_2026 = coalesce(n_devices_2026, 0L))

# ---- 5. Segment-year outcome panel ------------------------------------------
counts <- crash |>
  st_drop_geometry() |>
  group_by(SEG_ID, year = crash_year) |>
  summarise(n_crash = n(),
            n_inj = sum(inj_crash),
            n_ksi = sum(ksi_crash),
            n_vru_inj = sum(vru_inj_crash),
            n_ped = sum(ped_crash),
            n_bike = sum(bike_crash),
            n_severity_unknown = sum(severity_unknown),
            .groups = "drop")

panel <- expand_grid(SEG_ID = segments$SEG_ID, year = years) |>
  left_join(counts, by = c("SEG_ID", "year")) |>
  mutate(across(starts_with("n_"), ~ coalesce(.x, 0L)))
stopifnot(nrow(panel) == nrow(segments) * length(years),
          sum(panel$n_crash) == nrow(crash))

# ---- 6. Write outputs --------------------------------------------------------
st_write(crash, file.path(out_dir, "crashes_clean.gpkg"), delete_dsn = TRUE, quiet = TRUE)
st_write(segments, file.path(out_dir, "segments_clean.gpkg"), delete_dsn = TRUE, quiet = TRUE)
write_csv(panel, file.path(out_dir, "segment_year_outcomes.csv"))
cleaning_log <- bind_rows(log_rows)
write_csv(cleaning_log, file.path(out_dir, "cleaning_log.csv"))
write_csv(st_drop_geometry(unmatched), file.path(out_dir, "crashes_unmatched.csv"))

print(cleaning_log)
message(sprintf("Kept %d crashes on %d segments; %d crashes tied at intersections; panel %d rows.",
                nrow(crash), nrow(segments), sum(crash$n_tied_segments > 1), nrow(panel)))
