# MUSA 5080 Final Project, Part 1b: feature engineering for the segment-year model.
#
# Run from the repository root after R/01_clean_data.R:
#   source("assignments/final-project/R/02_build_features.R")
#
# Needs a Census API key: tidycensus::census_api_key("...", install = TRUE)
#
# Unit: street segment (SEG_ID) x target year. Target years are 2021-2024, so every
# lagged feature for year t is built only from crashes in years before t.
#
# Inputs  data/derived/{segments_clean.gpkg, crashes_clean.gpkg, segment_year_outcomes.csv}
#         plus three downloads saved once to data/external/ (street centerlines,
#         planning districts, SEPTA stations) and historical ACS 2015-2019 5-year tract data (released 2020-12-10).
# Outputs data/derived/model_panel.csv        one row per SEG_ID x target year
#         data/derived/segment_features.gpkg  static segment features with geometry
#         data/derived/feature_dictionary.csv every model_panel column explained

suppressPackageStartupMessages({
  library(sf)
  library(dplyr)
  library(tidyr)
  library(readr)
  library(tidycensus)
  library(FNN)
})

# ---- Fixed settings ---------------------------------------------------------
data_dir  <- file.path("assignments", "final-project", "data")
der_dir   <- file.path(data_dir, "derived")
ext_dir   <- file.path(data_dir, "external")
crs_ft    <- 2272
target_years <- 2021:2024     # 2020 is used only as the first lag year
nbr_ft    <- 500              # buffer for neighbouring injury crashes
knn_k     <- 3                # nearest injury crashes for the kNN distance
station_ft <- 1320            # quarter mile around each segment
acs_year  <- 2019             # ACS 2015-2019; available before all target years
min_tract_pop <- 100          # tracts below this population get imputed ACS rates
drivable_class <- c(1, 2, 3, 4, 5, 9, 10)   # classes used to count intersection legs

if (!file.exists(file.path(der_dir, "segment_year_outcomes.csv")))
  stop("Run R/01_clean_data.R first, from the repository root.")
dir.create(ext_dir, recursive = TRUE, showWarnings = FALSE)
options(timeout = max(600, getOption("timeout")))

segments <- st_read(file.path(der_dir, "segments_clean.gpkg"), quiet = TRUE)
crashes  <- st_read(file.path(der_dir, "crashes_clean.gpkg"), quiet = TRUE)
panel    <- read_csv(file.path(der_dir, "segment_year_outcomes.csv"), show_col_types = FALSE)
stopifnot(st_crs(segments)$epsg == crs_ft, st_crs(crashes)$epsg == crs_ft)

# Segment midpoints, used to attach area-level features (tract, district).
mid <- st_cast(st_line_sample(st_geometry(segments), sample = 0.5), "POINT")
stopifnot(length(mid) == nrow(segments))

# Cache complete layers atomically. If the ArcGIS Hub export is unavailable,
# resolve its official ArcGIS item and page the underlying service by object ID.
# All requests here are public; credentials are never included in output logs.
arcgis_layer_pages <- function(dataset_id) {
  item_id <- sub("_[0-9]+$", "", dataset_id)
  layer_id <- sub("^.*_", "", dataset_id)
  meta <- jsonlite::fromJSON(paste0("https://www.arcgis.com/sharing/rest/content/items/",
                                    item_id, "?f=json"))
  if (is.null(meta$url) || !is.null(meta$error)) stop("Cannot resolve ArcGIS item: ", item_id)
  service <- sub("/$", "", meta$url)
  if (!grepl("/[0-9]+$", service)) service <- paste0(service, "/", layer_id)
  ids <- jsonlite::fromJSON(paste0(service, "/query?f=json&where=1%3D1&returnIdsOnly=true"))
  if (is.null(ids$objectIds) || !is.null(ids$error)) stop("Cannot list ArcGIS features: ", service)
  object_ids <- sort(unique(ids$objectIds))
  pages <- split(object_ids, ceiling(seq_along(object_ids) / 500L))
  chunks <- lapply(seq_along(pages), function(i) {
    url <- paste0(service, "/query?f=geojson&outFields=*&returnGeometry=true&outSR=4326&objectIds=",
                  paste(pages[[i]], collapse = ","))
    message(sprintf("ArcGIS service page %d/%d", i, length(pages)))
    st_read(url, quiet = TRUE)
  })
  x <- do.call(rbind, chunks)
  if (nrow(x) != length(object_ids)) stop("Incomplete ArcGIS download: ", dataset_id)
  x
}
get_layer <- function(url, file) {
  path <- file.path(ext_dir, file)
  if (!file.exists(path)) {
    tmp <- paste0(path, ".tmp.geojson")
    x <- tryCatch({
      download.file(url, tmp, mode = "wb", quiet = TRUE)
      layer <- st_read(tmp, quiet = TRUE)
      if (nrow(layer) == 0) stop("Empty Hub export")
      layer
    }, error = function(e) {
      message("Hub export unavailable; trying official service pagination for ", file)
      dataset_id <- sub("^.*datasets/([^/]+)/.*$", "\\1", url)
      arcgis_layer_pages(dataset_id)
    })
    if (file.exists(tmp)) unlink(tmp)
    st_write(x, tmp, driver = "GeoJSON", quiet = TRUE)
    if (!file.rename(tmp, path)) stop("Cannot save downloaded layer: ", file)
  }
  x <- st_read(path, quiet = TRUE)
  names(x)[names(x) != attr(x, "sf_column")] <- tolower(names(x)[names(x) != attr(x, "sf_column")])
  x
}
hub <- function(id) paste0("https://hub.arcgis.com/api/v3/datasets/", id,
                           "/downloads/data?format=geojson&spatialRefId=4326&where=1%3D1")

