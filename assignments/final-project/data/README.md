# Final-project data

Restore raw inputs using `R/00_get_release_data.R` from the repository root. Inputs come
from the pinned `final-project-data-v0.1.0` release; `manifest.csv` and `SHA256SUMS.txt`
record its provenance. Run `01_clean_data.R`, then `02_build_features.R`.
The release checksum for `README.md` refers to the original release documentation;
this file is the repository's updated instructions. Raw-input, manifest and status-count
checksums were verified unchanged. `data_snapshot_manifest.csv` records hashes of the
actual input/cache/output files included in this completed handoff.

- `raw/`: 2020–2024 crashes and December 2026 traffic-calming workflow/device snapshots.
- `external/`: cached public centerlines, planning districts, SEPTA locations and historical
  ACS 2015–2019 estimates with 2019 tract geometry. No API keys are stored here.
- `derived/model_panel.csv`: ready-to-use segment x target-year analysis table.
- `derived/feature_dictionary.csv`: one row per field, including role and timing.
- `derived/model_spec.json`: explicit predictor/target restrictions and optional fields.
- `derived/cleaning_log.csv`: row counts and exclusions.
- Other derived GeoPackages and CSVs preserve linkage and intermediate counts.

Large data are excluded from Git. Keep folder paths unchanged when restoring the data
handoff package. Modeling must use explicit features rather than `target ~ .`; see the
project README for snapshot limits and the intentional 2021 two-year-lag missing values.
