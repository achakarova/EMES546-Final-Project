setwd("/nas/longleaf/home/achakaro/OregonProj/")
library(sf)
library(ggplot2)
folder <- "VPD_outputs/netcdf_1991_2024"
dir.create("Fire_outputs", showWarnings = FALSE)
fires <- read.csv("oregon_fire_data.csv")
weather <- read.csv(file.path(folder, "annual_maxima_and_episodes.csv"))
dates <- as.Date(as.character(fires$DISCOVERY_DATE), "%Y-%m-%d")
stopifnot(!anyNA(dates))
fires$year <- as.integer(format(dates, "%Y"))
fires <- fires[format(dates, "%m") %in% sprintf("%02d", 5:10) & fires$year %in% 1992:2024, ]
counties <- st_read("cb_2018_us_county_500k/cb_2018_us_county_500k.shp", quiet = TRUE)
counties <- st_make_valid(st_transform(counties[counties$STATEFP == "41", ], 5070))
points <- st_transform(st_as_sf(fires, wkt = "geometry", crs = 4326), 5070)
matches <- st_intersects(points, counties)
keep <- lengths(matches) == 1
print(table(lengths(matches)))
write.csv(fires[!keep, ], "Fire_outputs/unmatched_fire_points.csv", row.names = FALSE)
fires <- fires[keep, ]
fires$county <- counties$NAME[unlist(matches[keep])]
groups <- split(fires, list(fires$county, fires$year), drop = TRUE)
totals <- do.call(rbind, lapply(groups, function(x) {
  data.frame(county = x$county[1], year = x$year[1], fire_count = nrow(x),
             total_acres = sum(x$FIRE_SIZE), largest_fire_acres = max(x$FIRE_SIZE))
}))
history <- merge(subset(weather, year %in% 1992:2024), totals, by = c("county","year"), all.x = TRUE)
stopifnot(nrow(history) == 36 * 33)
history$vpd_anomaly <- history$annual_max - ave(history$annual_max, history$county)
write.csv(history, "Fire_outputs/county_fire_weather.csv", row.names = FALSE)
print(subset(history, is.na(fire_count), select = c(county, year))) #check before assigning zeros
rho <- function(x,y) {
  ok <- is.finite(x) & is.finite(y)
  if (sum(ok) < 3 || length(unique(x[ok])) < 2 || length(unique(y[ok])) < 2) return(NA_real_)
  cor(x[ok], y[ok], method = "spearman")
}
cors <- do.call(rbind, lapply(split(history, history$county), function(x) {
  data.frame(county = x$county[1], seasons_with_acres = sum(is.finite(x$total_acres)),
             peak_vs_acres = rho(x$vpd_anomaly,x$total_acres), episodes_vs_acres = rho(x$episodes,x$total_acres),
             peak_vs_fire_count = rho(x$vpd_anomaly,x$fire_count), peak_vs_largest_fire = rho(x$vpd_anomaly,x$largest_fire_acres))
}))
write.csv(cors, "Fire_outputs/within_county_correlations.csv", row.names = FALSE)
ex <- subset(history, county %in% c("Lane","Jackson","Deschutes") & is.finite(total_acres))
labels <- do.call(rbind,lapply(split(ex,ex$county),function(x) x[which.max(x$total_acres), ]))
p <- ggplot(ex,aes(vpd_anomaly,log10(1 + total_acres))) + geom_vline(xintercept=0,linetype="dashed") +
  geom_point(color="firebrick") + geom_text(data=labels,aes(label=year),vjust=-0.7) + facet_wrap(~county) +
  labs(x="Annual peak VPD anomaly (kPa)",y="Reported fire acreage, log10(1 + acres)") + theme_minimal()
ggsave("Fire_outputs/fire_weather_by_county.png",p,width=10,height=4)
