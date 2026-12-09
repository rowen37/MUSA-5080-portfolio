# Completed modeling run — 8 December 2026

The risk models were built and evaluated on the handoff panel
`data/derived/model_panel.csv` (165,008 rows, 41 columns) produced by member 1's
pipeline (see `member1/Member1.md`). All modeling used only course-taught
functions. Evaluation is out-of-time (train 2021–2023, test 2024) plus
leave-district-out cross-validation; spatial dependence is handled through
time-lagged spatial features rather than a simultaneous SAR term, and the
remaining dependence is measured with residual Moran's I. No results in this
folder were fitted, tuned or selected on the test year.

## Deliverable and executed results

Three scripts, each run end-to-end from the repository root:

| Script | What it does | Key outputs |
|---|---|---|
| `R/04_model_baseline.R` | Naive persistence rule and one-variable logistic baseline | `baseline_results_2024.csv` |
| `R/05_model_expanded.R` | m0→m3 predictor progression, out-of-time + leave-district-out validation, residual Moran's I | `model_comparison_2024.csv`, `ldo_cv_results.csv`, `moran_residual_2024.csv` |
| Forward scoring (course-style blocks 8–9, to be folded into `R/06_*.R`) | Full-data refit, 2025 risk scores, review-capacity curve | `risk_ranking_2025.csv`, `review_capacity_curve.csv` |

### Model progression, held-out year 2024

| Model | Predictors | AUC | Top-10% capture | Top-25% capture |
|---|---|---:|---:|---:|
| naive rule | last-year crash → predict crash | 0.6527 | 0.3765 | 0.4741 |
| m0 | `inj_lag1` | 0.6551 | 0.3765 | 0.4741 |
| m1 | + spatial (`nbr_inj_500ft_lag1`, `knn_inj_dist_lag1`) | 0.7245 | 0.3868 | 0.5568 |
| m2 | + ACS context (8 variables + 2 flags) | 0.7334 | 0.3865 | 0.5630 |
| m3 | + full own-history (KSI, VRU, cumulative) | **0.8037** | **0.4773** | **0.6902** |

- The largest single gain comes from the **spatial features** (+0.07 AUC) and the
  **full own-history set** (+0.07 more). ACS context adds little once a segment's
  own history is known (+0.009) — an honest negative result worth reporting.
- Flagging the riskiest 10% of segments (4,125 streets) captures **47.7% of all
  segments that actually had an injury crash in 2024** (3,105 positives): roughly
  **5× the efficiency of untargeted review** (4.8× exactly).
- One extra prior-year injury crash multiplies the odds of a next-year injury
  crash by **3.99** (m0 odds ratio) — segment risk is strongly persistent.

### Validation results

| Check | m0 | m1 | m2 | m3 |
|---|---:|---:|---:|---:|
| Out-of-time AUC (test 2024) | 0.6551 | 0.7245 | 0.7334 | 0.8037 |
| Leave-district-out AUC | 0.6196 | 0.7223 | 0.7307 | 0.8019 |
| Residual Moran's I (nsim = 499) | 0.0281 | 0.0235 | 0.0214 | 0.0135 |

- **Spatial generalisation holds**: leave-district-out AUC (0.8019) is within
  0.002 of the out-of-time AUC, so the model is not memorising districts. In the
  `North Delaware` fold `acs_low_population` becomes constant after the district
  is held out and is dropped for that fold only (logged in
  `logs/06_model_expanded.log`).
- **Spatial dependence is substantially absorbed by features**: residual Moran's I
  falls from 0.0281 (baseline) to 0.0135 (m3) — cut roughly in half — because the
  spatial lag is carried by time-lagged neighbour features rather than a
  simultaneous SAR term. All p-values are 0.002 (the floor of `nsim = 499`), so
  the correct reading is the **magnitude trend**, not significance; some residual
  clustering remains and is acknowledged as a limitation.
- Fitting a SAR/SEM was considered and rejected: both require neighbours'
  **same-year** outcomes, which are unavailable at prediction time and would leak
  the answer into the predictors.

### Policy product

- `risk_ranking_2024.csv`: every 2024 segment with its m3 risk score, percentile,
  top-10% flag, actual outcome, workflow status and block label. 4,126 segments in
  the top 10%: **861 eligible-but-not-activated**, 958 activated, 2,288 ineligible,
  12 missing, 7 potentially eligible.
- `risk_ranking_2025.csv`: forward product for the next review cycle — all
  41,252 segments rescored by the model refit on 2021–2024, with lag features
  rolled forward one year and spatial features recomputed from 2024 crash
  locations (verified: mean predicted 2025 risk 0.0843 vs actual 2024 rate 0.0753;
  4,212 injury crashes in the spatial features; all neighbour counts non-negative).
- `review_capacity_curve.csv`: the 10% threshold is **not fixed a priori**. The
  public layer exposes no request dates or status-change dates, so no official
  annual review capacity can be estimated; the curve lets the program choose k by
  budget: top 500 → 10.7% capture (8.8× random), top 1,000 → 19.2% (7.9×),
  top 2,000 → 31.4% (6.5×). Efficiency decays past ~1,000–2,000 reviews.

### Premise check (motivates the project)

Among the 21,756 segments with a determined workflow status, activation rises
only from 38.3% in the lowest predicted-risk quartile to 45.7% in the highest —
activation is statistically associated with risk (p ≈ 2.8e-24) but responds to it
only weakly; more than half of the highest-risk streets remain outside the
activated set. In the top risk decile, 55.5% of segments are **not even
eligible** (mostly arterial corridors), suggesting the eligibility criteria
themselves — not only activation — deserve review.

## Data facts discovered during modeling

- **`acs_imputed` and `acs_missing` are identical columns** (verified across all
  165,008 rows; 0 differing rows), and `acs_low_population` is a strict subset of
  them. Only `acs_imputed` and `acs_low_population` are used; including both
  duplicates makes the coefficient unestimable. Worth fixing at the pipeline level.
- When the GeoPackage is read with `read_csv`/vroom defaults, the 16 single-space
  `oneway` values of the 4 blank-direction segments become `NA` automatically
  (`trim_ws`), matching member 1's documented 172 missing rows; no manual
  recoding is needed under readr defaults.

## Limits to carry into the group report

- Single test year (2024). A rolling-origin check (train 2021–2022, test 2023)
  would strengthen the temporal claim.
- The m3 coefficients are highly collinear (own-history correlations 0.75–0.91)
  and the m3 model is for **prediction and ranking only**; interpret individual
  coefficients from m2, never from m3, and never fit `target ~ .`.
- Binary-any-injury models saturate near the top of the ranking (many segments at
  score ≈ 1.0), so ordering among the very highest-risk segments is arbitrary; a
  Poisson count model would break ties with expected injury counts.
- Intersection crashes were assigned to the smallest `SEG_ID` by member 1's tie
  rule; the ranking inherits that convention and its sensitivity was not re-tested.
- The 2025 forward scores are model expectations, not validated predictions
  (2025 truth does not exist yet); the 2024 ranking is the validated product.
- `audit_status_group` and `audit_n_devices_2026` were used for policy
  cross-tabulation only, never as predictors, per `model_spec.json`.
