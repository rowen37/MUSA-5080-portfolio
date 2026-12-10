# 08_policy_recommendations.R
# Member C: policy prioritization (Task 5).
# Compares two simple screening strategies, checks them on the 2024 held-out year,
# and produces a demonstration priority review list from the 2025 forward ranking.
#
# Run from the repository root, after 06_policy_activation.R:
#   source("assignments/final-project/R/08_policy_recommendations.R")
#
# Capacity k = number of segments on the review list.
# Strategy A ("citywide first"): take the citywide top-k segments by predicted risk,
#   then keep the ones that are 'Eligible for review' (actionable under current rules).
#   The final list is usually much shorter than k.
# Strategy B ("eligible first"): keep only 'Eligible for review' segments first,
#   rank them by predicted risk, and take the top k. The list always has k segments.
#
# The 2024 comparison is a retrospective policy simulation: it combines 2024 outcomes
# with the 2026 status snapshot. It does not show what would have happened had the
# city used either strategy in 2024.
#
# Inputs:  output/member2/risk_ranking_2024.csv, output/member2/risk_ranking_2025.csv
# Outputs: output/member3/*.csv and output/member3/figures/fig_c6_*.png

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

rank24 <- read_csv(file.path(m2_dir, "risk_ranking_2024.csv"), show_col_types = FALSE)
rank25 <- read_csv(file.path(m2_dir, "risk_ranking_2025.csv"), show_col_types = FALSE)
stopifnot(nrow(rank24) == 41252, nrow(rank25) == 41252)

capacities <- c(100, 250, 500, 1000)   # number of segments the program could review

# ---- 1. Retrospective simulation on 2024 (held-out year with real outcomes) --
# Sort once by risk; ties broken by SEG_ID so the result is reproducible.
rank24 <- rank24 %>% arrange(desc(risk_score), SEG_ID)
eligible24 <- rank24 %>% filter(audit_status_group == "eligible_not_activated")

total_inj_all      <- sum(rank24$any_inj)        # all segments with an injury crash in 2024
total_inj_eligible <- sum(eligible24$any_inj)    # eligible-not-activated segments with an injury crash
base_rate_eligible <- mean(eligible24$any_inj)   # what random review of eligible segments would hit

strategy_2024 <- map_dfr(capacities, function(k) {
  a <- rank24 %>% slice_head(n = k)        # Strategy A: citywide top k
  b <- eligible24 %>% slice_head(n = k)    # Strategy B: eligible-first top k
  tibble(
    reviewed = k,
    strategy = c("A: citywide top-k", "B: eligible-first top-k"),
    n_actionable_eligible   = c(sum(a$audit_status_group == "eligible_not_activated"), nrow(b)),
    n_already_activated     = c(sum(a$audit_status_group == "activated"), 0),
    n_ineligible            = c(sum(a$audit_status_group == "ineligible"), 0),
    n_with_injury_2024      = c(sum(a$any_inj), sum(b$any_inj)),
    hit_rate                = n_with_injury_2024 / k,
    # actionable hits: eligible-not-activated segments that had an injury crash
    n_actionable_hits       = c(sum(a$any_inj[a$audit_status_group == "eligible_not_activated"]),
                                sum(b$any_inj)),
    share_of_eligible_injury_segments = n_actionable_hits / total_inj_eligible,
    random_eligible_expected_hits = k * base_rate_eligible)
})
strategy_2024
write_csv(strategy_2024, file.path(out_dir, "review_strategy_comparison_2024.csv"))

# The top-10% version of Strategy A used in 06 (pool decided by a citywide cut-off)
pool_a_2024 <- rank24 %>% filter(top10pct, audit_status_group == "eligible_not_activated")
pool_summary_2024 <- tibble(
  pool = "Strategy A pool: citywide top 10% and eligible-not-activated (2024)",
  n_segments = nrow(pool_a_2024),
  n_with_injury_2024 = sum(pool_a_2024$any_inj),
  hit_rate = mean(pool_a_2024$any_inj),
  eligible_pool_base_rate = base_rate_eligible,
  citywide_base_rate = mean(rank24$any_inj))
pool_summary_2024
write_csv(pool_summary_2024, file.path(out_dir, "strategy_a_pool_2024.csv"))

# ---- 2. 2025 forward capacity comparison (no outcomes; composition only) -------
rank25 <- rank25 %>%
  arrange(desc(risk_2025), SEG_ID) %>%
  mutate(citywide_rank = row_number())
