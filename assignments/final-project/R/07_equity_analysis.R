# 07_equity_analysis.R
# Member C: policy equity (Task 3) and model fairness (Task 4).
#
#   Policy equity  = does the existing traffic-calming workflow (2026 snapshot) activate
#                    segments differently across neighborhood groups at similar predicted risk?
#   Model fairness = does member B's crash-risk model (m3) make different errors across
#                    neighborhood groups in the 2024 held-out test year?
#
# Run from the repository root, after members A and B and 06_policy_activation.R:
#   source("assignments/final-project/R/07_equity_analysis.R")
#
# Inputs:
#   data/derived/model_panel.csv          - ACS 2015-2019 tract context per segment (member A)
#   output/member2/risk_ranking_2024.csv  - 2024 m3 scores, top-10% flag, actual outcome
#   output/member2/risk_ranking_2025.csv  - 2025 forward scores
# Outputs: output/member3/*.csv and output/member3/figures/fig_c4_*, fig_c5_*
#
# ACS values describe the census tract around a segment, not the people who use the
# street or who submit traffic-calming requests.

suppressMessages({
  library(readr)
  library(dplyr)
  library(tidyr)
  library(ggplot2)
  library(purrr)
  library(scales)
})

proj_dir <- file.path("assignments", "final-project")
m2_dir   <- file.path(proj_dir, "output", "member2")
out_dir  <- file.path(proj_dir, "output", "member3")
fig_dir  <- file.path(out_dir, "figures")
dir.create(fig_dir, recursive = TRUE, showWarnings = FALSE)

panel_path <- file.path(proj_dir, "data", "derived", "model_panel.csv")
if (!file.exists(panel_path)) stop("Missing ", panel_path, ". Restore member A's data handoff first.")

# GEOID is an identifier: read it as character
panel  <- read_csv(panel_path, show_col_types = FALSE, col_types = cols(GEOID = col_character()))
rank24 <- read_csv(file.path(m2_dir, "risk_ranking_2024.csv"), show_col_types = FALSE)
rank25 <- read_csv(file.path(m2_dir, "risk_ranking_2025.csv"), show_col_types = FALSE)

# ---- 1. Build one row per segment with ACS context ---------------------------
acs_vars <- c("med_inc", "pct_renter", "pct_no_vehicle", "pct_nonwhite", "pct_poverty")
stopifnot(all(c("SEG_ID", "year", "GEOID", "acs_imputed", acs_vars) %in% names(panel)))

# ACS is a fixed 2015-2019 baseline, so it should not change across target years
acs_check <- panel %>%
  group_by(SEG_ID) %>%
  summarize(across(all_of(acs_vars), n_distinct), .groups = "drop")
stopifnot(all(as.matrix(acs_check[, acs_vars]) == 1))

acs <- panel %>%
  filter(year == 2024) %>%
  select(SEG_ID, GEOID, all_of(acs_vars), acs_imputed)
stopifnot(nrow(acs) == 41252, !anyDuplicated(acs$SEG_ID))

# The 2024 test-year outcome in the panel must match member B's ranking file
outcome_check <- panel %>% filter(year == 2024) %>% select(SEG_ID, any_inj_panel = any_inj) %>%
  inner_join(select(rank24, SEG_ID, any_inj), by = "SEG_ID")
stopifnot(nrow(outcome_check) == 41252, all(outcome_check$any_inj_panel == outcome_check$any_inj))

segs <- rank25 %>%
  select(SEG_ID, planning_district, audit_status_group, risk_2025, pctile_2025) %>%
  left_join(select(rank24, SEG_ID, risk_score, risk_pctile, top10pct, any_inj), by = "SEG_ID") %>%
  left_join(acs, by = "SEG_ID")
stopifnot(nrow(segs) == 41252, !anyNA(segs$med_inc))

# Segments in tracts whose ACS values were replaced by citywide medians (low population
# or invalid estimates) are excluded from the group comparisons.
n_imputed <- sum(segs$acs_imputed == 1)
message("Segments with imputed ACS values (excluded from equity analysis): ", n_imputed)

