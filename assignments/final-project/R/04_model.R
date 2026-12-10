# 04_model.R

suppressMessages({
  library(readr)
  library(dplyr)
  library(pROC)
  library(sf)
  library(spdep)
  library(purrr)
})

panel <- read_csv("assignments/final-project/data/derived/model_panel.csv",
                  show_col_types = FALSE)

train <- filter(panel, year %in% 2021:2023)
test <- filter(panel, year == 2024)

score_model <- function(scored, label){
  k10 <- round(0.10*nrow(scored))
  k25 <- round(0.25*nrow(scored))
  top10 <- scored %>% arrange(desc(pred)) %>% slice_head(n = k10)
  top25 <- scored %>% arrange(desc(pred)) %>% slice_head(n = k25)
  data.frame(
    model = label,
    auc = as.numeric(auc(roc(scored$any_inj, scored$pred))),
    capture_top10 = sum(top10$any_inj) / sum(scored$any_inj),
    capture_top25 = sum(top25$any_inj) / sum(scored$any_inj),
    brier = mean((scored$pred - scored$any_inj)^2)
  )
}

## Baseline model
naive <- test %>% mutate(pred_naive = case_when(inj_lag1 > 0 ~ 1, TRUE ~ 0))

fit_m0 <- glm(any_inj ~ inj_lag1, family = binomial, data = train)
test <- test %>% mutate(pred_m0 = predict(fit_m0, test, type = "response"))

bind_rows(
  score_model(naive %>% select(any_inj, pred = pred_naive), "naive"),
  score_model(test %>% select(any_inj, pred = pred_m0), "m0")
)

## Expanded model
# spatial
fit_m1 <- glm(any_inj ~ inj_lag1 + nbr_inj_500ft_lag1 + knn_inj_dist_lag1,
              family = binomial, data = train)

# spatial + social
fit_m2 <- glm(any_inj ~ inj_lag1 + nbr_inj_500ft_lag1 + knn_inj_dist_lag1 +
                pop_density_sqmi + med_inc + pct_renter + pct_no_vehicle +
                pct_transit_walk + pct_poverty + pct_under18 + pct_nonwhite +
                acs_imputed + acs_low_population,
              family = binomial, data = train)

# spatial + social + history
fit_m3 <- glm(any_inj ~ inj_lag1 + crash_lag1 + ksi_lag1 + vru_inj_lag1 +
                inj_prior_sum + inj_prior_mean + nbr_inj_500ft_lag1 +
                knn_inj_dist_lag1 + pop_density_sqmi + med_inc + pct_renter +
                pct_no_vehicle + pct_transit_walk + pct_poverty + pct_under18 +
                pct_nonwhite + acs_imputed + acs_low_population,
              family = binomial, data = train)

test <- test %>% mutate(
  pred_m1 = predict(fit_m1, test, type = "response"),
  pred_m2 = predict(fit_m2, test, type = "response"),
  pred_m3 = predict(fit_m3, test, type = "response")
)

oot_compare <- bind_rows(
  score_model(naive %>% select(any_inj, pred = pred_naive), "naive"),
  score_model(test %>% select(any_inj, pred = pred_m0), "m0"),
  score_model(test %>% select(any_inj, pred = pred_m1), "m1"),
  score_model(test %>% select(any_inj, pred = pred_m2), "m2"),
  score_model(test %>% select(any_inj, pred = pred_m3), "m3"),
)
oot_compare

## Predictor sets used by the collinearity ablation, LDO folds and rolling folds
preds_m1 <- c("inj_lag1", "nbr_inj_500ft_lag1", "knn_inj_dist_lag1")
preds_m2 <- c(preds_m1, "pop_density_sqmi", "med_inc", "pct_renter",
              "pct_no_vehicle", "pct_transit_walk", "pct_poverty",
              "pct_under18", "pct_nonwhite", "acs_imputed", "acs_low_population")
preds_m3 <- c("inj_lag1", "crash_lag1", "ksi_lag1", "vru_inj_lag1",
              "inj_prior_sum", "inj_prior_mean", "nbr_inj_500ft_lag1",
              "knn_inj_dist_lag1", "pop_density_sqmi", "med_inc", "pct_renter",
              "pct_no_vehicle", "pct_transit_walk", "pct_poverty", "pct_under18",
              "pct_nonwhite", "acs_imputed", "acs_low_population")

## Collinearity Check
print(round(cor(train[, c("inj_lag1", "crash_lag1",
                          "inj_prior_sum", "inj_prior_mean")]), 3))

