# Validate the completed data handoff; run from the repository root after 02.
# These checks do not fit models or change the derived data.
suppressPackageStartupMessages({
  library(sf)
  library(dplyr)
  library(readr)
})
root <- file.path("assignments", "final-project")
dd <- file.path(root, "data", "derived")
out <- file.path(root, "output")
dir.create(out, recursive = TRUE, showWarnings = FALSE)
p <- read_csv(file.path(dd, "model_panel.csv"),
              col_types = cols(GEOID = col_character()), show_col_types = FALSE)
y <- read_csv(file.path(dd, "segment_year_outcomes.csv"), show_col_types = FALSE)
cr <- st_read(file.path(dd, "crashes_clean.gpkg"), quiet = TRUE)
sg <- st_read(file.path(dd, "segment_features.gpkg"), quiet = TRUE)
dic <- read_csv(file.path(dd, "feature_dictionary.csv"), show_col_types = FALSE)
spec <- jsonlite::read_json(file.path(dd, "model_spec.json"), simplifyVector = TRUE)
checks <- list()
check <- function(name, ok, detail = "") {
  checks[[length(checks) + 1L]] <<- data.frame(check = name,
    passed = isTRUE(ok), detail = detail)
  message(if (isTRUE(ok)) "PASS " else "FAIL ", name)
}
equal <- function(x, y, tolerance = 1e-7)
  isTRUE(all.equal(as.numeric(x), as.numeric(y), tolerance = tolerance))

check("panel dimensions", nrow(p) == 165008L && nrow(sg) == 41252L &&
        nrow(y) == 206260L && nrow(cr) == 34327L)
check("unique segment-year keys", !anyDuplicated(p[c("SEG_ID", "year")]) &&
        !anyDuplicated(y[c("SEG_ID", "year")]))
check("complete target-year grid", identical(sort(unique(p$year)), 2021:2024 * 1) &&
        all(table(p$SEG_ID) == 4L) && all(table(p$year) == nrow(sg)))
check("outcomes agree with cleaned crash count", sum(y$n_crash) == nrow(cr) &&
        sum(y$n_inj) == sum(cr$inj_crash) && sum(y$n_ksi) == sum(cr$ksi_crash) &&
        sum(y$n_severity_unknown) == sum(cr$severity_unknown))
same <- left_join(p, y, by = c("SEG_ID", "year"), suffix = c("", "_ref"))
check("all target-year outcomes unchanged", all(vapply(
  c("n_inj", "n_crash", "n_ksi", "n_vru_inj", "n_severity_unknown"),
  function(v) equal(same[[v]], same[[paste0(v, "_ref")]]), logical(1))))
check("binary target consistent", all(p$any_inj == as.integer(p$n_inj > 0)))
check("outcome counts nested and nonnegative", all(p$n_crash >= p$n_inj &
  p$n_inj >= p$n_ksi & p$n_inj >= p$n_vru_inj & p$n_ksi >= 0))

ref1 <- y |> transmute(SEG_ID, year = year + 1,
  injury = n_inj, crash = n_crash, ksi = n_ksi, vru = n_vru_inj)
joined <- left_join(p, ref1, by = c("SEG_ID", "year"))
check("all first-year lags use t minus 1", equal(joined$inj_lag1, joined$injury) &&
  equal(joined$crash_lag1, joined$crash) && equal(joined$ksi_lag1, joined$ksi) &&
  equal(joined$vru_inj_lag1, joined$vru))
ref2 <- y |> transmute(SEG_ID, year = year + 2, injury_ref = n_inj)
joined <- left_join(p, ref2, by = c("SEG_ID", "year"))
check("two-year lag missing only in 2021", all(is.na(p$inj_lag2[p$year == 2021])) &&
  !anyNA(p$inj_lag2[p$year > 2021]) && equal(joined$inj_lag2, joined$injury_ref))
prior_ok <- vapply(2021:2024, function(yr) {
  ref <- y |> filter(year < yr) |> group_by(SEG_ID) |>
    summarise(total_ref = sum(n_inj), mean_ref = mean(n_inj), .groups = "drop")
  z <- p |> filter(year == yr) |> left_join(ref, by = "SEG_ID")
  equal(z$inj_prior_sum, z$total_ref) && equal(z$inj_prior_mean, z$mean_ref)
}, logical(1))
check("cumulative history excludes the target year", all(prior_ok))

pred <- spec$default_historical_predictors
check("historical predictors are complete and finite", all(pred %in% names(p)) &&
  all(vapply(p[pred], function(x) all(is.finite(x)), logical(1))))
check("forbidden predictors excluded", !any(c(spec$forbidden_predictors,
  spec$optional_current_snapshot_covariates, spec$identifiers_not_automatic_predictors) %in% pred))
check("dictionary matches every column and allowlist", identical(dic$column, names(p)) &&
  setequal(dic$column[dic$default_predictor], pred) && !anyNA(dic$meaning))
check("historical ACS vintage", spec$acs$vintage == 2019 &&
        spec$acs$release_date < "2021-01-01")
check("2019 tract identifiers preserved", all(grepl("^42101[0-9]{6}$", p$GEOID)))
check("ACS percentage ranges", all(vapply(p[grep("^pct_", names(p), value = TRUE)],
  function(v) all(v >= 0 & v <= 100), logical(1))))