# Neighborhood groups: quartiles of segments (ntile, as in Assignment 5).
# Quartile 1 = lowest value, quartile 4 = highest value. Quartiles split segments, not
# tracts, into four equal-sized groups; because all segments in a tract share the same
# ACS value, ntile() can place segments with the same value in two adjacent quartiles.
eq <- segs %>%
  filter(acs_imputed == 0) %>%
  mutate(
    income_q     = ntile(med_inc, 4),
    renter_q     = ntile(pct_renter, 4),
    no_vehicle_q = ntile(pct_no_vehicle, 4),
    nonwhite_q   = ntile(pct_nonwhite, 4),
    high_risk_2025 = pctile_2025 > 0.90,
    determined   = audit_status_group %in% c("activated", "eligible_not_activated"),
    activated    = as.integer(audit_status_group == "activated"))

# Quartile cut points, so readers know what each group means
quartile_ranges <- map_dfr(c("med_inc", "pct_renter", "pct_no_vehicle", "pct_nonwhite"), function(v) {
  q_col <- c(med_inc = "income_q", pct_renter = "renter_q",
             pct_no_vehicle = "no_vehicle_q", pct_nonwhite = "nonwhite_q")[v]
  eq %>% group_by(quartile = .data[[q_col]]) %>%
    summarize(variable = v, min = min(.data[[v]]), max = max(.data[[v]]),
              n_segments = n(), n_tracts = n_distinct(GEOID), .groups = "drop")
})
quartile_ranges
write_csv(quartile_ranges, file.path(out_dir, "acs_quartile_ranges.csv"))

# Correlations among candidate ACS variables (tract values repeated over segments)
acs_cor <- round(cor(eq[, acs_vars]), 2)
acs_cor
write.csv(acs_cor, file.path(out_dir, "acs_correlations.csv"))

# Long format: one row per segment per grouping variable
group_labels <- c(income_q = "Median household income", renter_q = "Renter share",
                  no_vehicle_q = "No-vehicle households", nonwhite_q = "Non-white share")
eq_long <- eq %>%
  pivot_longer(c(income_q, renter_q, no_vehicle_q, nonwhite_q),
               names_to = "group_var", values_to = "quartile") %>%
  mutate(group_var = group_labels[group_var])

# ---- 2. Task 3: descriptive policy equity -------------------------------------
equity_descriptive <- eq_long %>%
  group_by(group_var, quartile) %>%
  summarize(
    n_segments        = n(),
    mean_risk_2025    = mean(risk_2025),
    n_determined      = sum(determined),
    activation_rate   = sum(activated) / sum(determined),          # denominator: eligible + activated
    n_high_risk       = sum(high_risk_2025),
    n_high_risk_determined  = sum(high_risk_2025 & determined),
    n_high_risk_unactivated = sum(high_risk_2025 & audit_status_group == "eligible_not_activated"),
    high_risk_unactivated_share = n_high_risk_unactivated / n_high_risk_determined,
    activation_rate_high_risk   = sum(activated[high_risk_2025]) / sum(determined[high_risk_2025]),
    activation_rate_other       = sum(activated[!high_risk_2025]) / sum(determined[!high_risk_2025]),
    .groups = "drop")
equity_descriptive
write_csv(equity_descriptive, file.path(out_dir, "equity_descriptive_by_quartile.csv"))

# Figure C4: activation rate by neighborhood quartile, within high-risk and other segments
fig_c4 <- equity_descriptive %>%
  select(group_var, quartile, `Top 10% predicted risk` = activation_rate_high_risk,
         `Other segments` = activation_rate_other) %>%
  pivot_longer(c(`Top 10% predicted risk`, `Other segments`),
               names_to = "risk_group", values_to = "activation_rate") %>%
  ggplot(aes(x = factor(quartile), y = activation_rate, fill = risk_group)) +
  geom_col(position = position_dodge(width = 0.8), width = 0.75) +
  facet_wrap(~ group_var, nrow = 1) +
  scale_y_continuous(labels = percent_format(accuracy = 1)) +
  scale_fill_manual(values = c("Top 10% predicted risk" = "#d1495b", "Other segments" = "#9fb7cc")) +
  labs(title = "Policy activation by neighborhood characteristics and predicted risk",
       subtitle = "Activation rate among eligible-or-activated segments; quartile 1 = lowest value of the ACS variable",
       x = "Quartile of tract characteristic (segments)", y = "Activation rate", fill = NULL,
       caption = "Risk = 2025 forward prediction. ACS 2015-2019 tract estimates; segments in imputed tracts excluded.") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c4_activation_by_acs_quartile.png"), fig_c4,
       width = 10, height = 4.8, dpi = 300, bg = "white")

