# MUSA 5080 Final Project

## Working title

**Beyond Requests: Predicting High-Risk, Traffic-Calming-Eligible Streets Left Outside Philadelphia's Public Project Pipeline**

This shared project predicts future injury-crash risk at the street-segment level, then compares predicted risk with Philadelphia Streets' public traffic-calming workflow status. The policy product is a proactive review list of high-risk segments that are officially eligible but not visibly activated in the public workflow.

## Repository structure

- `index.qmd`: collaborative Quarto report.
- `R/00_get_release_data.R`: downloads and unpacks the pinned starter-data release.
- `data/README.md`: data instructions; large files are not committed.

## Data

Run:

```r
source("assignments/final-project/R/00_get_release_data.R")
```

The script downloads [Final Project Starter Data v0.1.0](https://github.com/rowen37/MUSA-5080-portfolio/releases/tag/final-project-data-v0.1.0).

## Collaboration

Contributors may edit through branches and pull requests or coordinate direct commits to `main`. Keep code reproducible and do not commit local raw data, credentials, or internal work-allocation notes.

## Reproducibility rule

The current Layer 20 status is a policy-audit overlay, not a historical predictor. Do not use the 2026 workflow snapshot to predict crashes that occurred before the snapshot.
