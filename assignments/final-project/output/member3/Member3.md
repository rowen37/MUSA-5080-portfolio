# Completed policy activation and equity analysis (Member C) — 10 December 2026 (revised)

Member C turns member B's crash-risk scores into a policy audit of Philadelphia's
traffic-calming workflow. All analysis uses member A's data handoff and member B's
saved rankings; no crash-prediction model was retrained or modified. Methods are
limited to course material: dplyr summaries and joins, sf maps, logistic regression
(`glm`), and confusion-matrix fairness metrics as in Week 11 and Assignment 6.

## Responsibility and research questions

| RQ | Question | Script |
|---|---|---|
| RQ1 Policy activation | Does public workflow status track predicted risk? | `R/06_policy_activation.R` |
| RQ2 Policy gap | Which high-risk eligible segments are not visibly activated? | `R/06_policy_activation.R` |
| RQ3 Spatial distribution | Where are they, and do planning districts differ? | `R/06_policy_activation.R` |
| RQ4 Policy equity | At similar risk, does activation differ by neighborhood context? | `R/07_equity_analysis.R` |
| RQ5 Model fairness | Do the m3 model's errors differ by neighborhood context? | `R/07_equity_analysis.R` |
| RQ6 Recommendations | How should a proactive review list be built? | `R/08_policy_recommendations.R` |

## Inputs

| File | From | Used for |
|---|---|---|
| `output/member2/risk_ranking_2024.csv` | Member B (`R/04_model.R`) | 2024 m3 score, top-10% flag, actual 2024 outcome |
| `output/member2/risk_ranking_2025.csv` | Member B (`R/05_predict_2025.R`) | 2025 forward score and percentile |
| `data/derived/model_panel.csv` | Member A (`R/02_build_features.R`) | ACS 2015–2019 tract context, road class |
| `data/derived/segments_clean.gpkg` | Member A (`R/01_clean_data.R`) | Segment geometry for the map |

Time logic: **2024** = held-out test year (model fairness, strategy back-test);
**2025** = forward ranking (priorities, not validated); **2026** = workflow status
snapshot (audit only, never a predictor).

Status groups are taken unchanged from `R/01_clean_data.R`: *activated* = In Review,
Awaiting Petition, In Queue, Scheduled, Complete, Not Warranted; *eligible_not_activated*
= Eligible for review; ineligible, potentially eligible and missing are separate.
**Activation rate = activated / (activated + eligible_not_activated).**

## Data validation (all run inside the scripts with `stopifnot`)

- Both ranking files and the segment layer have 41,252 unique `SEG_ID`s, and the same set.
- `audit_status_group` is identical in the two ranking files and the segment layer.
- ACS values do not vary across target years for any segment; 2024 `any_inj` in the
  panel matches `risk_ranking_2024.csv` for all 41,252 segments.
- 841 segments are in tracts with imputed ACS values and are excluded from equity and
  fairness groups (40,411 segments remain; 21,638 in the regression sample).
- Reproduced member B's counts exactly: 2024 top 10% = 4,126 segments, 861 eligible-not-activated,
  958 activated, 2,288 ineligible, 12 missing, 7 potentially eligible.
- `R/01_clean_data.R` was re-run on the pinned release; `cleaning_log.csv` matched member A's,
  and the rebuilt segment layer matched the handoff `segments_clean.gpkg`.

## Methods (course alignment)

| Task | Method | Course |
|---|---|---|
| Joins and checks | `left_join`, row-count and key checks | Weeks 2–3 |
| Activation by risk | Group rates by risk decile, top vs bottom difference | Week 3 |
| Policy gap | Filtering at top 5/10/20%, district summaries | Weeks 2–3 |
| Map | `sf` data with `ggplot2::geom_sf` | Week 4 |
| Policy equity | ACS quartiles (`ntile`), logistic regression E0/E1, `summary()`, `exp(coef)`, `predict(type = "response")` | Weeks 2, 10–11; A5, A6 |
| Model fairness | TPR / FNR / FPR by group at one shared threshold, threshold check, calibration bins | Weeks 6, 11; A6 |
| Prioritization | Top-k screening, capacity comparison, back-test on 2024 | Weeks 9, 14 |

## Key findings

1. **Activation is only weakly associated with risk.** Activation is ~36–41% across risk deciles 1–8
   and 52.2% in the top decile (35.9% in the lowest; a 16.3-point difference).
2. **Policy gap.** In the 2025 top 10% (4,126 segments), 836 are eligible but not activated,
   913 activated, 2,349 ineligible (79.4% of those are major/minor arterials). 47.8% of
   actionable high-risk segments are not activated. 2024 and 2025 lists share 593 segments.
3. **Districts.** North (147) and Lower North (138) hold 34.1% of candidates. Lower South has the
   highest unactivated share (4/5) but only five segments. Among districts with 30+ eligible-or-activated
   high-risk segments, the share is highest in Lower Southwest (41/61), South (39/66) and Lower North
   (138/235); lowest in Upper Far Northeast (6/36) and Lower Northwest (3/18).
4. **Policy equity.** Among top-10% segments, activation generally increases with income
   (46.9%, 46.8%, 62.0%, 72.2% from lowest to highest quartile). In E1 (21,638 segments in 374 tracts),
   +$10,000 median income → odds ratio 1.101, controlling for risk; at typical values, income at its
   25th vs 75th percentile gives 36.5% vs 44.0% predicted activation. Renter share and vehicle access
   show no association; non-white share OR 1.024 (interpret with caution, r = -0.75 with income).
   Segments share tract ACS values, so p-values overstate certainty.
