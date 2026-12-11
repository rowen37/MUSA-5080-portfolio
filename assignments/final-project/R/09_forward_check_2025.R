# 09_forward_check_2025.R
#
# Forward check of the 2025 ranking against the now-published 2025 crash data.
#
# The 2025 forward product (05_predict_2025.R) was produced before any 2025 crash
# record existed, so its scores are a genuine out-of-sample forecast. PennDOT has
# since published the 2021-2025 release (ArcGIS service collision_crash_2021_2025),
# and this script rebuilds the actual 2025 segment outcomes with the same rules as
# R/01_clean_data.R -- Philadelphia County, on the trafficway, nearest segment within
# 75 feet, injury defined by the PennDOT injury_or_fatal flag -- and scores the
# ranking the same way the 2024 test year was scored. The result extends the
# rolling-origin series by one fold that was fixed before the data existed.
# The 2025 vintage is young; PennDOT revises late reports, so counts may shift
# in later refreshes.
#
# Inputs:  output/member2/risk_ranking_2025.csv
#          data/derived/segments_clean.gpkg
#          data/derived/model_panel.csv (2024 outcomes, for the persistence baseline)
#          ArcGIS service collision_crash_2021_2025, crash_year = 2025
# Output:  output/member2/forward_check_2025.csv
#          output/member2/forward_check_2025_segments.csv
#
# Run from the repository root:
#   Rscript assignments/final-project/R/09_forward_check_2025.R

suppressMessages({
  library(readr)
  library(dplyr)
  library(tidyr)
  library(sf)
  library(pROC)
  library(jsonlite)
  library(units)
})

# ---- 1. 2025 crash records from the 2021-2025 service ----------------------
svc_url <- paste0(
  "https://services.arcgis.com/fLeGjb7u4uXqeF9q/arcgis/rest/services/",
  "collision_crash_2021_2025/FeatureServer/0")
svc <- fromJSON(paste0(svc_url, "?f=json"))
page_size <- svc$maxRecordCount

fields <- paste("crn", "crash_year", "county", "relation_to_road",
                "injury_or_fatal", "max_severity_level",
                "dec_latitude", "dec_longitude", sep = ",")

pages <- list()
offset <- 0
repeat {
  d <- fromJSON(paste0(svc_url, "/query?where=crash_year%3D2025&outFields=",
                       fields, "&orderByFields=crn&resultRecordCount=",
                       page_size, "&resultOffset=", offset, "&f=json"))
  pages[[length(pages) + 1]] <- as_tibble(d$features$attributes)
  cat("fetched", nrow(d$features$attributes), "records at offset", offset, "\n")
  if (isTRUE(d$exceededTransferLimit)) offset <- offset + page_size else break
}
crashes_raw <- bind_rows(pages)
stopifnot(!anyDuplicated(crashes_raw$crn))
cat("2025 records from service:", nrow(crashes_raw), "\n\n")

# ---- 2. Actual 2025 outcomes, same rules as the pipeline --------------------
crashes <- crashes_raw %>%
  filter(county == 67, relation_to_road != 5,
         !is.na(dec_latitude), !is.na(dec_longitude))
cat("after Philadelphia County and trafficway filters:", nrow(crashes), "\n")

pts <- st_as_sf(crashes, coords = c("dec_longitude", "dec_latitude"), crs = 4326) %>%
  st_transform(2272)          # Pennsylvania State Plane South, US survey feet
segs <- st_read("assignments/final-project/data/derived/segments_clean.gpkg",
                quiet = TRUE) %>% st_transform(2272)

# Nearest segment within 75 feet. The pipeline resolves within-one-foot ties to
# the smallest SEG_ID; st_nearest_feature approximates that rule, a difference
# that affects only a thin band of intersection crashes.
near_idx  <- st_nearest_feature(pts, segs)
near_dist <- st_distance(pts, segs[near_idx, ], by_element = TRUE) %>% drop_units()
pts <- pts %>%
  mutate(SEG_ID = segs$SEG_ID[near_idx], snap_ft = near_dist) %>%
  filter(snap_ft <= 75)
cat("matched within 75 ft:", nrow(pts), "\n")

inj_2025 <- pts %>%
  filter(injury_or_fatal == 1) %>%
  st_drop_geometry() %>%
  count(SEG_ID, name = "n_inj_2025")
cat("2025 injury crashes matched to segments:", sum(inj_2025$n_inj_2025), "\n\n")

# ---- 3. Score the 2025 forward ranking --------------------------------------
rank25 <- read_csv("assignments/final-project/output/member2/risk_ranking_2025.csv",
                   show_col_types = FALSE)
panel  <- read_csv("assignments/final-project/data/derived/model_panel.csv",
                   show_col_types = FALSE)
last_year <- filter(panel, year == 2024) %>% select(SEG_ID, n_inj_2024 = n_inj)

check <- rank25 %>%
  select(SEG_ID, risk_2025, pctile_2025, top10pct, expected_injuries_2025) %>%
  left_join(last_year, by = "SEG_ID") %>%
  left_join(inj_2025, by = "SEG_ID") %>%
  mutate(n_inj_2025 = replace_na(n_inj_2025, 0),
         any_inj_2025 = as.integer(n_inj_2025 > 0))

total_pos <- sum(check$any_inj_2025)
cat("actual 2025 positive segments:", total_pos,
    "of", nrow(check), "| share:", round(total_pos / nrow(check), 4), "\n")
cat("mean predicted 2025 risk:", round(mean(check$risk_2025), 4), "\n")
cat("Poisson expected injuries:", round(sum(check$expected_injuries_2025)),
    "| actual:", sum(check$n_inj_2025), "\n\n")

# Persistence baseline (last year's injury count) for the same comparison
capture_at <- function(score, k) {
  topk <- check[order(score, decreasing = TRUE), ][seq_len(k), ]
  sum(topk$any_inj_2025) / total_pos
}

metrics <- tibble(
  model = c("persistence: 2024 injury count", "forward 2025 risk ranking"),
  auc = c(as.numeric(auc(roc(check$any_inj_2025, check$n_inj_2024))),
          as.numeric(auc(roc(check$any_inj_2025, check$risk_2025)))),
  capture_top10 = c(sum(check$any_inj_2025[check$n_inj_2024 > 0]) / total_pos,
                    sum(check$any_inj_2025[check$top10pct]) / total_pos),
  capture_500  = c(capture_at(check$n_inj_2024, 500),  capture_at(check$risk_2025, 500)),
  capture_1000 = c(capture_at(check$n_inj_2024, 1000), capture_at(check$risk_2025, 1000)),
  capture_2000 = c(capture_at(check$n_inj_2024, 2000), capture_at(check$risk_2025, 2000)),
  brier = c(NA, mean((check$risk_2025 - check$any_inj_2025)^2))
)
metrics[, sapply(metrics, is.numeric)] <- round(metrics[, sapply(metrics, is.numeric)], 4)
cat("=== Forward check, realized 2025 ===\n")
print(as.data.frame(metrics), row.names = FALSE)

write_csv(metrics, "assignments/final-project/output/member2/forward_check_2025.csv")
write_csv(check, "assignments/final-project/output/member2/forward_check_2025_segments.csv")
cat("\nsaved: forward_check_2025.csv, forward_check_2025_segments.csv in output/member2/\n")
