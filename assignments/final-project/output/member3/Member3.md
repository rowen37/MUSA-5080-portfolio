# Member C: Policy Activation and Equity Analysis

Manching (GitHub: Manching220). Scripts `R/06_policy_activation.R`, `R/07_equity_analysis.R`
and `R/08_policy_recommendations.R`; outputs in `output/member3/`. The full analysis report is
`member3_section.qmd` (rendered to `docs/assignments/final-project/member3_section.html`); the
same results appear in the team report `index.qmd` under *Policy activation and equity*.

## 1. Research objective

Member C uses member B's crash-risk scores to audit Philadelphia's traffic-calming workflow:

1. **Policy activation.** Does public workflow status track predicted injury-crash risk?
2. **High-risk unactivated streets and spatial policy gaps.** Which high-risk, eligible segments
   are not activated, and where are they?
3. **Policy equity.** At similar predicted risk, does activation differ by neighborhood context?
4. **Model fairness.** Do the errors of member B's m3 model differ by neighborhood context?
5. **Policy prioritization.** How should a proactive review list be built?

## 2. Data and methods

| Input | From | Used for |
|---|---|---|
| `output/member2/risk_ranking_2024.csv` | Member B (`R/04_model.R`) | 2024 m3 score, top-10% flag, observed 2024 outcome |
| `output/member2/risk_ranking_2025.csv` | Member B (`R/05_predict_2025.R`) | 2025 forward score and percentile |
| `data/derived/model_panel.csv` | Member A (`R/02_build_features.R`) | ACS 2015–2019 tract context, road class |
| `data/derived/segments_clean.gpkg` | Member A (`R/01_clean_data.R`) | Segment geometry for the map |

**Time logic.** 2024 is the held-out test year (model fairness, strategy back-test); 2025 is the
forward ranking (priorities); 2026 is the workflow status snapshot (audit only, never a predictor).

**Definitions.** Status groups come from `R/01_clean_data.R`. *Activated* = In Review, Awaiting
Petition, In Queue, Scheduled, Complete or Not Warranted; *eligible, not activated* = Eligible for
review. **Activation rate = activated / (activated + eligible, not activated).** A **candidate** is
a segment in the citywide top 10% of 2025 predicted risk that is Eligible for review and not activated.

**Methods.** `dplyr` summaries and joins; risk deciles and ACS quartiles (`ntile()`); `sf` and
`ggplot2` maps; logistic regression with `glm()`, odds ratios (`exp(coef())`) and predicted
probabilities (`predict(type = "response")`); confusion-matrix rates (TPR, FNR, FPR) at a shared
top-10% threshold, a 5% / 20% threshold check and calibration bins; top-*k* screening by capacity.

The policy-equity regressions use eligible-or-activated segments with non-imputed ACS values. The
outcome is 1 if activated and 0 if Eligible for review. E0 uses predicted 2025 risk (per 10
percentile points); E1 adds median household income (per $10,000), renter share, no-vehicle
household share and non-white share (each per 10 percentage points).

## 3. Key findings

All numbers are from the CSVs produced by the final run.

- **Activation.** Of 41,252 segments, 21.4% are activated, 31.3% eligible but not activated and
  46.3% ineligible. Activation is 35.9%–41.0% across 2025 risk deciles 1–8 and 52.2% in the top
  decile (35.9% in the lowest; a 16.3-point difference).
- **High-risk unactivated streets.** In the 2025 top 10% (4,126 segments), 836 are candidates,
  913 are activated and 2,349 are ineligible (79.4% of these are major or minor arterials).
  47.8% of high-risk eligible-or-activated segments are not activated. The 2024 list has 861
  candidates; 593 segments are on both lists.
- **Spatial gaps.** North (147) and Lower North (138) hold 34.1% of candidates. Among districts with
  at least 30 eligible-or-activated high-risk segments, the unactivated share is highest in Lower
  Southwest (41/61), South (39/66) and Lower North (138/235), and lowest in Upper Far Northeast
  (6/36) and Upper Northwest (18/70).
- **Policy equity.** 840 segments in tracts with imputed ACS values are excluded (40,412 remain).
  Among top-10% segments, activation is 46.8%, 46.8%, 62.6% and 71.7% from the lowest- to the
  highest-income quartile. In E1 (21,641 segments in 374 tracts), each additional $10,000 of median
  income has an odds ratio of 1.101 (p < 0.001); moving income from its 25th to its 75th percentile
  raises predicted activation from 36.5% to 44.0%. Renter share (OR 1.003) and vehicle access
  (OR 1.000) show no association; non-white share has OR 1.023 once income is controlled.
