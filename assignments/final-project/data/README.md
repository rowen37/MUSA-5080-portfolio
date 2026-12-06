# Data directory

Large data files are distributed through the pinned GitHub Release rather than committed to repository history.

From the repository root, run:

```r
source("assignments/final-project/R/00_get_release_data.R")
```

Expected structure after download:

```text
data/
  raw/
    collision_crash_2020_2024.csv
    traffic_calming_devices.geojson
    traffic_calming_status_by_segment.geojson
  derived/
    traffic_calming_status_counts.csv
```
