# Extreme Fire Weather and Residential Wildfire Exposure in Oregon
**Maeve Lee and Tony Chakarova**  
EMES 546: Modeling Catastrophe Risk & Resilience

[Results for all 36 counties](Final_outputs/county_comparison.csv)

## Research question

How much does model choice change estimates of extreme fire weather in Oregon? Do counties with more extreme fire weather also have a larger share of residential buildings in high wildfire-hazard zones?

We studied all 36 Oregon counties during May–October. The weather record covers 1991–2024, and the historical fire comparison covers 1992–2024.

## Data sources

- [gridMET](https://www.drought.gov/data-maps-tools/gridded-surface-meteorological-gridmet-dataset): Daily vapor pressure deficit (VPD), a measure of atmospheric dryness, in kilopascals.
- [U.S. Census Bureau](https://www.census.gov/geographies/mapping-files/time-series/geo/cartographic-boundary.html): County boundaries from 2018 for the weather and fire analyses and 2023 for building exposure.
- [FEMA USA Structures](https://gis-fema.hub.arcgis.com/pages/usa-structures): Oregon residential building footprints. Counts represent buildings, not households or people.
- [USFS Wildfire Hazard Potential, 2023](https://doi.org/10.2737/RDS-2015-0047-4): A map of where wildfire could be difficult to control. We counted buildings in its high and very high categories as exposed.
- [Fire Program Analysis Fire-Occurrence Database, 7th edition](https://doi.org/10.2737/RDS-2013-0009.7): Fire discovery dates, locations, and reported acreage.

## Analysis

**A. Extreme fire weather.** We calculated area-weighted daily county-average VPD. For each county, we fitted a generalized extreme value (GEV) model to the highest daily VPD each season and a generalized Pareto distribution (GPD) to episode peaks above the county’s 97th percentile. Grouping nearby exceedances avoided counting several days from the same dry spell as separate events. We compared 10-, 25-, and 50-year return levels, examined uncertainty, tested different thresholds and episode gaps, and compared daily peaks with the driest seven-day average.

**B. Residential exposure.** We placed one point inside each residential footprint and looked up its wildfire-hazard category. We compared the number and percentage of buildings in high or very high zones with the percentage of county land in those zones.

**C. Historical fire activity.** We matched fire discovery locations to counties and compared seasonal weather with fire counts, total reported acreage, and the largest reported fire. Thirteen county-years had no matched fire total; we kept these missing rather than assuming no fires occurred.

## Main findings

- GEV and GPD produced nearly identical rankings of 25-year peak dryness across counties (Spearman correlation: 0.991).
- Of 1,766,399 residential buildings on classified land, 76,632 (4.34%) were in high or very high hazard zones. This percentage excludes 10,412 building points in cells mapped as water.
- Sherman had the highest modeled peak dryness, Josephine had the highest exposed share (34.22%), and Deschutes had the largest exposed count (27,307 buildings).
- In 30 of 36 counties, seasons with higher peak VPD tended to have greater reported fire acreage. The median county correlation was stronger for acreage (0.21) than for fire count (0.07).

## Reproduce the final comparisons

Change to the main project directory. The raw spatial datasets are not bundled with this repository.

To regenerate the final tables and figures from the included CSVs, run this in a terminal with R and `ggplot2` installed:

```text
Rscript OregonFinal.R
```

This step reads `oregon_fire_data.csv`, `oregon_county_wildfire_exposure.csv`, `Fire_outputs/county_fire_weather.csv`, and `VPD_outputs/netcdf_1991_2024/county_peak_vs_sustained.csv`. It writes to `Final_outputs/`. No weather download is needed.

## Rebuild from source data

### Download the weather files on Windows

Place `read_gridmet_data.py` and its helper `gridmetter.py` together in `data_prep/`. In the downloader, set `weather_output_folder = "OR_Weather"` instead of `"WeatherData"` so the files go where the R script expects them. From the main project directory, run:

```powershell
py data_prep/read_gridmet_data.py
```

The downloader requests `vpd_1991.nc` through `vpd_2024.nc` and skips existing files. If the files are already in `OR_Weather/`, skip this step. The older `aggregate_gridmet_data_to_shape.py` workflow produced county weather CSVs; this project reads the NetCDF files directly and does not need those CSVs or the county grid-point folders.

### Run the analyses

1. **Daily VPD — `OregonVPD.R`**  
   Reads the annual NetCDF files and the complete 2018 county shapefile in `cb_2018_us_county_500k/`. Produces county-day VPD, return levels, and sensitivity checks.

2. **Weekly VPD — `OregonWeeklyVPD.R`**  
   Uses the daily series from Step 1 to compare seven-day and single-day extremes.

3. **Buildings — `residential_exposure.Rmd`**  
   Uses the Oregon Structures geodatabase and classified hazard raster to create `oregon_county_wildfire_exposure.csv`. Run the notebook separately; it does not depend on the weather fits.

4. **Fire records — `OregonFires.R`**  
   Extracts Oregon records from `FPA_FOD/Data/FPA_FOD_20260615.gpkg`. Skip this step if using the included Oregon fire CSV.

5. **Fire and weather — `OregonFireWeather.R`**  
   Combines the fire records with annual weather summaries to produce county-year comparisons.

6. **Final results — `OregonFinal.R`**  
   Joins weather, exposure, and fire results by county and audits missing county-years.

For Longleaf batch jobs, specify the weather study years explicitly:

```bash
sbatch OregonVPD.bash --stage all --source netcdf --start 1991 --end 2024
```

Submit the other R scripts using `OregonAnalysis.bash` followed by the script name, for example:

```bash
sbatch OregonAnalysis.bash OregonWeeklyVPD.R
```

Wait for each step’s required inputs to finish before submitting it.

## Key outputs

- [Return levels](VPD_outputs/netcdf_1991_2024/return_levels.csv): County estimates and confidence intervals for both models at all three return periods.
- [County fire and weather history](Fire_outputs/county_fire_weather.csv): Annual weather and reported fire activity by county.
- [County comparison](Final_outputs/county_comparison.csv): Combined results for all 36 counties.
- [Three-county comparison](Final_outputs/three_county_comparison.csv): Sherman, Josephine, and Deschutes compared by dryness, exposed count, and exposed share.
- [Fire record audit](Final_outputs/fire_record_audit.csv): Checks on the 13 county-years without matched fire totals.

Exposure means that a building is located in a high or very high hazard zone, not that it burned. Reported fire acreage is assigned to the county where a fire was discovered, not necessarily the county where every acre burned.