# ---- 1. Street centerline attributes (OpenDataPhilly) ------------------------
cl <- get_layer(hub("c36d828494cd44b5bd8b038be696c839_0"), "street_centerlines.geojson")
stopifnot(all(c("seg_id", "class", "oneway", "responsibl", "fnode_", "tnode_") %in% names(cl)))
cl <- st_drop_geometry(cl) |> arrange(seg_id) |> distinct(seg_id, .keep_all = TRUE)

# Intersection legs: how many drivable segments meet at each end node.
drivable <- filter(cl, class %in% drivable_class)
node_deg <- data.frame(node = c(drivable$fnode_, drivable$tnode_)) |>
  filter(!is.na(node), node > 0) |> count(node, name = "degree")

cl_attr <- cl |>
  arrange(seg_id) |>
  distinct(seg_id, .keep_all = TRUE) |>
  left_join(rename(node_deg, fnode_ = node, deg_from = degree), by = "fnode_") |>
  left_join(rename(node_deg, tnode_ = node, deg_to = degree), by = "tnode_") |>
  transmute(SEG_ID = seg_id,
            road_class = case_when(class == 1 ~ "Expressway",
                                   class == 2 ~ "Major arterial",
                                   class == 3 ~ "Minor arterial",
                                   class == 4 ~ "Collector",
                                   class == 5 ~ "Local",
                                   TRUE       ~ "Other"),
            oneway = oneway,
            state_road = as.integer(toupper(trimws(responsibl)) == "STATE"),
            n_intersections = if_else(!is.na(fnode_) & fnode_ > 0 & !is.na(tnode_) & tnode_ > 0,
              as.integer(coalesce(deg_from, 0L) >= 3) + as.integer(coalesce(deg_to, 0L) >= 3),
              NA_integer_))

segments <- left_join(segments, cl_attr, by = "SEG_ID")
match_rate <- mean(!is.na(segments$road_class))
message(sprintf("Centerline match rate: %.1f%%", match_rate * 100))
stopifnot(match_rate > 0.95)
segments <- segments |>
  mutate(centerline_matched = as.integer(!is.na(road_class)),
         road_class = coalesce(road_class, "Unmatched"))