history_variants <- list(
  m3_full  = preds_m3,
  keep_sum = setdiff(preds_m3, c("crash_lag1", "inj_prior_mean")),
  lean     = setdiff(preds_m3, c("crash_lag1", "inj_prior_sum", "inj_prior_mean"))
)
history_compare <- map_dfr(names(history_variants), function(v) {
  fit <- glm(paste0("any_inj ~ ", paste0(history_variants[[v]], collapse = " + ")),
             family = binomial, data = train)
  score_model(test %>% mutate(pred = predict(fit, test, type = "response")) %>%
                select(any_inj, pred), v)
})
history_compare
write_csv(history_compare, "assignments/final-project/output/member2/collinearity_ablation_2024.csv")


## Spatial Cross-Validation
districts <- unique(panel$planning_district)

fold_fit_predict <- function(fold_train, fold_test, vars){
  varying <- vars[sapply(vars, function(v) length(unique(fold_train[[v]])) > 1)]
  kept <- c()
  for (v in varying){
    dup <- any(sapply(kept, function(k) all(fold_train[[v]] == fold_train[[k]])))
    if (!dup) kept <- c(kept, v)
  }
  if (length(kept) < length(vars))
    cat(" fold", unique(fold_test$planning_district), ": dropped",
        paste0(setdiff(vars, kept), collapse = ", "), "\n")
  fit <- glm(paste0("any_inj ~ ", paste0(kept, collapse = " + ")),
             family = binomial, data = fold_train)
  fold_test %>% mutate(pred = predict(fit, fold_test, type = "response"))
}

run_ldo <- function(vars) map_dfr(districts, function(d){
  fold_train <- filter(train, planning_district != d)
  fold_test <- filter(test, planning_district == d)
  fold_fit_predict(fold_train, fold_test, vars)
})

ldo_compare <- bind_rows(
  score_model(run_ldo("inj_lag1") %>% select(any_inj, pred), "m0 LDO"),
  score_model(run_ldo(preds_m1) %>% select(any_inj, pred), "m1 LDO"),
  score_model(run_ldo(preds_m2) %>% select(any_inj, pred), "m2 LDO"),
  score_model(run_ldo(preds_m3) %>% select(any_inj, pred), "m3 LDO")
)
ldo_compare

## Calculate Moran's I
segs <- st_read("assignments/final-project/data/derived/segments_clean.gpkg", quiet= TRUE)

resid_all <- data.frame(
  SEG_ID = test$SEG_ID,
  resid_m0 = test$pred_m0 - test$any_inj,
  resid_m1 = test$pred_m1 - test$any_inj,
  resid_m2 = test$pred_m2 - test$any_inj,
  resid_m3 = test$pred_m3 - test$any_inj
)
segs_resid <- segs %>% left_join(resid_all, by = "SEG_ID")

coords <- st_coordinates(st_point_on_surface(st_geometry(segs_resid)))
lw <- nb2listw(knn2nb(knearneigh(coords, k = 8)), style = "W")
set.seed(5080)

moran_compare <- bind_rows(
  data.frame(model = "m0", moran_I = unname(moran.mc(segs_resid$resid_m0, lw, nsim = 499)$statistic),
             p_value = moran.mc(segs_resid$resid_m0, lw, nsim = 499)$p.value),
  data.frame(model = "m1", moran_I = unname(moran.mc(segs_resid$resid_m1, lw, nsim = 499)$statistic),
             p_value = moran.mc(segs_resid$resid_m1, lw, nsim = 499)$p.value),
  data.frame(model = "m2", moran_I = unname(moran.mc(segs_resid$resid_m2, lw, nsim = 499)$statistic),
             p_value = moran.mc(segs_resid$resid_m2, lw, nsim = 499)$p.value),
  data.frame(model = "m3", moran_I = unname(moran.mc(segs_resid$resid_m3, lw, nsim = 499)$statistic),
             p_value = moran.mc(segs_resid$resid_m3, lw, nsim = 499)$p.value)
)
moran_compare
write_csv(moran_compare, "assignments/final-project/output/member2/moran_residual_2024.csv")

## Risk Ranking
segs_attr <- st_drop_geometry(segs) %>% select(SEG_ID, Hundred_Block, status_raw)