check("all 18 planning districts assigned", !anyNA(p$planning_district) &&
        n_distinct(p$planning_district) == 18L)
check("centerline match above 95 percent", mean(sg$centerline_matched) > 0.95)
check("optional snapshot missingness remains explicit", all(is.na(sg$state_road[sg$centerline_matched == 0])) &&
        all(is.na(sg$n_intersections[sg$centerline_matched == 0])))
check("state roads and intersections are valid", any(sg$state_road == 1, na.rm = TRUE) &&
        all(na.omit(sg$state_road) %in% 0:1) && all(na.omit(sg$n_intersections) %in% 0:2))

# Verify all stored snap distances against the actual chosen line, independently
# of the candidate-table assignment used by 01.
ix <- match(cr$SEG_ID, sg$SEG_ID)
actual_snap <- as.numeric(st_distance(cr, sg[ix, ], by_element = TRUE))
check("selected crash snap distances are exact", equal(actual_snap, cr$snap_dist_ft) &&
        all(actual_snap <= 75 + 1e-7) && all(cr$nearest_dist_ft <= actual_snap + 1e-7) &&
        all(actual_snap <= cr$nearest_dist_ft + 1 + 1e-7))

set.seed(671)
pick_cr <- unique(c(sample(seq_len(nrow(cr)), 10), sample(which(cr$n_tied_segments > 1), 10)))
tie_ok <- vapply(pick_cr, function(i) {
  dst <- as.numeric(st_distance(cr[i, ], sg))
  candidates <- which(dst <= 75 & dst <= min(dst) + 1)
  cr$SEG_ID[i] == min(sg$SEG_ID[candidates]) &&
    cr$n_tied_segments[i] == length(candidates) &&
    abs(cr$nearest_dist_ft[i] - min(dst)) < 1e-7
}, logical(1))
check("sampled nearest-line and minimum-ID tie rules", all(tie_ok),
      sprintf("%d independently recomputed crashes, including intersection ties", length(pick_cr)))

# Exact distance matrices and direct sorted Euclidean distances provide an
# independent check on st_is_within_distance and FNN for representative lines.
top <- p |> arrange(desc(nbr_inj_500ft_lag1)) |> distinct(SEG_ID) |> slice_head(n = 4)
pick_sg <- unique(c(sample(sg$SEG_ID, 8), top$SEG_ID))
sample_lines <- sg[match(pick_sg, sg$SEG_ID), ]
mid <- st_cast(st_line_sample(st_geometry(sample_lines), sample = .5), "POINT")
midxy <- st_coordinates(mid)
spatial_ok <- logical(4)
for (yr in 2021:2024) {
  history <- cr[cr$crash_year == yr - 1 & cr$inj_crash == 1, ]
  dst <- units::drop_units(st_distance(sample_lines, history))
  own <- vapply(pick_sg, function(id) sum(history$SEG_ID == id), integer(1))
  expected_count <- rowSums(dst <= 500) - own
  xy <- st_coordinates(history)
  expected_knn <- vapply(seq_along(pick_sg), function(i)
    mean(sort(sqrt((xy[, 1] - midxy[i, 1])^2 + (xy[, 2] - midxy[i, 2])^2))[1:3]), numeric(1))
  z <- p[p$year == yr, ]
  z <- z[match(pick_sg, z$SEG_ID), ]
  spatial_ok[yr - 2020] <- equal(z$nbr_inj_500ft_lag1, expected_count) &&
    equal(z$knn_inj_dist_lag1, expected_knn)
}
check("sampled 500-foot and kNN spatial features", all(spatial_ok),
      sprintf("%d segments x 4 years, including high-neighbor-count lines", length(pick_sg)))

yearly <- p |> group_by(year) |> summarise(n_rows = n(), n_segments = n_distinct(SEG_ID),
  injury_crashes = sum(n_inj), all_crashes = sum(n_crash), ksi_crashes = sum(n_ksi),
  unknown_severity_crashes = sum(n_severity_unknown),
  positive_segment_years = sum(any_inj), positive_share = mean(any_inj), .groups = "drop")
missingness <- data.frame(column = names(p), n_missing = vapply(p, function(x) sum(is.na(x)), integer(1)))
result <- bind_rows(checks)
write_csv(result, file.path(out, "validation_checks.csv"))
write_csv(yearly, file.path(out, "yearly_summary.csv"))
write_csv(missingness, file.path(out, "missingness_summary.csv"))
writeLines(capture.output(sessionInfo()), file.path(out, "session_info.txt"))
jsonlite::write_json(list(passed = all(result$passed), checks = nrow(result),
  model_rows = nrow(p), model_columns = ncol(p), segments = nrow(sg),
  cleaned_crashes = nrow(cr), tied_crashes = sum(cr$n_tied_segments > 1),
  centerline_matched = sum(sg$centerline_matched), centerline_match_rate = mean(sg$centerline_matched),
  injury_segment_year_share = mean(p$any_inj),
  default_historical_predictors = length(pred), optional_snapshot_covariates = length(spec$optional_current_snapshot_covariates),
  lag2_missing_2021 = sum(is.na(p$inj_lag2)), yearly = yearly),
  file.path(out, "validation_summary.json"), auto_unbox = TRUE, pretty = TRUE, digits = 12)
print(yearly)
if (!all(result$passed)) stop("Validation failed; see output/validation_checks.csv")
message(sprintf("All %d validation checks passed.", nrow(result)))