eligible25 <- rank25 %>%
  filter(audit_status_group == "eligible_not_activated") %>%
  mutate(eligible_rank = row_number())

capacity_2025 <- map_dfr(capacities, function(k) {
  a <- rank25 %>% slice_head(n = k)
  b <- eligible25 %>% slice_head(n = k)
  tibble(
    reviewed = k,
    a_eligible_not_activated = sum(a$audit_status_group == "eligible_not_activated"),
    a_activated   = sum(a$audit_status_group == "activated"),
    a_ineligible  = sum(a$audit_status_group == "ineligible"),
    a_other       = k - a_eligible_not_activated - a_activated - a_ineligible,
    b_eligible_not_activated = nrow(b),
    b_lowest_citywide_pctile = min(b$pctile_2025),   # how far down the citywide ranking B reaches
    b_n_districts = n_distinct(b$planning_district))
})
capacity_2025
write_csv(capacity_2025, file.path(out_dir, "review_capacity_comparison_2025.csv"))

# ---- 3. Demonstration priority review list (2025 forecast + 2026 status) --------
# Strategy B order, top 1,000 eligible-not-activated segments. The program chooses
# how far down the list to go (100, 250, 500 or 1,000) based on its review capacity.
priority_list <- eligible25 %>%
  slice_head(n = 1000) %>%
  left_join(rank24 %>% select(SEG_ID, injury_crash_2024 = any_inj, injury_crashes_2023 = inj_lag1),
            by = "SEG_ID") %>%
  mutate(capacity_tier = case_when(eligible_rank <= 100 ~ "1-100",
                                   eligible_rank <= 250 ~ "101-250",
                                   eligible_rank <= 500 ~ "251-500",
                                   TRUE                 ~ "501-1000"),
         in_citywide_top10 = pctile_2025 > 0.90) %>%
  select(eligible_rank, SEG_ID, Hundred_Block, planning_district,
         predicted_risk_2025 = risk_2025, citywide_rank, citywide_pctile = pctile_2025,
         in_citywide_top10, capacity_tier, status_raw,
         injury_crash_2024, injury_crashes_2023)
write_csv(priority_list, file.path(out_dir, "priority_review_list_2025.csv"))

# Where the first 500 would go, by planning district
priority_by_district <- priority_list %>%
  filter(eligible_rank <= 500) %>%
  count(planning_district, name = "n_in_top500") %>%
  left_join(eligible25 %>% count(planning_district, name = "n_eligible_not_activated"),
            by = "planning_district") %>%
  mutate(share_of_top500 = n_in_top500 / 500,
         share_of_eligible_pool = n_eligible_not_activated / nrow(eligible25)) %>%
  arrange(desc(n_in_top500))
priority_by_district
write_csv(priority_by_district, file.path(out_dir, "priority_top500_by_district_2025.csv"))

# ---- 4. Figure C6: 2024 historical check of the two strategies ---------------
fig_c6_data <- strategy_2024 %>%
  select(reviewed, strategy, n_actionable_hits, n_with_injury_2024) %>%
  bind_rows(tibble(reviewed = capacities, strategy = "Random eligible segments",
                   n_actionable_hits = capacities * base_rate_eligible,
                   n_with_injury_2024 = capacities * base_rate_eligible))

fig_c6 <- ggplot(fig_c6_data, aes(x = reviewed, y = n_actionable_hits, color = strategy)) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 2.5) +
  scale_x_continuous(breaks = capacities, labels = comma) +
  scale_color_manual(values = c("A: citywide top-k" = "#7fa7c9",
                                "B: eligible-first top-k" = "#d1495b",
                                "Random eligible segments" = "grey60")) +
  labs(title = "Eligible segments with a 2024 injury crash on each strategy's list",
       subtitle = "Retrospective simulation: 2024 outcomes, 2026 status snapshot, capacity k = 100 to 1,000",
       x = "Capacity k (A: citywide top-k, then eligible only; B: top-k of eligible segments)",
       y = "Eligible segments with a 2024 injury crash",
       color = NULL,
       caption = "Under current rules most of the citywide top-k is already activated or ineligible, so Strategy A's eligible list is shorter than k.") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c6_strategy_comparison_2024.png"), fig_c6,
       width = 8, height = 5, dpi = 300, bg = "white")

message("08_policy_recommendations.R finished. Outputs written to ", out_dir)