# ---- 2. ACS tract characteristics (tidycensus) -------------------------------
# 2019 ACS 5-year estimates and their 2019 tract geometry are a fixed historical
# baseline. A 2023 ACS release would leak future information into these targets.
acs_path <- file.path(ext_dir, paste0("acs_", acs_year, "_5year_philadelphia_tracts.gpkg"))
if (!file.exists(acs_path)) {
  if (!nzchar(Sys.getenv("CENSUS_API_KEY"))) stop("Set CENSUS_API_KEY to download ACS, or restore the ACS cache.")
  tracts_raw <- get_acs(
    geography = "tract", state = "PA", county = "Philadelphia", year = acs_year,
    survey = "acs5", variables = c(
      total_pop = "B01003_001", med_inc = "B19013_001",
      occ_units = "B25003_001", renter_occ = "B25003_003",
      hh_total = "B08201_001", hh_no_veh = "B08201_002",
      commute_total = "B08301_001", commute_transit = "B08301_010",
      commute_walk = "B08301_019", pov_universe = "B17001_001",
      pov_below = "B17001_002", pop_under18 = "B09001_001",
      race_total = "B03002_001", nh_white = "B03002_003"),
    output = "wide", geometry = TRUE)
  tmp <- paste0(acs_path, ".tmp.gpkg")
  st_write(tracts_raw, tmp, delete_dsn = TRUE, quiet = TRUE)
  if (!file.rename(tmp, acs_path)) stop("Cannot save historical ACS cache")
}
tracts <- st_read(acs_path, quiet = TRUE) |> st_transform(crs_ft) |> arrange(GEOID)
# Convert Census negative sentinels and nonfinite estimates to missing before
# calculating rates. A zero population/density is real; a zero denominator is not a rate.
estimate_cols <- grep("E$", names(tracts), value = TRUE)
for (v in estimate_cols) {
  if (is.numeric(tracts[[v]])) tracts[[v]][!is.finite(tracts[[v]]) | tracts[[v]] < 0] <- NA_real_
}
rate <- function(num, den) {
  ans <- 100 * num / den
  ans[!is.finite(ans) | !is.finite(den) | den <= 0 | num < 0 | ans < 0 | ans > 100] <- NA_real_
  ans
}
tracts$area_sqmi <- as.numeric(st_area(tracts)) / 27878400
tracts <- tracts |>
  mutate(pop_density_sqmi = total_popE / area_sqmi,
         med_inc = med_incE,
         pct_renter = rate(renter_occE, occ_unitsE),
         pct_no_vehicle = rate(hh_no_vehE, hh_totalE),
         pct_transit_walk = rate(commute_transitE + commute_walkE, commute_totalE),
         pct_poverty = rate(pov_belowE, pov_universeE),
         pct_under18 = rate(pop_under18E, total_popE),
         pct_nonwhite = 100 - rate(nh_whiteE, race_totalE))
acs_vars <- c("med_inc", "pct_renter", "pct_no_vehicle", "pct_transit_walk",
              "pct_poverty", "pct_under18", "pct_nonwhite")
context_vars <- c("pop_density_sqmi", acs_vars)
tracts$acs_low_population <- as.integer(!is.na(tracts$total_popE) & tracts$total_popE < min_tract_pop)
tracts$acs_missing <- as.integer(rowSums(!is.finite(as.matrix(st_drop_geometry(tracts)[, context_vars]))) > 0)
tracts$acs_imputed <- as.integer(tracts$acs_low_population == 1 | tracts$acs_missing == 1)
# Use only valid historical ACS values as donors; no crash outcome enters imputation.
# For low-population tracts replace the income/rates, but retain their real low density.
for (v in context_vars) {
  missing <- !is.finite(tracts[[v]])
  donor <- !missing & tracts$acs_low_population == 0
  replace <- missing | (v %in% acs_vars & tracts$acs_low_population == 1)
  if (any(replace)) {
    if (!any(donor)) stop("No valid historical ACS donors for ", v)
    tracts[[v]][replace] <- median(tracts[[v]][donor])
  }
}
stopifnot(all(is.finite(as.matrix(st_drop_geometry(tracts)[, context_vars]))))
message(sprintf("ACS %d: %d tracts; %d low-population, %d with missing/invalid values; %d imputed.",
                acs_year, nrow(tracts), sum(tracts$acs_low_population),
                sum(tracts$acs_missing), sum(tracts$acs_imputed)))
# For a boundary tie, ordered GEOID gives a stable source order.
segments$GEOID <- tracts$GEOID[st_nearest_feature(mid, tracts)]
segments <- left_join(segments, st_drop_geometry(tracts)[, c("GEOID", context_vars,
                         "acs_imputed", "acs_low_population", "acs_missing")], by = "GEOID")

# ---- 3. Planning district (OpenDataPhilly), for fixed effects and spatial CV --
pd <- get_layer(hub("0960ea0f38f44146bb562f2b212075aa_0"), "planning_districts.geojson") |>
  st_transform(crs_ft)
stopifnot("dist_name" %in% names(pd), nrow(pd) == 18)
segments$planning_district <- pd$dist_name[st_nearest_feature(mid, pd)]

# ---- 4. SEPTA stations (same sources as Assignment 4) -------------------------
odp <- function(id) paste0("https://opendata.arcgis.com/api/v3/datasets/", id,
                           "/downloads/data?format=geojson&spatialRefId=4326")
