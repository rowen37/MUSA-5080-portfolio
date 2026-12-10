# 06_policy_activation.R
# Member C: policy activation (Task 1) and high-risk unactivated streets /
# spatial policy gaps (Task 2).
#
# Run from the repository root, after members A and B:
#   source("assignments/final-project/R/06_policy_activation.R")
#
# Inputs (all produced earlier in the pipeline):
#   output/member2/risk_ranking_2024.csv  - 2024 held-out test year (m3 scores + actual outcome)
#   output/member2/risk_ranking_2025.csv  - 2025 forward risk ranking (no outcome yet)
#   data/derived/segments_clean.gpkg      - segment geometry (from R/01_clean_data.R)
# Outputs: output/member3/*.csv and output/member3/figures/*.png
#
# Time logic:
#   2024 = held-out test year (model performance, fairness)
#   2025 = forward risk ranking (policy priorities; not validated)
#   2026 = traffic-calming workflow status snapshot (policy audit only, never a predictor)
#
# Status groups follow R/01_clean_data.R exactly:
#   activated              = In Review, Awaiting Petition, In Queue, Scheduled, Complete, Not Warranted
#   eligible_not_activated = Eligible for review
#   ineligible, potentially_eligible, missing = kept as separate categories

suppressMessages({
  library(readr)
  library(dplyr)
  library(tidyr)
  library(ggplot2)
  library(sf)
  library(purrr)
  library(scales)
})

proj_dir <- file.path("assignments", "final-project")
m2_dir   <- file.path(proj_dir, "output", "member2")
out_dir  <- file.path(proj_dir, "output", "member3")
fig_dir  <- file.path(out_dir, "figures")
dir.create(fig_dir, recursive = TRUE, showWarnings = FALSE)

# ---- 1. Load and check inputs -------------------------------------------------
in_files <- c(file.path(m2_dir, "risk_ranking_2024.csv"),
              file.path(m2_dir, "risk_ranking_2025.csv"),
              file.path(proj_dir, "data", "derived", "segments_clean.gpkg"))
missing_files <- in_files[!file.exists(in_files)]
if (length(missing_files) > 0) stop("Missing input files: ", paste(missing_files, collapse = ", "))

rank24 <- read_csv(in_files[1], show_col_types = FALSE)
rank25 <- read_csv(in_files[2], show_col_types = FALSE)
segs   <- st_read(in_files[3], quiet = TRUE)

# One row per segment in every file, and the same 41,252 segments
stopifnot(nrow(rank24) == 41252, nrow(rank25) == 41252, nrow(segs) == 41252,
          !anyDuplicated(rank24$SEG_ID), !anyDuplicated(rank25$SEG_ID),
          setequal(rank24$SEG_ID, rank25$SEG_ID), setequal(rank24$SEG_ID, segs$SEG_ID))
# Policy status should be identical in both ranking files and in the segment layer
check_status <- rank24 %>%
  select(SEG_ID, status24 = audit_status_group) %>%
  left_join(select(rank25, SEG_ID, status25 = audit_status_group), by = "SEG_ID") %>%
  left_join(st_drop_geometry(segs) %>% select(SEG_ID, status_seg = status_group), by = "SEG_ID")
stopifnot(all(check_status$status24 == check_status$status25),
          all(check_status$status24 == check_status$status_seg))
stopifnot(!anyNA(rank24$risk_score), !anyNA(rank25$risk_2025))

# Combine the two years into one long table with the same column names.
# risk_pctile is the citywide percentile rank (1 = highest risk), as defined by member B.
seg_info <- rank25 %>% select(SEG_ID, planning_district, Hundred_Block, status_raw, audit_status_group)

risk_long <- bind_rows(
  rank24 %>% transmute(SEG_ID, risk_year = 2024, risk = risk_score, risk_pctile, any_inj),
  rank25 %>% transmute(SEG_ID, risk_year = 2025, risk = risk_2025, risk_pctile = pctile_2025,
                       any_inj = NA_real_)
) %>%
  left_join(seg_info, by = "SEG_ID") %>%
  mutate(
    # Risk decile: 1 = lowest 10% of predicted risk, 10 = highest 10%
    risk_decile = pmin(ceiling(risk_pctile * 10), 10),
    status = factor(audit_status_group,
                    levels = c("activated", "eligible_not_activated", "potentially_eligible",
                               "ineligible", "missing"),
                    labels = c("Activated or processed", "Eligible, not activated",
                               "Potentially eligible", "Ineligible", "Missing status")),
    # Determined = eligible or already in the workflow; the denominator for activation rates
    determined = audit_status_group %in% c("activated", "eligible_not_activated"),
    activated  = as.integer(audit_status_group == "activated")
  )

