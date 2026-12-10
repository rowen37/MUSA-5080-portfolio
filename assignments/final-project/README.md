# MUSA 5080 Final Project

## Working title

**Beyond Requests: Predicting High-Risk, Traffic-Calming-Eligible Streets Left Outside Philadelphia's Public Project Pipeline**

This shared project predicts future injury-crash risk at the street-segment level, then compares predicted risk with Philadelphia Streets' public traffic-calming workflow status. The policy product is a proactive review list of high-risk segments that are officially eligible but not visibly activated in the public workflow.

## Repository structure

- `index.qmd`: collaborative Quarto report.
- `R/00_get_release_data.R`: downloads and unpacks the pinned starter-data release.
- `R/01_clean_data.R`: cleans crashes and segments, assigns crashes to segments, and writes the segment-year outcome panel to `data/derived/`.
- `R/02_build_features.R`: adds temporal and spatial lags, street-centerline, ACS, SEPTA-station and planning-district features, and writes `data/derived/model_panel.csv` with `feature_dictionary.csv`. Requires a Census API key and the `tidycensus` and `FNN` packages; downloaded layers are cached in `data/external/`.
- `R/03_validate_data.R`: checks counts, panel keys, lag dates and predictor roles, then independently verifies sampled crash assignments and spatial features.
- `R/04_model.R`: fits the naive baseline and the m0–m3 logistic progression, out-of-time / rolling-origin / leave-district-out validation, residual Moran's I, the Poisson-as-primary test, and writes the 2024 risk ranking and review-capacity curve to `output/member2/`. Requires `pROC`, `spdep` and `purrr`.
- `R/05_predict_2025.R`: refits on 2021–2024, rolls lag features forward, recomputes the spatial features from 2024 crash locations, and writes the 2025 forward ranking with the Poisson secondary ordering. Requires `FNN` and `purrr`.
- `R/06_policy_activation.R`–`R/08_policy_recommendations.R`: policy activation audit, equity and model-fairness analysis, and the prioritized review list (`output/member3/`). The full Member C report is `member3_section.qmd`; `output/member3/Member3.md` summarizes it.
- `output/member1/`, `output/member2/`, `output/member3/`: per-member run reports, results and logs.
- `data/README.md`: data instructions; large files are not committed.

## Data

Run:

```r
source("assignments/final-project/R/00_get_release_data.R")
source("assignments/final-project/R/01_clean_data.R")
source("assignments/final-project/R/02_build_features.R")
source("assignments/final-project/R/03_validate_data.R")
```

The first script downloads [Final Project Starter Data v0.1.0](https://github.com/rowen37/MUSA-5080-portfolio/releases/tag/final-project-data-v0.1.0).

## Modeling and policy analysis

After the data pipeline, run:

```r
source("assignments/final-project/R/04_model.R")
source("assignments/final-project/R/05_predict_2025.R")
source("assignments/final-project/R/06_policy_activation.R")
source("assignments/final-project/R/07_equity_analysis.R")
source("assignments/final-project/R/08_policy_recommendations.R")
```

`04_model.R` and `05_predict_2025.R` read `data/derived/model_panel.csv` (`05` also reads the cleaned GeoPackages to recompute the spatial features). The policy scripts read the committed rankings in `output/member2/` and write to `output/member3/`.

## Collaboration

Contributors may edit through branches and pull requests or coordinate direct commits to `main`. Keep code reproducible and do not commit local raw data, credentials, or internal work-allocation notes.

## Reproducibility rule

The current Layer 20 status is a policy-audit overlay, not a historical predictor. Do not use the 2026 workflow snapshot to predict crashes that occurred before the snapshot.

## Completed data-processing handoff

The cleaning and feature scripts have been run on the pinned starter release. The main
handoff is `data/derived/model_panel.csv`; its unit is `SEG_ID` x target year (2021–2024).
The completed table has **165,008 rows and 41 columns**, with **41,252 segments**.
Centerline matching succeeded for **41,213 segments (99.905%)**. All **23 data-validation
checks passed**; see `output/member1/validation_checks.csv` and `output/member1/Member1.md`.
Use `data/derived/feature_dictionary.csv` and `data/derived/model_spec.json` when choosing
predictors. All same-year outcomes, segment IDs and `audit_` fields must be excluded from
the right-hand side of a prediction formula. Never fit a target against `.` on this table.
The historical predictor list is an allowlist, not a requirement to put every candidate
in the same model; select a sensible subset, encode grouping fields intentionally, and
check overlapping cumulative/lag features when fitting the final model.

### Time and snapshot limits

- ACS is the **2015–2019 five-year release**, published 10 December 2020, with its matching
  2019 tract geometry. The proposed 2019–2023 ACS vintage was replaced because it was only
  released in December 2024. Both release dates are linked in `index.qmd`.
- Crash features use only years before the target. `inj_lag2` is intentionally missing for
  2021; the default list excludes it. A two-lag model must start in 2022.
- Current road attributes, segment length and SEPTA locations are preserved as optional
  snapshot covariates, separate from the default historical list. The segment universe
  itself is current: this is a retrospective analysis on that network, not historical
  reconstruction. Station access is a proxy, not observed pedestrian volume.
- The pinned crash release lacks original reporting/publication dates. Prior-year lags
  therefore assume records have become available; deployment must account for reporting lag.
- Keep `n_tied_segments` in the cleaned crash layer for intersection-assignment sensitivity.
  `snap_dist_ft` is the selected segment's distance; `nearest_dist_ft` is the closest distance.
- Unknown crash severity is retained as `n_severity_unknown` for outcome auditing.

### Reproduction

From the repository root, with R packages `sf`, `dplyr`, `tidyr`, `readr`, `tidycensus`,
`FNN`, `jsonlite`, `units`, `pROC`, `spdep`, `purrr`, `knitr` and `rmarkdown` installed, run the
data, modeling and policy scripts above in order.
Census authentication is only needed when the historical ACS cache is absent; never commit
a key or `.Renviron`. Public downloads are cached under `data/external/`.

To verify the data sections of the Quarto report after processing:

```sh
quarto render assignments/final-project/index.qmd --to html
```

Run logs are kept per member under `output/member1/`, `output/member2/logs/` and
`output/member3/logs/`. Generated raw, external and derived data stay
outside Git history according to the existing `.gitignore`; share the data handoff ZIP
with the modeling lead or attach it to an appropriate data release. The code update ZIP
contains source files and small logs only. Data processing (member 1), modeling (member 2)
and the policy and equity analysis (member 3) are complete; see the per-member folders under
`output/` for run reports and results.