# ---- 3. Task 3: logistic regression (Weeks 10-11) -----------------------------
# Sample: segments that are eligible or already activated (determined status).
# Outcome: activated = 1 (activated or previously processed), 0 = eligible, not activated.
# Ineligible / potentially eligible / missing segments are NOT treated as unactivated.
reg_data <- eq %>%
  filter(determined) %>%
  mutate(risk_decile_units = pctile_2025 * 10,   # +1 = 10 percentile points higher risk
         med_inc_10k    = med_inc / 10000,       # +1 = $10,000 higher median income
         renter_10      = pct_renter / 10,       # +1 = 10 percentage points
         no_vehicle_10  = pct_no_vehicle / 10,
         nonwhite_10    = pct_nonwhite / 10)
nrow(reg_data)

# Model E0: risk only
fit_e0 <- glm(activated ~ risk_decile_units, family = binomial, data = reg_data)
# Model E1: risk + neighborhood characteristics.
# pct_poverty is left out because it is strongly correlated with income (see acs_correlations.csv).
fit_e1 <- glm(activated ~ risk_decile_units + med_inc_10k + renter_10 + no_vehicle_10 + nonwhite_10,
              family = binomial, data = reg_data)
summary(fit_e0)
summary(fit_e1)

# Odds ratios = exp(coef), with p-values from summary(), as in the Week 10 / A6 workflow
or_table <- function(fit, model_name) {
  est <- summary(fit)$coefficients
  tibble(model = model_name,
         term = rownames(est),
         coefficient = est[, "Estimate"],
         std_error = est[, "Std. Error"],
         odds_ratio = exp(est[, "Estimate"]),
         p_value = est[, "Pr(>|z|)"])
}
equity_regression <- bind_rows(or_table(fit_e0, "E0: risk only"),
                               or_table(fit_e1, "E1: risk + ACS"))
equity_regression
write_csv(equity_regression, file.path(out_dir, "equity_regression_results.csv"))

# Regression sample: segments are nested in tracts and share the same ACS values,
# so the number of tracts is reported next to the number of segments.
regression_sample <- tibble(n_segments = nrow(reg_data),
                            n_tracts = n_distinct(reg_data$GEOID),
                            n_activated = sum(reg_data$activated),
                            n_eligible_not_activated = sum(reg_data$activated == 0))
regression_sample
write_csv(regression_sample, file.path(out_dir, "equity_regression_sample.csv"))

# What the E1 coefficients mean in probabilities: predicted activation for a typical
# eligible segment (all variables at their medians), moving one variable at a time
# from its 25th to its 75th percentile.
typical <- reg_data %>%
  summarize(across(c(risk_decile_units, med_inc_10k, renter_10, no_vehicle_10, nonwhite_10), median))
prob_change <- map_dfr(c("risk_decile_units", "med_inc_10k", "renter_10", "no_vehicle_10", "nonwhite_10"),
  function(v) {
    lo <- typical; hi <- typical
    lo[[v]] <- quantile(reg_data[[v]], 0.25)
    hi[[v]] <- quantile(reg_data[[v]], 0.75)
    tibble(term = v,
           p_at_25th = predict(fit_e1, lo, type = "response"),
           p_at_75th = predict(fit_e1, hi, type = "response"),
           change_pp = 100 * (p_at_75th - p_at_25th))
  })
prob_change
write_csv(prob_change, file.path(out_dir, "equity_regression_probability_change.csv"))