# ---- 2. Task 1: citywide policy status distribution --------------------------
status_summary <- risk_long %>%
  filter(risk_year == 2025) %>%
  count(status, name = "n_segments") %>%
  mutate(share_of_all_segments = n_segments / sum(n_segments))
status_summary
write_csv(status_summary, file.path(out_dir, "policy_status_summary.csv"))

# ---- 3. Task 1: status and activation by risk decile -------------------------
# Status mix within each decile (denominator: all segments in the decile)
status_by_decile <- risk_long %>%
  count(risk_year, risk_decile, status, name = "n_segments") %>%
  group_by(risk_year, risk_decile) %>%
  mutate(share_of_decile = n_segments / sum(n_segments)) %>%
  ungroup()
write_csv(status_by_decile, file.path(out_dir, "status_by_risk_decile.csv"))

# Activation rate within each decile
# (denominator: eligible + activated segments in the decile)
activation_by_decile <- risk_long %>%
  group_by(risk_year, risk_decile) %>%
  summarize(
    n_segments        = n(),
    n_determined      = sum(determined),
    n_activated       = sum(activated),
    n_eligible_not_act = sum(audit_status_group == "eligible_not_activated"),
    n_ineligible      = sum(audit_status_group == "ineligible"),
    mean_risk         = mean(risk),
    activation_rate   = n_activated / n_determined,
    eligible_or_activated_share = n_determined / n_segments,
    .groups = "drop")
activation_by_decile
write_csv(activation_by_decile, file.path(out_dir, "activation_by_risk_decile.csv"))

# Highest vs lowest decile: a simple descriptive comparison of the two rates
top_vs_bottom <- activation_by_decile %>%
  filter(risk_decile %in% c(1, 10)) %>%
  group_by(risk_year) %>%
  summarize(
    act_rate_lowest  = activation_rate[risk_decile == 1],
    act_rate_highest = activation_rate[risk_decile == 10],
    difference_pp    = 100 * (act_rate_highest - act_rate_lowest),
    .groups = "drop")
top_vs_bottom
write_csv(top_vs_bottom, file.path(out_dir, "activation_top_vs_bottom_decile.csv"))

# Figure C1: activation rate by risk decile (both risk years)
fig_c1 <- ggplot(activation_by_decile,
                 aes(x = factor(risk_decile), y = activation_rate,
                     color = factor(risk_year), group = factor(risk_year))) +
  geom_hline(yintercept = sum(risk_long$activated[risk_long$risk_year == 2025]) /
               sum(risk_long$determined[risk_long$risk_year == 2025]),
             linetype = "dashed", color = "grey50") +
  geom_line(linewidth = 0.8) +
  geom_point(size = 2.5) +
  scale_y_continuous(labels = percent_format(accuracy = 1), limits = c(0, 0.6)) +
  scale_color_manual(values = c("2024" = "#7fa7c9", "2025" = "#1f4e79")) +
  labs(title = "Policy activation by predicted risk decile",
       subtitle = "Share of eligible-or-activated segments that are activated or processed\nDashed line = citywide rate",
       x = "Predicted injury-crash risk decile (1 = lowest, 10 = highest)",
       y = "Activation rate", color = "Risk score year",
       caption = "Denominator: segments that are 'Eligible for review' or in an activated/processed status (2026 snapshot).") +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c1_activation_by_risk_decile.png"), fig_c1,
       width = 8, height = 5, dpi = 300, bg = "white")

# Appendix figure: status composition by decile (2025)
fig_c1b <- status_by_decile %>%
  filter(risk_year == 2025) %>%
  ggplot(aes(x = factor(risk_decile), y = share_of_decile, fill = status)) +
  geom_col(width = 0.8) +
  scale_y_continuous(labels = percent_format()) +
  scale_fill_manual(values = c("Activated or processed" = "#1f4e79",
                               "Eligible, not activated" = "#d1495b",
                               "Potentially eligible" = "#edae49",
                               "Ineligible" = "grey70",
                               "Missing status" = "grey40")) +
  labs(title = "Traffic-calming status by 2025 predicted risk decile",
       x = "2025 predicted risk decile (1 = lowest, 10 = highest)",
       y = "Share of all segments in decile", fill = NULL) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")
ggsave(file.path(fig_dir, "fig_c1b_status_mix_by_decile.png"), fig_c1b,
       width = 8, height = 5, dpi = 300, bg = "white")

# ---- 4. Task 2: high-risk thresholds -----------------------------------------
# Top 5% / 10% / 20% of citywide predicted risk. These are analytic choices,
# not official program rules. Same rule as member B: risk_pctile > 0.90 for top 10%.
thresholds <- c(0.05, 0.10, 0.20)