stations <- bind_rows(
  get_layer(odp("dd2afb618d804100867dfe0669383159_0"), "septa_trolley.geojson") |> select(),
  get_layer(odp("cf49c62fbc17430aa818e900556d207e_0"), "septa_regional_rail.geojson") |> select(),
  get_layer(odp("af52d74b872045d0abb4a6bbbb249453_0"), "septa_rapid_transit.geojson") |> select()
)
stations <- stations[!st_is_empty(stations), ]
stopifnot(all(st_geometry_type(stations) == "POINT"))
n_station_records <- nrow(stations)
stations <- stations[!duplicated(st_as_binary(st_geometry(stations))), ] |> st_transform(crs_ft)
message(sprintf("SEPTA: %d records, %d distinct coordinate locations after exact-geometry deduplication.",
                n_station_records, nrow(stations)))

near_st <- st_nearest_feature(segments, stations)
segments$dist_station_ft <- as.numeric(st_distance(segments, stations[near_st, ], by_element = TRUE))
segments$n_stations_qtr_mi <- lengths(st_is_within_distance(segments, stations, dist = station_ft))

stopifnot(all(is.finite(segments$length_ft)), all(segments$length_ft > 0))
segments <- mutate(segments, log_length = log(length_ft))

# ---- 5. Temporal lags of the segment's own crashes ---------------------------
lags <- panel |>
  arrange(SEG_ID, year) |>
  group_by(SEG_ID) |>
  mutate(inj_lag1      = dplyr::lag(n_inj, 1),
         inj_lag2      = dplyr::lag(n_inj, 2),
         crash_lag1    = dplyr::lag(n_crash, 1),
         ksi_lag1      = dplyr::lag(n_ksi, 1),
         vru_inj_lag1  = dplyr::lag(n_vru_inj, 1),
         inj_prior_sum = cumsum(n_inj) - n_inj,           # all earlier years
         prior_years   = row_number() - 1L,
         inj_prior_mean = if_else(prior_years > 0, inj_prior_sum / prior_years, NA_real_)) |>
  ungroup()

# ---- 6. Spatial lags from the previous year ----------------------------------
# For target year t: injury crashes in year t-1 within 500 ft of the segment,
# not counting crashes assigned to the segment itself, and the mean distance from
# the segment midpoint to the 3 nearest injury crashes in year t-1.
mid_xy <- st_coordinates(mid)
spatial_lags <- lapply(target_years - 1, function(y) {
  message(sprintf("Building spatial features for target %d using %d crashes...", y + 1L, y))
  inj_y <- filter(crashes, crash_year == y, inj_crash == 1)
  stopifnot(nrow(inj_y) >= knn_k)
  own <- panel |> filter(year == y) |> select(SEG_ID, n_inj)
  within <- lengths(st_is_within_distance(segments, inj_y, dist = nbr_ft))
  knn <- get.knnx(st_coordinates(inj_y), mid_xy, k = knn_k)$nn.dist
  data.frame(SEG_ID = segments$SEG_ID, year = y + 1L, within = within,
             knn_inj_dist_lag1 = rowMeans(knn)) |>
    left_join(own, by = "SEG_ID") |>
    transmute(SEG_ID, year, nbr_inj_500ft_lag1 = within - n_inj, knn_inj_dist_lag1)
})
spatial_lags <- bind_rows(spatial_lags)
stopifnot(all(spatial_lags$nbr_inj_500ft_lag1 >= 0))

# ---- 7. Assemble the model panel ----------------------------------------------
static <- segments |>
  st_drop_geometry() |>
  select(SEG_ID, length_ft, log_length, road_class, oneway, state_road, n_intersections, centerline_matched,
         GEOID, planning_district, pop_density_sqmi, all_of(acs_vars), acs_imputed, acs_low_population, acs_missing,
         dist_station_ft, n_stations_qtr_mi,
         audit_status_group = status_group, audit_n_devices_2026 = n_devices_2026)

model_panel <- lags |>
  filter(year %in% target_years) |>
  mutate(any_inj = as.integer(n_inj > 0)) |>
  left_join(spatial_lags, by = c("SEG_ID", "year")) |>
  left_join(static, by = "SEG_ID") |>
  select(SEG_ID, year, n_inj, any_inj, n_ksi, n_vru_inj, n_crash,
         inj_lag1, inj_lag2, crash_lag1, ksi_lag1, vru_inj_lag1, inj_prior_sum, inj_prior_mean,
         nbr_inj_500ft_lag1, knn_inj_dist_lag1, everything(), -n_ped, -n_bike, -prior_years)