# Appendix figure: E1 predicted activation probability at the 25th and 75th percentile
# of each variable, other variables held at their medians (A6 Part 3.2 approach)
term_labels <- c(risk_decile_units = "Predicted risk",
                 med_inc_10k = "Median household income",
                 renter_10 = "Renter share",
                 no_vehicle_10 = "No-vehicle households",
                 nonwhite_10 = "Non-white share")
fig_c4b <- prob_change %>%
  mutate(term = factor(term_labels[term], levels = rev(term_labels))) %>%
  ggplot(aes(y = term)) +
  geom_segment(aes(x = p_at_25th, xend = p_at_75th, yend = term), color = "grey60", linewidth = 1) +
  geom_point(aes(x = p_at_25th, color = "25th percentile"), size = 3) +
  geom_point(aes(x = p_at_75th, color = "75th percentile"), size = 3) +
  scale_x_continuous(labels = percent_format(accuracy = 1), breaks = seq(0.30, 0.50, by = 0.02)) +
  scale_color_manual(values = c("25th percentile" = "#9fb7cc", "75th percentile" = "#1f4e79")) +
  labs(title = "Model E1: predicted probability of activation",
       subtitle = "Each variable moved from its 25th to its 75th percentile; other variables at their medians",
       x = "Predicted probability of activation", y = NULL, color = NULL,
       caption = "Eligible-or-activated segments with non-imputed ACS data. Model predictions, not causal effects.") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c4b_equity_predicted_probability.png"), fig_c4b,
       width = 8, height = 4, dpi = 300, bg = "white")

# ---- 4. Task 4: model fairness on the 2024 held-out year ----------------------
# Same screening rule for every group: flag = member B's citywide top 10% (top10pct).
# TPR = flagged among segments with an injury crash; FNR = 1 - TPR;
# FPR = flagged among segments without a recorded injury crash (Week 11 / A6 definitions).
group_rates <- function(data, flag_col) {
  data %>%
    mutate(flag = as.integer(.data[[flag_col]])) %>%
    group_by(group_var, quartile) %>%
    summarize(
      n_segments     = n(),
      actual_rate    = mean(any_inj),
      mean_predicted = mean(risk_score),
      flag_rate      = mean(flag),
      tp = sum(flag == 1 & any_inj == 1),
      fp = sum(flag == 1 & any_inj == 0),
      fn = sum(flag == 0 & any_inj == 1),
      tn = sum(flag == 0 & any_inj == 0),
      tpr = tp / (tp + fn),
      fnr = fn / (tp + fn),
      fpr = fp / (fp + tn),
      precision = tp / (tp + fp),
      .groups = "drop")
}

fairness_top10 <- group_rates(eq_long, "top10pct") %>% mutate(rule = "Top 10% citywide")
fairness_top10
write_csv(fairness_top10, file.path(out_dir, "model_fairness_by_quartile_2024.csv"))

# Threshold check (as in A6 5.2): does the gap close, stay or flip at 5% and 20%?
eq_long <- eq_long %>% mutate(top5pct = risk_pctile > 0.95, top20pct = risk_pctile > 0.80)
fairness_thresholds <- bind_rows(
  group_rates(eq_long, "top5pct")  %>% mutate(rule = "Top 5% citywide"),
  fairness_top10,
  group_rates(eq_long, "top20pct") %>% mutate(rule = "Top 20% citywide")) %>%
  select(rule, group_var, quartile, n_segments, actual_rate, tpr, fnr, fpr, precision)
write_csv(fairness_thresholds, file.path(out_dir, "model_fairness_thresholds_2024.csv"))

# Overall rates for reference (all non-imputed segments)
overall_fairness <- eq %>%
  summarize(n_segments = n(), actual_rate = mean(any_inj),
            tpr = sum(top10pct & any_inj == 1) / sum(any_inj == 1),
            fnr = 1 - tpr,
            fpr = sum(top10pct & any_inj == 0) / sum(any_inj == 0))
overall_fairness
write_csv(overall_fairness, file.path(out_dir, "model_fairness_overall_2024.csv"))

