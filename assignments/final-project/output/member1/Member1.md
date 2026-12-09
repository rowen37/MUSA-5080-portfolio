# Completed data-processing run — 7 December 2026

The supplied data-cleaning and feature-engineering scripts were executed and repaired
against starter release `final-project-data-v0.1.0`, in an isolated checkout of the
portfolio repository at commit `2f4ca78`. No changes have been pushed to GitHub.

## Deliverable and executed results

`data/derived/model_panel.csv` contains **165,008 rows and 41 columns**: 41,252 street
segments, each observed in target years 2021–2024. The 41 columns include outcomes,
IDs, features and audit fields; they are not 41 interchangeable predictors.

| Measure | Result |
|---|---:|
| Raw crash records | 36,303 |
| Crashes after Philadelphia-county filter | 35,454 |
| Crashes after outside-trafficway exclusion | 34,414 |
| Crashes successfully assigned within 75 feet | 34,327 |
| Unmatched crashes, retained in a separate audit CSV | 87 |
| Crashes with multiple segments within one foot of minimum distance | 3,881 |
| Raw segment records | 41,444 |
| Distinct segments after consolidation | 41,252 |
| Segment-year outcome rows, 2020–2024 | 206,260 |
| Centerline matches | 41,213 / 41,252 (99.905%) |
| Historical ACS tracts | 384 |
| Tracts below 100 people | 9 |
| Tracts with missing/invalid context values | 10 |
| Tracts with any median replacement (overlapping categories) | 10 |
| Distinct SEPTA coordinate locations | 290 |
| Default historical predictor candidates | 19 |
| Optional current-snapshot covariates | 9 |
| Segment-years with at least one injury crash | 8.224% |

### Counts by target year

| Target year | Rows | All retained crashes | Injury crashes | KSI crashes | Positive segment-years |
|---|---:|---:|---:|---:|---:|
| 2021 | 41,252 | 8,033 | 5,404 | 482 | 3,759 |
| 2022 | 41,252 | 6,484 | 4,541 | 447 | 3,301 |
| 2023 | 41,252 | 6,492 | 4,634 | 464 | 3,405 |
| 2024 | 41,252 | 5,630 | 4,212 | 418 | 3,105 |

## Repairs and methodological changes

1. **Historical ACS instead of future information.** Replaced the proposed 2019–2023
   ACS estimates with the 2015–2019 five-year release and matching 2019 tract geometry.
   The latter was published on 10 December 2020, before all targets. The former was
   published in December 2024. Official release links are in `index.qmd`.
2. **Reliable geometry access.** Fixed the runtime failure caused by assuming a
   GeoPackage geometry column would be named `geometry`; area is now computed from the
   spatial object. Empty-station filtering also uses the spatial object.
3. **Accurate assignment distances.** `snap_dist_ft` is the distance to the line actually
   selected by the deterministic tie rule; `nearest_dist_ft` keeps the minimum distance.
4. **Auditable exclusions and outcomes.** Saved the 87 unmatched records and added
   unknown-severity counts, instead of silently treating unknown severity as known safety.
5. **Explicit feature roles.** Added `model_spec.json` and a 41-row dictionary. Current
   road/station covariates are optional, separately labeled snapshot variables. Same-year
   outcomes and 2026 `audit_` fields are prohibited as predictors.
6. **Robust public downloads.** Added longer timeouts, atomic layer caching and official
   ArcGIS-service pagination as a fallback. ACS credentials are not included in the handoff.

## Validation

- All **23 data checks passed**. See `validation_checks.csv` and `logs/03_validation.log`.
- Checks cover complete unique keys, yearly target totals, every temporal lag, cumulative
  history, missingness, historical-vintage metadata, predictor exclusions and dictionary coverage.
- Stored snap distances were verified for all 34,327 assigned crashes. Twenty sampled
  assignments were independently compared with every candidate segment, including ties.
- Twelve segments across all four target years were independently checked using exact
  distances and directly sorted nearest-crash distances. The sample includes high-neighbor-count lines.
- All five non-documentation entries in the pinned release checksum file matched after
  the final download. The project's `data/README.md` intentionally replaces the original
  release README; its original checksum is not a checksum for the new instructions.
- Quarto successfully executed and rendered `index.qmd` with embedded resources. Its
  displayed counts were checked against the data. `logs/04_render.log` records success.
  The report remains a shared project draft: the other members' model and policy sections
  are still placeholders, not completed results.

## Missing values and model handoff

- `inj_lag2`: **41,252 missing values, all in 2021**, because 2019 crash data are absent.
  Do not convert these to zero. The default candidate list excludes this column; a
  two-lag specification must restrict target years to 2022–2024.
- `state_road` and `n_intersections`: **156 missing rows each**, representing 39 unmatched
  segments repeated over four years. `oneway` has **172 missing rows**, additionally
  including four matched segments with blank direction codes. These are optional
  snapshot covariates, not default historical predictors. Handle missingness explicitly
  if using them in an expanded model.
- The **19 default historical candidates have no missing or nonfinite values**. They
  form an allowlist, not a required all-at-once formula. Avoid redundant lag/cumulative
  features and never fit `target ~ .` on this table.
- `GEOID` is an identifier; load it as character. Planning districts and tracts require
  deliberate categorical encoding and appropriately defined spatial validation.

## Limits to carry into the group report

The segment universe, road geometry and optional road/station attributes are current
snapshots. The analysis is retrospective on that fixed network, not a reconstruction
of historical network conditions. Lagged crashes exclude the target year, but the raw
release has no original publication timestamps; a real deployment needs a reporting-lag
policy. Station proximity is transit access, not an observed pedestrian count. Tied
intersection crashes use the smallest segment ID, so assignment sensitivity should be
checked before interpreting individual-road priorities. Recorded zeros do not prove
that no crash occurred. Policy-audit status is not evidence of treatment effectiveness.

The source-layer read emitted a GDAL warning about duplicated internal GeoJSON feature
IDs. The analytical key is `SEG_ID`, which is separately consolidated and checked; the
warning did not stop processing or invalidate those key checks. R and package versions
are recorded in `session_info.txt`.

Standard Quarto initially could not write its user-level styling cache in this managed
environment. Rendering succeeded with a temporary workspace-local cache, keeping the
installed Quarto and project style unchanged. This is an environment detail, not a
required change to the team's normal render command.