threshold_comparison <- map_dfr(thresholds, function(t) {
  risk_long %>%
    filter(risk_pctile > 1 - t) %>%
    group_by(risk_year) %>%
    summarize(
      threshold          = paste0("Top ", t * 100, "%"),
      n_high_risk        = n(),
      n_eligible_not_activated = sum(audit_status_group == "eligible_not_activated"),
      n_activated        = sum(audit_status_group == "activated"),
      n_ineligible       = sum(audit_status_group == "ineligible"),
      n_potentially_eligible = sum(audit_status_group == "potentially_eligible"),
      n_missing          = sum(audit_status_group == "missing"),
      # share of all high-risk segments
      pct_unactivated_of_high_risk = n_eligible_not_activated / n_high_risk,
      pct_ineligible_of_high_risk  = n_ineligible / n_high_risk,
      # share of high-risk segments that are eligible or activated
      pct_unactivated_of_high_risk_determined = n_eligible_not_activated /
        (n_eligible_not_activated + n_activated),
      .groups = "drop")
}) %>% arrange(risk_year, n_high_risk)
threshold_comparison
write_csv(threshold_comparison, file.path(out_dir, "risk_threshold_comparison.csv"))

# Overlap of the 2024 and 2025 top-10% candidate lists (do not add them together)
cand24 <- risk_long %>% filter(risk_year == 2024, risk_pctile > 0.90,
                               audit_status_group == "eligible_not_activated") %>% pull(SEG_ID)
cand25 <- risk_long %>% filter(risk_year == 2025, risk_pctile > 0.90,
                               audit_status_group == "eligible_not_activated") %>% pull(SEG_ID)
candidate_overlap <- tibble(
  n_candidates_2024 = length(cand24),
  n_candidates_2025 = length(cand25),
  n_in_both_years   = length(intersect(cand24, cand25)),
  n_unique_either_year = length(union(cand24, cand25)))
candidate_overlap
write_csv(candidate_overlap, file.path(out_dir, "candidate_overlap_2024_2025.csv"))

# High-risk unactivated segments, 2025 forward ranking, top 10%
high_risk_unactivated <- rank25 %>%
  mutate(citywide_rank = rank(-risk_2025, ties.method = "first")) %>%
  filter(pctile_2025 > 0.90, audit_status_group == "eligible_not_activated") %>%
  left_join(rank24 %>% select(SEG_ID, risk_score_2024 = risk_score,
                              top10_2024 = top10pct, injury_crash_2024 = any_inj),
            by = "SEG_ID") %>%
  arrange(citywide_rank) %>%
  select(SEG_ID, Hundred_Block, planning_district, risk_2025, pctile_2025, citywide_rank,
         status_raw, top10_2024, injury_crash_2024)
write_csv(high_risk_unactivated, file.path(out_dir, "high_risk_unactivated_2025_top10.csv"))

# High-risk but ineligible segments: reported separately, not added to the review list
high_risk_ineligible_district <- rank25 %>%
  filter(pctile_2025 > 0.90, audit_status_group == "ineligible") %>%
  count(planning_district, name = "n_high_risk_ineligible") %>%
  arrange(desc(n_high_risk_ineligible))
write_csv(high_risk_ineligible_district, file.path(out_dir, "high_risk_ineligible_by_district_2025.csv"))

# ---- 5. Task 2: planning-district policy gaps ---------------------------------
district_gap <- risk_long %>%
  filter(risk_year == 2025) %>%
  mutate(high_risk = risk_pctile > 0.90) %>%
  group_by(planning_district) %>%
  summarize(
    n_segments         = n(),
    n_determined       = sum(determined),
    n_activated        = sum(activated),
    activation_rate    = n_activated / n_determined,           # denominator: eligible + activated
    mean_risk_2025     = mean(risk),
    n_high_risk        = sum(high_risk),
    n_high_risk_determined  = sum(high_risk & determined),
    n_high_risk_activated   = sum(high_risk & audit_status_group == "activated"),
    n_high_risk_unactivated = sum(high_risk & audit_status_group == "eligible_not_activated"),
    n_high_risk_ineligible  = sum(high_risk & audit_status_group == "ineligible"),
    # denominator: high-risk segments that are eligible or activated
    high_risk_unactivated_share = n_high_risk_unactivated / n_high_risk_determined,
    .groups = "drop") %>%
  mutate(share_of_all_candidates = n_high_risk_unactivated / sum(n_high_risk_unactivated)) %>%
  arrange(desc(n_high_risk_unactivated))
district_gap
write_csv(district_gap, file.path(out_dir, "district_policy_gap_2025.csv"))

# Figure C3: candidates and unactivated share by planning district
fig_c3_data <- district_gap %>%
  mutate(planning_district = reorder(planning_district, high_risk_unactivated_share))
