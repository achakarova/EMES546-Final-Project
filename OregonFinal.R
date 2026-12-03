# Run from OregonProj: sbatch OregonAnalysis.bash OregonFinal.R
library(ggplot2)
out <- "Final_outputs"
dir.create(out, showWarnings = FALSE)
save_table <- function(x, name) write.csv(x, file.path(out, name), row.names = FALSE)

## Part 1: Check the county and year matches ##
vpd <- read.csv("VPD_outputs/netcdf_1991_2024/county_peak_vs_sustained.csv")
homes <- read.csv("oregon_county_wildfire_exposure.csv")
history <- read.csv("Fire_outputs/county_fire_weather.csv")
vpd <- subset(vpd, period == 25) #use the same return period for all models
stopifnot(nrow(vpd) == 36, nrow(homes) == 36, !anyDuplicated(vpd$county),
          !anyDuplicated(homes$county), setequal(vpd$county, homes$county),
          setequal(vpd$county, history$county), all(history$year %in% 1992:2024),
          !anyDuplicated(history[c("county","year")]), nrow(history) == 36 * 33)
history$period <- ifelse(history$year <= 2001, "1992-2001", "2002-2024")

gaps <- subset(history, is.na(fire_count), select = c(county, year))
fires <- read.csv("oregon_fire_data.csv", stringsAsFactors = FALSE)
dates <- as.Date(substr(fires$DISCOVERY_DATE, 1, 10))
stopifnot(!anyNA(dates))
source_county <- intersect(c("FIPS_NAME", "COUNTY_NAME"), names(fires))
gaps$source_records <- rep(NA_integer_, nrow(gaps))
if (length(source_county) > 0) {
  county_name <- function(x) sub(" county$", "", tolower(trimws(x)))
  name <- county_name(fires[[source_county[1]]])
  year <- as.integer(format(dates, "%Y"))
  in_season <- as.integer(format(dates, "%m")) %in% 5:10
  for (i in seq_len(nrow(gaps))) {
    gaps$source_records[i] <- sum(name == county_name(gaps$county[i]) &
                                  year == gaps$year[i] & in_season, na.rm = TRUE)
  }
}
save_table(gaps, "fire_record_audit.csv") #0 = no matching county label; not proof of no fires
cat(nrow(gaps), "county-years with no spatially matched fire records\n")

## Part 2: Compare drier years with reported fire acreage within each county ##
rank_cor <- function(x, y) {
  ok <- is.finite(x) & is.finite(y) #use only paired observations
  if (length(unique(x[ok])) < 2 || length(unique(y[ok])) < 2) return(NA_real_)
  cor(x[ok], y[ok], method = "spearman")
}
stats <- do.call(rbind, lapply(split(history, history$county), function(x) {
  data.frame(county = x$county[1], seasons = nrow(x),
             seasons_with_counts = sum(!is.na(x$fire_count)),
             seasons_with_acres = sum(!is.na(x$total_acres)),
             reported_fires_matched = sum(x$fire_count, na.rm = TRUE),
             reported_acres_matched = sum(x$total_acres, na.rm = TRUE),
             peak_vs_acres = rank_cor(x$annual_max, x$total_acres),
             episodes_vs_acres = rank_cor(x$episodes, x$total_acres))
}))
example <- subset(history, county == "Deschutes" & is.finite(total_acres))
largest <- example[which.max(example$total_acres), ]
p <- ggplot(example, aes(annual_max, log10(1 + total_acres))) +
  geom_point(color = "firebrick") + geom_text(data = largest, aes(label = year), vjust = -0.6) +
  labs(title = "Extreme fire weather and reported fire acreage in Deschutes County",
       subtitle = "Each point is one May-October season with matched records",
       x = "Highest daily county-average VPD (kPa)", y = "Reported acreage, log10(1 + acres)") +
  theme_minimal()
ggsave(file.path(out, "deschutes_fire_history.png"), p, width = 8, height = 5)

## Part 3: Join fire weather, residential exposure and historical activity ##
county <- merge(merge(vpd, homes, by = "county"), stats, by = "county")
stopifnot(nrow(county) == 36)
county$share_rank <- rank(-county$pct_buildings_high) #largest exposed share ranks first
county$count_rank <- rank(-county$exposed_buildings) #largest exposed count ranks first
save_table(county, "county_comparison.csv")
focus <- subset(county, county %in% c("Sherman","Josephine","Deschutes"),
                select = c(county, gev_kpa, gev_rank, exposed_buildings, count_rank,
                           valid_land_buildings, pct_buildings_high, share_rank))
save_table(focus, "three_county_comparison.csv")

## Part 4: Does model choice change the relationship with exposure? ##
models <- c("Daily GEV" = "gev_kpa", "Daily GPD" = "gpd_kpa", "7-day GEV" = "weekly_gev_kpa")
panels <- do.call(rbind, lapply(names(models), function(label) {
  data.frame(county = county$county, model = label, vpd = county[[models[[label]]]],
             exposed_pct = county$pct_buildings_high)
}))
panels$model <- factor(panels$model, levels = names(models))
cors <- do.call(rbind, lapply(split(panels, panels$model), function(x) {
  data.frame(model = x$model[1], counties = sum(is.finite(x$vpd) & is.finite(x$exposed_pct)),
             spearman = rank_cor(x$vpd, x$exposed_pct))
}))
save_table(cors, "weather_exposure_correlations.csv")
p <- ggplot(panels, aes(vpd, exposed_pct)) +
  geom_point(color = "steelblue") +
  geom_text(data = subset(panels, county %in% focus$county), aes(label = county),
            vjust = -0.7, size = 3) +
  facet_wrap(~model, nrow = 1) +
  scale_x_continuous(expand = expansion(mult = 0.18)) +
  labs(title = "Extreme fire weather and residential wildfire exposure in Oregon",
       x = "25-year VPD return level (kPa)", y = "Residential buildings on classified land\nin high or very high hazard zones (%)") +
  theme_minimal()
ggsave(file.path(out, "weather_and_exposure.png"), p, width = 12, height = 5)
print(cors, row.names = FALSE)
print(focus, row.names = FALSE)
cat("Finished. Results are in", out, "\n")