5. **Model fairness (2024, top-10% flag, 40,411 segments with non-imputed ACS).** Overall TPR 47.0%,
   FNR 53.0%, FPR 6.7% (member B's 47.7% capture uses all 41,252 segments; the gap is the sample). FNR rises from 46.6% (lowest
   income) to 61.3% (highest); FPR falls from 9.8% to 3.4%. Same pattern by non-white and renter
   share; holds at 5% and 20% thresholds. Base rates differ (9.1% vs 5.1%), which is important context.
6. **Strategy (retrospective simulation: 2024 outcomes + 2026 status).** At capacity 500, the
   eligible-first list (Strategy B) contains 188 eligible segments with a 2024 injury crash; the citywide
   top 500 (Strategy A) contains only 77 eligible segments, 46 of them with a crash; random ≈ 28.
   Screening for eligibility before ranking gives a more actionable list under current rules.
   The demonstration 2025 priority list (2025 forecast + 2026 status) uses Strategy B; its first 500
   segments are 46.8% lowest-income quartile (25.7% of the eligible pool).

## Code and output map

| Output (in `output/member3/`) | Script | Report element |
|---|---|---|
| `policy_status_summary.csv`, `activation_by_risk_decile.csv`, `status_by_risk_decile.csv`, `activation_top_vs_bottom_decile.csv` | 06 | Fig C1, text |
| `risk_threshold_comparison.csv`, `candidate_overlap_2024_2025.csv`, `high_risk_unactivated_2025_top10.csv`, `high_risk_ineligible_by_district_2025.csv` | 06 | threshold table |
| `district_policy_gap_2025.csv` | 06 | Fig C3 |
| `figures/fig_c1_*`, `fig_c1b_*` (appendix), `fig_c2_*`, `fig_c3_*` | 06 | Figs C1–C3 |
| `acs_quartile_ranges.csv`, `acs_correlations.csv`, `equity_descriptive_by_quartile.csv` | 07 | Fig C4 |
| `equity_regression_results.csv`, `equity_regression_sample.csv`, `equity_regression_probability_change.csv`, `figures/fig_c4b_equity_predicted_probability.png` (appendix) | 07 | regression table |
| `model_fairness_by_quartile_2024.csv`, `model_fairness_overall_2024.csv`, `model_fairness_thresholds_2024.csv`, `model_calibration_by_income_2024.csv` | 07 | Fig C5, fairness table |
| `priority_top500_by_income_2025.csv`, `high_risk_road_class_2025.csv` | 07 | text |
| `review_strategy_comparison_2024.csv`, `strategy_a_pool_2024.csv`, `review_capacity_comparison_2025.csv`, `priority_review_list_2025.csv`, `priority_top500_by_district_2025.csv`, `figures/fig_c6_*` | 08 | Fig C6, strategy table |

## Reproduction

From the repository root, after members A and B have produced their files:

```r
source("assignments/final-project/R/06_policy_activation.R")
source("assignments/final-project/R/07_equity_analysis.R")
source("assignments/final-project/R/08_policy_recommendations.R")
```

Packages: `readr`, `dplyr`, `tidyr`, `ggplot2`, `sf`, `purrr`, `scales`. Run time is under one
minute. Scripts were executed end-to-end with R 4.3.3 on 10 December 2026. Console logs are in
`logs/06_policy_activation.log`, `logs/07_equity_analysis.log`, `logs/08_policy_recommendations.log`;
`logs/session_info.txt` records `sessionInfo()`, and `logs/input_manifest.csv` records the size and
MD5 checksum of each input file.

## Handoff notes for Member D

- The Member C report section is already in `index.qmd` under *Policy activation and equity*
  (a copy is `member3_section.qmd`). Every number in it is read from the CSVs above.
  The section was knitted successfully with `knitr::knit()`. A full Quarto render of `index.qmd` was
  not run in this environment (no Quarto, and member A's `segment_features.gpkg`, `feature_dictionary.csv`
  and `model_spec.json` were not available); it must be checked on a machine with the full data.
- Script numbering: member B's `Member2.md` mentions folding forward scoring into `R/06_*.R`;
  if B adds a file with that number, rename Member C scripts to 07–09.
- Inconsistencies found in the repository (not changed by Member C):
  `Member2.md` refers to `R/04_model_baseline.R`, `R/05_model_expanded.R` and `logs/`, but the
  repository contains `R/04_model.R` and `R/05_predict_2025.R`; in `R/04_model.R`,
  `history_variants` uses `preds_m3` before it is defined, so the script stops if run top to bottom.
  `output/risk_ranking_2024.csv` duplicates `output/member2/risk_ranking_2024.csv`.
  `README.md` points to `output/validation_checks.csv` and `output/RUN_SUMMARY.md`, which are in
  `output/member1/` or absent. `division-of-work.md` says it must not be committed but is in the repository.

## Limitations

The status layer has no request or status-change dates, so "not activated" does not prove that no
request was made. Activation accumulates over years while risk is for 2024–2025. ACS is a 2015–2019
tract baseline joined by segment midpoint, and the m3 score already uses ACS, so E1 cannot cleanly
separate risk from context. Segments in one tract share ACS values and are not independent observations.
Quartiles are segment-weighted (`ntile()` can split segments with the same tract value across adjacent groups). Results are associations, not causal
effects or evidence of discrimination. The 2025 list is a forecast; many scores near 1.0 make the
order among the very top segments arbitrary.