stopifnot(nrow(model_panel) == nrow(segments) * length(target_years),
          !anyNA(model_panel$inj_lag1), !anyNA(model_panel$nbr_inj_500ft_lag1),
          !anyNA(model_panel$knn_inj_dist_lag1))

write_csv(model_panel, file.path(der_dir, "model_panel.csv"))
st_write(segments, file.path(der_dir, "segment_features.gpkg"), delete_dsn = TRUE, quiet = TRUE)

# The modeling table deliberately includes targets and audit fields. Export an
# explicit allowlist: never fit a target against every remaining column using ~ .
historical_predictors <- c("inj_lag1", "crash_lag1", "ksi_lag1", "vru_inj_lag1",
  "inj_prior_sum", "inj_prior_mean", "nbr_inj_500ft_lag1", "knn_inj_dist_lag1",
  context_vars, "acs_imputed", "acs_low_population", "acs_missing")
snapshot_covariates <- c("length_ft", "log_length", "road_class", "oneway", "state_road",
  "n_intersections", "centerline_matched", "dist_station_ft", "n_stations_qtr_mi")
outcomes <- intersect(c("n_inj", "any_inj", "n_ksi", "n_vru_inj", "n_crash", "n_severity_unknown"), names(model_panel))
identifiers <- c("SEG_ID", "year", "GEOID", "planning_district")
audit_fields <- grep("^audit_", names(model_panel), value = TRUE)
stopifnot(!any(c(outcomes, identifiers, audit_fields) %in% historical_predictors),
          all(historical_predictors %in% names(model_panel)),
          !anyNA(model_panel[, historical_predictors]),
          all(is.na(model_panel$inj_lag2[model_panel$year == 2021])),
          !anyNA(model_panel$inj_lag2[model_panel$year > 2021]))
spec <- list(
  unit = "SEG_ID x target year", target_years = target_years,
  primary_count_target = "n_inj", primary_binary_target = "any_inj",
  default_historical_predictors = historical_predictors,
  optional_lag2_predictor = list(column = "inj_lag2", usable_target_years = 2022:2024,
    rule = "2021 is NA because 2019 crash history is unavailable; never replace with zero."),
  optional_current_snapshot_covariates = snapshot_covariates,
  grouping_fields = c("GEOID", "planning_district"),
  time_index = "year",
  forbidden_predictors = c(outcomes, audit_fields, "SEG_ID"),
  outcome_columns = outcomes, identifiers_not_automatic_predictors = identifiers,
  formula_rule = "Choose one target and explicit named predictors; never use target ~ . on model_panel.",
  temporal_validation = "Use out-of-time folds; every crash feature uses years strictly before its target. Treat previous-year records as available only after the source reporting lag.",
  acs = list(vintage = acs_year, period = "2015-2019", release_date = "2020-12-10",
             geography = "2019 Census tract geometry", imputation = "Historical citywide tract medians; low population and invalid data flagged separately."),
  limitations = c("Analysis units and crash snapping use the current segment network; this is a retrospective analysis on a fixed current network, not a reconstruction of every historical street.",
    "Current road, length and station covariates are excluded from the default historical predictor list; including them requires declaring snapshot-based retrospective analysis.",
    "Do not infer actual pedestrian counts from station access; station counts are distinct coordinates, not unified interchange complexes.",
    "Planning districts are grouping metadata, not automatic numeric features. Fixed effects must be deliberately encoded in the modeling script.")
)
jsonlite::write_json(spec, file.path(der_dir, "model_spec.json"), auto_unbox = TRUE, pretty = TRUE)