ranking <- test %>%
  select(SEG_ID, risk_score = pred_m3, any_inj, inj_lag1,
         audit_status_group, planning_district) %>%
  left_join(segs_attr, by = "SEG_ID") %>%
  arrange(risk_score) %>%
  mutate(risk_pctile = row_number() / n(),
         top10pct = risk_pctile > 0.90) %>%
  arrange(desc(risk_score))

ranking %>% slice_head(n = 5) %>%  select(Hundred_Block, risk_score, top10pct,
                                          any_inj, audit_status_group)

ranking %>% filter(top10pct) %>% count(audit_status_group)

product <- ranking %>% filter(top10pct, audit_status_group == "eligible_not_activated")

nrow(product)
write_csv(ranking, "assignments/final-project/output/member2/risk_ranking_2024.csv")

## Addition: coverage curve for the 2024 backtest (capacity menu uses 2025 ranking, in 05)
test  <- filter(panel, year == 2024)
train <- filter(panel, year %in% 2021:2023)
fit_m3 <- glm(any_inj ~ inj_lag1 + crash_lag1 + ksi_lag1 + vru_inj_lag1 +
                inj_prior_sum + inj_prior_mean + nbr_inj_500ft_lag1 +
                knn_inj_dist_lag1 + pop_density_sqmi + med_inc + pct_renter +
                pct_no_vehicle + pct_transit_walk + pct_poverty + pct_under18 +
                pct_nonwhite + acs_imputed + acs_low_population,
              family = binomial, data = train)
test   <- test %>% mutate(pred = predict(fit_m3, test, type = "response"))
ranked <- test %>% arrange(desc(pred))
total_pos <- sum(ranked$any_inj)

gain_table <- map_dfr(c(100, 250, 500, 1000, 2000, 4125, 8250, 10313, 20626), function(k) {
  topk <- ranked %>% slice_head(n = k)
  tibble(reviewed = k,
         capture   = sum(topk$any_inj) / total_pos,
         efficiency = (sum(topk$any_inj) / total_pos) / (k / nrow(ranked)))
}) %>%
  mutate(marginal = capture - lag(capture))

write_csv(gain_table, "assignments/final-project/output/member2/review_capacity_curve.csv")


## Rolling Validation
fit_rolling <- function(vars, test_year) {
  fold_train <- filter(panel, year < test_year)
  fold_test  <- filter(panel, year == test_year)
  kept <- c()
  for (v in vars) {
    dup <- any(sapply(kept, function(kv) all(fold_train[[v]] == fold_train[[kv]])))
    if (!dup) kept <- c(kept, v)
  }
  if (length(kept) < length(vars))
    cat("  fold", test_year, ": dropped", paste0(setdiff(vars, kept), collapse = ", "), "\n")
  fit <- glm(paste0("any_inj ~ ", paste0(kept, collapse = " + ")),
             family = binomial, data = fold_train)
  fold_test %>% mutate(pred = predict(fit, fold_test, type = "response"))
}

rolling_compare <- map_dfr(list(2022, 2023, 2024), function(ty) {
  scored <- fit_rolling(preds_m3, ty)
  score_model(scored %>% select(any_inj, pred), paste0("train<", ty))
})
rolling_compare
write_csv(rolling_compare, "assignments/final-project/output/member2/rolling_validation.csv")

## Poisson as the primary ranker: tested and rejected
# Same predictors, count outcome. Scored against any_inj on the 2024 backtest
# so it is directly comparable with the m3 logistic row. AUC and capture are
# the comparison metrics; the Brier column is NOT comparable across a
# probability scale (logistic) and a count scale (Poisson lambda).
fit_pois <- glm(n_inj ~ inj_lag1 + crash_lag1 + ksi_lag1 + vru_inj_lag1 +
                  inj_prior_sum + inj_prior_mean + nbr_inj_500ft_lag1 +
                  knn_inj_dist_lag1 + pop_density_sqmi + med_inc + pct_renter +
                  pct_no_vehicle + pct_transit_walk + pct_poverty + pct_under18 +
                  pct_nonwhite + acs_imputed + acs_low_population,
                family = poisson, data = train)

poisson_primary_compare <- bind_rows(
  # `pred` is the m3 logistic prediction on 2024 (from the coverage-curve block)
  score_model(test %>% select(any_inj, pred), "m3 logistic (primary)"),
  score_model(test %>% mutate(pred = predict(fit_pois, test, type = "response")) %>%
                select(any_inj, pred), "poisson (tested as primary)")
)
poisson_primary_compare
write_csv(poisson_primary_compare,
          "assignments/final-project/output/member2/poisson_primary_test_2024.csv")
