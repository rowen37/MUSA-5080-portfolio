# 05_predict_2025

suppressMessages({
  library(readr)
  library(dplyr)
  library(sf)
  library(FNN)
  library(purrr)
  })

panel <- read_csv("assignments/final-project/data/derived/model_panel.csv",
                  show_col_types = FALSE)
latest <- filter(panel, year == 2024)

fit_2025 <- glm(any_inj ~ inj_lag1 + crash_lag1 + ksi_lag1 + vru_inj_lag1 +
                  inj_prior_sum + inj_prior_mean + nbr_inj_500ft_lag1 +
                  knn_inj_dist_lag1 + pop_density_sqmi + med_inc + pct_renter +
                  pct_no_vehicle + pct_transit_walk + pct_poverty + pct_under18 +
                  pct_nonwhite + acs_imputed + acs_low_population,
                family = binomial, data = panel)

next_year <- latest %>%
  mutate(
    inj_lag1     = n_inj,
    crash_lag1   = n_crash,
    ksi_lag1     = n_ksi,
    vru_inj_lag1 = n_vru_inj,
    inj_prior_sum  = inj_prior_sum + n_inj,
    inj_prior_mean = inj_prior_sum / 5
  )

segs    <- st_read("assignments/final-project/data/derived/segments_clean.gpkg", quiet = TRUE)
crashes <- st_read("assignments/final-project/data/derived/crashes_clean.gpkg", quiet = TRUE)
inj_2024 <- filter(crashes, crash_year == 2024, inj_crash == 1)

segs_ft   <- segs %>% st_transform(2272)
centroids <- st_centroid(segs_ft)

knn_dist <- function(from, to, k) {
  nn <- get.knnx(st_coordinates(to), st_coordinates(from), k = k)
  rowMeans(nn$nn.dist)
}

nbr_tab <- segs_ft %>%
  mutate(within500 = lengths(st_is_within_distance(., inj_2024, dist = 500))) %>%
  st_drop_geometry() %>%
  select(SEG_ID, within500)

knn_tab <- tibble(SEG_ID = segs$SEG_ID,
                  knn_inj_2024 = knn_dist(centroids, inj_2024, k = 3))

next_year <- next_year %>%
  left_join(nbr_tab, by = "SEG_ID") %>%
  left_join(knn_tab, by = "SEG_ID") %>%
  mutate(
    nbr_inj_500ft_lag1 = within500 - n_inj,
    knn_inj_dist_lag1  = knn_inj_2024
  )
stopifnot(all(next_year$nbr_inj_500ft_lag1 >= 0))

next_year <- next_year %>% mutate(risk_2025 = predict(fit_2025, ., type = "response"))
mean(next_year$risk_2025)
sum(is.na(next_year$risk_2025))

segs_attr <- st_drop_geometry(segs) %>% select(SEG_ID, Hundred_Block, status_raw)
ranking_2025 <- next_year %>%
  select(SEG_ID, risk_2025, audit_status_group, planning_district) %>%
  left_join(segs_attr, by = "SEG_ID") %>%
  arrange(risk_2025) %>%
  mutate(pctile_2025 = row_number() / n()) %>%
  arrange(desc(risk_2025))

# composition of the 2025 top-k by workflow status (capacity menu)
menu <- map_dfr(c(250, 500, 1000, 2000, 4125), function(k) {
  topk <- ranking_2025 %>% slice_head(n = k)
  tibble(reviewed = k,
         eligible_not_activated = sum(topk$audit_status_group == "eligible_not_activated"),
         activated  = sum(topk$audit_status_group == "activated"),
         ineligible = sum(topk$audit_status_group == "ineligible"),
         other      = k - sum(topk$audit_status_group %in%
                                c("eligible_not_activated", "activated", "ineligible")))
})
menu

## Secondary ordering: expected injury counts within the flagged set
fit_pois_2025 <- glm(n_inj ~ inj_lag1 + crash_lag1 + ksi_lag1 + vru_inj_lag1 +
                       inj_prior_sum + inj_prior_mean + nbr_inj_500ft_lag1 +
                       knn_inj_dist_lag1 + pop_density_sqmi + med_inc + pct_renter +
                       pct_no_vehicle + pct_transit_walk + pct_poverty + pct_under18 +
                       pct_nonwhite + acs_imputed + acs_low_population,
                     family = poisson, data = panel)

next_year <- next_year %>%
  mutate(expected_injuries_2025 = predict(fit_pois_2025, ., type = "response"))

ranking_2025 <- ranking_2025 %>%
  left_join(next_year %>% select(SEG_ID, expected_injuries_2025), by = "SEG_ID") %>%
  mutate(top10pct = pctile_2025 > 0.90)

review_order <- ranking_2025 %>%
  filter(top10pct) %>%
  arrange(desc(expected_injuries_2025))

review_order %>% slice_head(n = 10) %>%
  select(Hundred_Block, risk_2025, expected_injuries_2025, audit_status_group)

sum(review_order$expected_injuries_2025)

write_csv(review_order, "assignments/final-project/output/member2/review_order_2025.csv")
write_csv(ranking_2025, "assignments/final-project/output/member2/risk_ranking_2025.csv")