meaning <- c(
  SEG_ID = "Street-segment identifier; not a numeric predictor",
  year = "Target calendar year; use for out-of-time splitting",
  n_inj = "Injury or fatal crashes assigned to this segment in the target year",
  any_inj = "1 if target-year n_inj is positive",
  n_ksi = "Target-year killed-or-seriously-injured crash count",
  n_vru_inj = "Target-year vulnerable-road-user injury crash count",
  n_crash = "Target-year all-crash count",
  n_severity_unknown = "Target-year unknown-severity crash count; outcome audit only",
  inj_lag1 = "This segment's injury crashes in the previous year",
  inj_lag2 = "This segment's injury crashes two years earlier; NA for 2021, not zero",
  crash_lag1 = "This segment's all crashes in the previous year",
  ksi_lag1 = "This segment's KSI crashes in the previous year",
  vru_inj_lag1 = "This segment's VRU injury crashes in the previous year",
  inj_prior_sum = "Sum of this segment's injury crashes from 2020 through t-1",
  inj_prior_mean = "Mean yearly injury crashes from 2020 through t-1",
  nbr_inj_500ft_lag1 = "Previous-year injury crashes within 500 ft of the segment line, excluding this segment's own",
  knn_inj_dist_lag1 = "Mean straight-line distance in feet from midpoint to 3 nearest prior-year injury crashes; includes this segment's own crashes",
  length_ft = "Current segment length in US survey feet",
  log_length = "Natural logarithm of current segment length",
  road_class = "Current centerline road class; Unmatched means no centerline join",
  oneway = "Current centerline travel-direction code; encode as a category",
  state_road = "1 if current centerline responsibility is STATE; unmatched is missing",
  n_intersections = "Current segment ends with 3+ drivable segment legs; unknown nodes stay missing",
  centerline_matched = "1 if SEG_ID matched the downloaded current centerline",
  GEOID = "2019 Census tract containing/nearest to segment midpoint; grouping metadata",
  planning_district = "Current planning district nearest to midpoint; spatial CV grouping metadata",
  pop_density_sqmi = "2015-2019 tract population per square mile of tract geometry; genuine low density retained",
  med_inc = "2015-2019 tract median household income in 2019 inflation-adjusted dollars",
  pct_renter = "Renter-occupied units as percent of occupied housing units",
  pct_no_vehicle = "Households without a vehicle as percent of households",
  pct_transit_walk = "Public-transit plus walking commuters as percent of workers in the commute table",
  pct_poverty = "People below poverty as percent of the poverty-status universe",
  pct_under18 = "People under 18 as percent of total population",
  pct_nonwhite = "Percent of population other than non-Hispanic White alone; includes Hispanic White residents",
  acs_low_population = "1 if observed 2015-2019 tract population is below 100",
  acs_missing = "1 if any derived ACS context value was missing, nonfinite or invalid before imputation",
  acs_imputed = "1 if a historical ACS median replaced any context value; low population or invalid data",
  dist_station_ft = "Shortest distance from current segment line to nearest distinct SEPTA coordinate, feet",
  n_stations_qtr_mi = "Number of distinct SEPTA coordinate locations within 1320 ft of current segment line",
  audit_status_group = "2026 traffic-calming workflow group; policy audit only",
  audit_n_devices_2026 = "2026 mapped traffic-calming device count; policy audit only"
)
columns <- names(model_panel)
stopifnot(all(columns %in% names(meaning)))
dictionary <- tibble(column = columns,
  role = case_when(columns == "n_severity_unknown" ~ "outcome_audit",
    columns %in% outcomes ~ "outcome",
    columns %in% audit_fields ~ "policy_audit_only",
    columns %in% snapshot_covariates ~ "current_snapshot_covariate",
    columns == "inj_lag2" ~ "optional_historical_predictor_2022_onward",
    columns %in% historical_predictors ~ "historical_predictor",
    TRUE ~ "identifier_or_grouping"),
  default_predictor = columns %in% historical_predictors,
  timing = case_when(columns %in% outcomes ~ "target year t; forbidden as predictors",
    columns %in% audit_fields ~ "2026 snapshot; forbidden as predictors",
    columns %in% snapshot_covariates | columns == "planning_district" ~ "current snapshot; no historical vintages",
    columns %in% c(context_vars, "acs_imputed", "acs_low_population", "acs_missing", "GEOID") ~ "ACS 2015-2019 and 2019 tracts; released 2020-12-10",
    columns == "inj_lag2" ~ "year t-2; unavailable in 2021",
    columns %in% c("inj_prior_sum", "inj_prior_mean") ~ "2020 through t-1",
    columns %in% historical_predictors ~ "year t-1",
    TRUE ~ "identifier/time index"),
  meaning = unname(meaning[columns]))
write_csv(dictionary, file.path(der_dir, "feature_dictionary.csv"))
message(sprintf("model_panel: %d rows (%d segments x %d years); %.1f%% of segment-years have an injury crash.",
  nrow(model_panel), nrow(segments), length(target_years), 100 * mean(model_panel$any_inj)))
message(sprintf("Model handoff: %d default historical predictors; %d optional snapshot covariates; inj_lag2 missing only for 2021.",
  length(historical_predictors), length(snapshot_covariates)))