fig_c3 <- ggplot(fig_c3_data, aes(y = planning_district)) +
  geom_col(aes(x = high_risk_unactivated_share), fill = "#d1495b", width = 0.7) +
  geom_vline(xintercept = sum(district_gap$n_high_risk_unactivated) /
               sum(district_gap$n_high_risk_determined),
             linetype = "dashed", color = "grey40") +
  # labels sit inside the bars so the dashed citywide line does not cross them
  geom_text(aes(x = 0, label = paste0(n_high_risk_unactivated, " / ", n_high_risk_determined)),
            hjust = -0.15, size = 3, color = "white", fontface = "bold") +
  scale_x_continuous(labels = percent_format(accuracy = 1), limits = c(0, 1),
                     expand = expansion(mult = c(0, 0.05))) +
  labs(title = "Policy gap among high-risk segments, by planning district",
       subtitle = "Top 10% of 2025 predicted risk; share that is 'Eligible for review' but not activated",
       x = "Unactivated share (labels: unactivated / eligible-or-activated high-risk segments)",
       y = NULL,
       caption = "Dashed line = citywide share. Ineligible high-risk segments are excluded from the denominator.") +
  theme_minimal(base_size = 11)
ggsave(file.path(fig_dir, "fig_c3_policy_gap_by_district.png"), fig_c3,
       width = 8.5, height = 6, dpi = 300, bg = "white")

# ---- 6. Task 2: map of high-risk unactivated segments ------------------------
map_data <- segs %>%
  select(SEG_ID) %>%
  left_join(rank25 %>% select(SEG_ID, pctile_2025, audit_status_group, planning_district),
            by = "SEG_ID") %>%
  mutate(map_class = case_when(
    pctile_2025 > 0.90 & audit_status_group == "eligible_not_activated" ~ "High risk, eligible, not activated",
    pctile_2025 > 0.90 & audit_status_group == "activated"              ~ "High risk, activated or processed",
    pctile_2025 > 0.90 & audit_status_group == "ineligible"             ~ "High risk, ineligible",
    TRUE ~ "Other segments"),
    map_class = factor(map_class, levels = c("Other segments", "High risk, ineligible",
                                             "High risk, activated or processed",
                                             "High risk, eligible, not activated"))) %>%
  arrange(map_class)   # draw highlighted segments last

# Label only the districts with the most candidates (40 or more), placed at the
# centre of each district's segments, so the labels do not hide the street lines
label_districts <- district_gap$planning_district[district_gap$n_high_risk_unactivated >= 40]
district_labels <- map_data %>%
  filter(planning_district %in% label_districts) %>%
  group_by(planning_district) %>%
  summarize(geom = st_union(geom), .groups = "drop") %>%
  st_point_on_surface()

fig_c2 <- ggplot() +
  # background streets: very light so the candidates stand out
  geom_sf(data = filter(map_data, map_class == "Other segments"),
          color = "grey90", linewidth = 0.1) +
  # other high-risk segments: thin
  geom_sf(data = filter(map_data, map_class %in% c("High risk, ineligible",
                                                   "High risk, activated or processed")),
          aes(color = map_class), linewidth = 0.35) +
  # the 2025 candidates: thick and drawn last
  geom_sf(data = filter(map_data, map_class == "High risk, eligible, not activated"),
          aes(color = map_class), linewidth = 0.9) +
  geom_sf_text(data = district_labels, aes(label = planning_district),
               size = 3, color = "grey20", fontface = "bold") +
  scale_color_manual(values = c("High risk, ineligible" = "grey65",
                                "High risk, activated or processed" = "#7fa7c9",
                                "High risk, eligible, not activated" = "#d1495b"),
                     labels = c("High risk, ineligible" = "High risk, ineligible",
                                "High risk, activated or processed" = "High risk, activated or processed",
                                "High risk, eligible, not activated" =
                                  paste0("High risk, eligible, not activated (n = ",
                                         sum(map_data$map_class == "High risk, eligible, not activated"), ")"))) +
  labs(title = "High-risk eligible streets not yet in the traffic-calming pipeline",
       subtitle = "Top 10% of 2025 forward predicted injury-crash risk; status from the 2026 public workflow snapshot",
       color = NULL,
       caption = "Labels: planning districts with 40 or more candidate segments.") +
  theme_void(base_size = 12) +
  theme(legend.position = c(0.78, 0.15),
        legend.background = element_rect(fill = "white", color = NA),
        plot.margin = margin(5, 5, 5, 5)) +
  guides(color = guide_legend(override.aes = list(linewidth = 2.5)))
ggsave(file.path(fig_dir, "fig_c2_high_risk_unactivated_map.png"), fig_c2,
       width = 9, height = 9.5, dpi = 300, bg = "white")

message("06_policy_activation.R finished. Outputs written to ", out_dir)