# Calibration check (Week 11): actual crash rate within predicted-risk bins, by income quartile
calibration_income <- eq %>%
  mutate(pred_bin = cut(risk_score, breaks = c(0, 0.05, 0.10, 0.20, 0.40, 1),
                        include.lowest = TRUE)) %>%
  group_by(pred_bin, income_q) %>%
  summarize(n = n(), mean_predicted = mean(risk_score), actual_rate = mean(any_inj),
            .groups = "drop")
calibration_income
write_csv(calibration_income, file.path(out_dir, "model_calibration_by_income_2024.csv"))

# Figure C5: FNR and FPR by quartile at the top-10% rule
fig_c5 <- fairness_top10 %>%
  select(group_var, quartile, `False negative rate` = fnr, `False positive rate` = fpr) %>%
  pivot_longer(c(`False negative rate`, `False positive rate`),
               names_to = "metric", values_to = "rate") %>%
  ggplot(aes(x = factor(quartile), y = rate, fill = metric)) +
  geom_col(position = position_dodge(width = 0.8), width = 0.75) +
  geom_hline(data = tibble(metric = c("False negative rate", "False positive rate"),
                           rate = c(overall_fairness$fnr, overall_fairness$fpr)),
             aes(yintercept = rate, color = metric), linetype = "dashed", show.legend = FALSE) +
  facet_wrap(~ group_var, nrow = 1) +
  scale_y_continuous(labels = percent_format(accuracy = 1)) +
  scale_fill_manual(values = c("False negative rate" = "#d1495b", "False positive rate" = "#1f4e79")) +
  scale_color_manual(values = c("False negative rate" = "#d1495b", "False positive rate" = "#1f4e79")) +
  labs(title = "Model fairness: errors of the m3 risk model by neighborhood group (2024 test year)",
       subtitle = paste0("Flag = citywide top 10% of predicted risk; dashed lines = overall rates for the ",
                         format(overall_fairness$n_segments, big.mark = ","),
                         " segments with non-imputed ACS data"),
       x = "Quartile of tract characteristic (segments; 1 = lowest)", y = "Rate", fill = NULL,
       caption = "FNR = injury-crash segments not flagged / all injury-crash segments. FPR = flagged / all segments without a recorded injury crash.") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c5_model_fairness.png"), fig_c5,
       width = 10, height = 4.8, dpi = 300, bg = "white")

# ---- 5. Equity check of the priority review list (links to Task 5) ------------
# Who would a 500-segment eligible-first review reach, compared with the eligible pool?
eligible_ranked <- segs %>%
  filter(audit_status_group == "eligible_not_activated") %>%
  arrange(desc(risk_2025), SEG_ID) %>%
  mutate(eligible_rank = row_number()) %>%
  left_join(select(eq, SEG_ID, income_q), by = "SEG_ID")
priority_equity <- eligible_ranked %>%
  mutate(income_q = ifelse(is.na(income_q), "Imputed ACS", as.character(income_q))) %>%
  group_by(income_q) %>%
  summarize(n_eligible_pool = n(),
            n_top500 = sum(eligible_rank <= 500),
            .groups = "drop") %>%
  mutate(share_of_pool = n_eligible_pool / sum(n_eligible_pool),
         share_of_top500 = n_top500 / sum(n_top500))
priority_equity
write_csv(priority_equity, file.path(out_dir, "priority_top500_by_income_2025.csv"))

# ---- 6. Road class of high-risk segments by status (context for ineligible streets) ----
road_class_2025 <- rank25 %>%
  filter(pctile_2025 > 0.90) %>%
  left_join(panel %>% filter(year == 2024) %>% select(SEG_ID, road_class), by = "SEG_ID") %>%
  count(audit_status_group, road_class, name = "n_segments") %>%
  group_by(audit_status_group) %>%
  mutate(share_within_status = n_segments / sum(n_segments)) %>%
  ungroup()
road_class_2025
write_csv(road_class_2025, file.path(out_dir, "high_risk_road_class_2025.csv"))

message("07_equity_analysis.R finished. Outputs written to ", out_dir)