- **Model fairness (2024, 40,412 segments).** Overall TPR 47.0%, FNR 53.0%, FPR 6.7%. FNR rises
  from 46.6% in the lowest-income quartile to 61.0% in the highest, while FPR falls from 9.7% to
  3.4%. The same direction holds by non-white and renter share and at the 5% and 20% thresholds.
  Injury-crash base rates are 9.1% and 5.0% in the lowest- and highest-income quartiles.
- **Prioritization (retrospective simulation, 2024 outcomes and 2026 status).** At capacity 500,
  Strategy A (citywide top 500, then eligible only) yields 77 eligible segments, 46 of them with a
  2024 injury crash; Strategy B (eligible first, then top 500 by risk) yields 188; 500 random
  eligible segments would yield about 28.

## 4. Policy recommendations

1. Add a proactive review track next to resident requests, using Strategy B. The demonstration
   2025 list (`priority_review_list_2025.csv`) holds the top 1,000 eligible, unactivated segments in
   tiers of 100, 250, 500 and 1,000. Its first 500 segments are 46.8% lowest-income quartile,
   compared with 25.7% of the eligible pool.
2. Report activation gaps by neighborhood each program cycle.
3. Keep resident requests open everywhere; the model misses more injury-crash streets in
   higher-income tracts.
4. Review eligibility rules separately for high-risk ineligible streets, most of them arterials.

## 5. Code and outputs

| Output (in `output/member3/`) | Script | Report element |
|---|---|---|
| `policy_status_summary.csv`, `activation_by_risk_decile.csv`, `status_by_risk_decile.csv`, `activation_top_vs_bottom_decile.csv` | 06 | Fig C1, text |
| `risk_threshold_comparison.csv`, `candidate_overlap_2024_2025.csv`, `high_risk_unactivated_2025_top10.csv`, `high_risk_ineligible_by_district_2025.csv` | 06 | threshold table, text |
| `district_policy_gap_2025.csv` | 06 | Fig C3, text |
| `figures/fig_c1_*`, `fig_c1b_*`, `fig_c2_*`, `fig_c3_*` | 06 | Figs C1–C3 |
| `acs_quartile_ranges.csv`, `acs_correlations.csv`, `equity_descriptive_by_quartile.csv`, `figures/fig_c4_*` | 07 | Fig C4, text |
| `equity_regression_results.csv`, `equity_regression_sample.csv`, `equity_regression_probability_change.csv`, `figures/fig_c4b_*` | 07 | regression table, text |
| `model_fairness_by_quartile_2024.csv`, `model_fairness_overall_2024.csv`, `model_fairness_thresholds_2024.csv`, `model_calibration_by_income_2024.csv`, `figures/fig_c5_*` | 07 | Fig C5, fairness table |
| `priority_top500_by_income_2025.csv`, `high_risk_road_class_2025.csv` | 07 | text |
| `review_strategy_comparison_2024.csv`, `strategy_a_pool_2024.csv`, `review_capacity_comparison_2025.csv`, `priority_review_list_2025.csv`, `priority_top500_by_district_2025.csv`, `figures/fig_c6_*` | 08 | Fig C6, strategy table, text |
| `logs/input_manifest.csv`, `logs/sessionInfo.txt` | — | input checksums, R session |

## 6. Reproduction

After member A's data pipeline (`R/00`–`R/02`) and member B's rankings are in place, run from the
repository root:

```r
source("assignments/final-project/R/06_policy_activation.R")
source("assignments/final-project/R/07_equity_analysis.R")
source("assignments/final-project/R/08_policy_recommendations.R")
```

Then render the report with `quarto render assignments/final-project/member3_section.qmd`
(or `index.qmd` for the team report).
Packages: `readr`, `dplyr`, `tidyr`, `ggplot2`, `sf`, `purrr`, `scales`. The final run used
R 4.6.1 on 10 December 2026; all three scripts completed, and `member3_section.qmd` and `index.qmd` rendered without errors.
`logs/input_manifest.csv` records the size and MD5 checksum of each input file. The 2025 ranking
in member B's commit `76ebc17` added two columns (`expected_injuries_2025`, `top10pct`); the
risk scores themselves are unchanged and the Member C scripts do not use the new columns.

## 7. Limitations

The status layer has no request or status-change dates, so "not activated" does not show that no
request was made, and activation accumulates over years while risk is measured for 2024–2025. ACS
values are 2015–2019 tract estimates shared by all segments in a tract, so the effective sample in
the regression is closer to 374 tracts than to 21,641 segments; member B's risk score also uses
ACS, so E1 cannot fully separate risk from context. Quartiles are segment-weighted. Results are
associations, not causal effects. The 2025 list is a forecast, and many scores near 1.0 make the
order among the very top segments arbitrary.
