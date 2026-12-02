## Oregon gridMET: county VPD, GEV, GPD and sensitivity checks
## Usage examples are in the handoff message. This script does not download or overwrite input data.

## 0. WORKING DIRECTORY AND OPTIONS
setwd("/nas/longleaf/home/achakaro/OregonProj/")
county_file <- "cb_2018_us_county_500k/cb_2018_us_county_500k.shp" #county shapefile inside OregonProj

options_list <- list(stage = "audit", start = "1979", end = "2024",
                     source = "netcdf", counties = "", bootstrap = "199",
                     threshold = "0.97")
args <- commandArgs(trailingOnly = TRUE)
if (length(args) %% 2 != 0) stop("Use --option value pairs, e.g. --stage audit.")
for (i in seq_along(args)[seq_along(args) %% 2 == 1]) {
  key <- sub("^--", "", args[i])
  if (!startsWith(args[i], "--") || !key %in% names(options_list)) stop("Unknown option: ", args[i])
  options_list[[key]] <- args[i + 1]
}
stage <- match.arg(options_list$stage, c("setup", "audit", "prepare", "fit", "all"))
input_source <- match.arg(options_list$source, c("netcdf", "csv"))
start <- as.integer(options_list$start)
end <- as.integer(options_list$end)
B <- as.integer(options_list$bootstrap)
primary_p <- as.numeric(options_list$threshold)
stopifnot(!anyNA(c(start, end, B, primary_p)), start <= end, B >= 0,
          primary_p %in% c(0.95, 0.97, 0.98))
years <- seq.int(start, end)
## Package setup is separate from data preparation and reuses the job's R module.
r_lib <- file.path(".R-library", R.version$platform, as.character(getRversion()))
if (stage == "setup") dir.create(r_lib, recursive = TRUE, showWarnings = FALSE)
if (dir.exists(r_lib)) .libPaths(c(r_lib, .libPaths()))
nc_paths <- paste0("OR_Weather/vpd_", years, ".nc")
csv_paths <- Sys.glob("OR_Weather/41_*/vpd.csv")
county_name <- function(path) sub("^41_", "", basename(dirname(path)))
output <- file.path("VPD_outputs", paste(input_source, start, end, sep = "_"))
series_path <- file.path(output, "county_daily_vpd.csv")
season_dates <- function(year) seq(as.Date(paste0(year, "-05-01")),
                                   as.Date(paste0(year, "-10-31")), by = "day")
expected_dates <- season_dates(start)
for (year in years[-1]) expected_dates <- c(expected_dates, season_dates(year))

package_errors <- function(packages) {
  vapply(stats::setNames(packages, packages), function(p) {
    tryCatch({
      loadNamespace(p)
      ""
    }, error = function(e) conditionMessage(e))
  }, character(1))
}
need <- function(packages) {
  issues <- package_errors(packages)
  issues <- issues[nzchar(issues)]
  if (length(issues)) {
    stop("R packages did not load:\n", paste(names(issues), issues, sep = ": ", collapse = "\n"),
         "\nRun sbatch OregonVPD.bash --stage setup with the same R module.", call. = FALSE)
  }
}
if (stage == "setup") {
  packages <- c("sf", "ncdf4", "extRemes", "ggplot2")
  if (!dir.exists(r_lib) || file.access(r_lib, 2) != 0) stop("Cannot write to ", r_lib)
  cat(R.version.string, "\nPackage library:", r_lib, "\n")
  issues <- package_errors(packages)
  install <- names(issues)[nzchar(issues)]
  if (length(install)) {
    cat("Installing:", paste(install, collapse = ", "), "\n")
    repo <- Sys.getenv("OREGON_R_REPO", unset = "https://cloud.r-project.org")
    install.packages(install, lib = normalizePath(r_lib), repos = repo, Ncpus = 1L, type = "source")
  }
  need(packages)
  cat("Package check passed: sf, ncdf4, extRemes, ggplot2\n")
  quit(save = "no")
}
write_table <- function(x, file) write.csv(x, file.path(output, file), row.names = FALSE)

read_legacy <- function(path) {
  x <- read.csv(path, check.names = FALSE)
  if (!"vpd" %in% names(x)) stop("No vpd column in ", path)
  date <- as.Date(as.character(x[[1]]), format = "%Y-%m-%d")
  if (anyNA(date) || anyDuplicated(date)) stop("Invalid or duplicate dates in ", path)
  vpd <- suppressWarnings(as.numeric(x$vpd))
  vpd[!is.finite(vpd) | vpd < 0 | vpd == 32767] <- NA_real_
  data.frame(date, vpd)
}

if (stage == "audit") {
  cat("County CSVs:", length(csv_paths), "\n")
  cat("NetCDF present:", sum(file.exists(nc_paths)), "out of", length(years), "\n")
  cat("Missing VPD NetCDF years:", paste(years[!file.exists(nc_paths)], collapse = " "), "\n")
  for (path in csv_paths) {
    x <- read_legacy(path)
    valid <- x$date[is.finite(x$vpd)]
    cat(county_name(path), if (length(valid)) format(min(valid)) else "NA",
        if (length(valid)) format(max(valid)) else "NA",
        sum(!expected_dates %in% valid), "missing May-Oct days\n")
  }
  shape_sample <- Sys.glob("OR_Shape/41_*/41_*.shp")
  if (length(shape_sample) && requireNamespace("sf", quietly = TRUE)) {
    sample <- sf::st_read(shape_sample[1], quiet = TRUE)
    cat("OR_Shape example:", basename(shape_sample[1]),
        paste(unique(sf::st_geometry_type(sample)), collapse = ", "), "\n")
  }
  quit(save = "no")
}
dir.create(output, recursive = TRUE, showWarnings = FALSE)

## A1. PREPARE MAY-OCT DAILY VPD
read_counties <- function() {
  need("sf")

  path <- county_file #use the county shapefile path set at the top
  if (nzchar(options_list$counties)) {
    path <- path.expand(options_list$counties) #use --counties if provided
  }
  if (!file.exists(path)) stop("County shapefile not found: ", path)

  counties <- sf::st_read(path, quiet = TRUE)
  if (!all(c("STATEFP", "NAME") %in% names(counties))) {
    stop("County shapefile must have STATEFP and NAME columns.")
  }

  counties <- counties[as.character(counties$STATEFP) == "41", "NAME", drop = FALSE] #keep Oregon
  names(counties)[names(counties) == "NAME"] <- "county"

  if (nrow(counties) != 36L || anyDuplicated(counties$county) ||
      anyNA(counties$county) || is.na(sf::st_crs(counties)) ||
      any(!sf::st_geometry_type(counties) %in% c("POLYGON", "MULTIPOLYGON"))) {
    stop("Expected 36 uniquely named Oregon county polygons with a CRS.")
  }

  counties <- sf::st_make_valid(sf::st_transform(counties, 5070)) #equal-area projection for weighting
  counties[order(counties$county), ]
}

vpd_header <- function(nc) {
  vars <- names(nc$var)
  keys <- intersect(c("mean_vapor_pressure_deficit", "vpd"), vars)
  if (!length(keys)) stop("No supported VPD variable. Found: ", paste(vars, collapse = ", "))
  key <- keys[1]
  dim_names <- vapply(nc$var[[key]]$dim, function(d) d$name, character(1))
  time <- setdiff(dim_names, c("lon", "lat"))
  if (length(dim_names) != 3 || length(time) != 1) stop("Expected lon, lat and one time dimension.")
  u <- tolower(trimws(ncdf4::ncatt_get(nc, key, "units")$value))
  unit_factors <- c(kpa = 1, hpa = 0.1, pa = 0.001)
  if (!u %in% names(unit_factors)) stop("Unrecognized VPD units: ", u)
  list(key = key, dims = dim_names, time = time, to_kpa = unname(unit_factors[u]),
       lon = nc$dim$lon$vals, lat = nc$dim$lat$vals)
}

nc_dates <- function(nc, time) {
  d <- nc$dim[[time]]
  cal <- ncdf4::ncatt_get(nc, time, "calendar")
  if (cal$hasatt && !cal$value %in% c("standard", "gregorian", "proleptic_gregorian")) {
    stop("Unsupported NetCDF calendar: ", cal$value)
  }
  parts <- strsplit(d$units, " since ", fixed = TRUE)[[1]]
  factors <- c(days = 86400, hours = 3600, seconds = 1)
  if (length(parts) != 2 || !parts[1] %in% names(factors)) stop("Unsupported time units: ", d$units)
  # NetCDF epochs may be dates alone or UTC timestamps.
  origin <- as.POSIXct(sub("T", " ", parts[2], fixed = TRUE), tz = "UTC")
  if (is.na(origin)) stop("Could not parse time origin: ", d$units)
  dates <- as.Date(origin + d$vals * factors[parts[1]], tz = "UTC")
  if (anyNA(dates) || anyDuplicated(dates)) stop("Invalid or duplicate dates in the NetCDF file.")
  dates
}

build_weights <- function(header, counties) {
  dx <- abs(diff(header$lon))
  dy <- abs(diff(header$lat))
  if (!length(dx) || !length(dy) || any(dx <= 0) || any(dy <= 0) ||
      diff(range(dx)) > 1e-4 || diff(range(dy)) > 1e-4) stop("Expected a regular lon/lat grid.")
  hx <- median(dx) / 2
  hy <- median(dy) / 2
  bbox <- sf::st_bbox(sf::st_transform(counties, 4326))
  ix <- which(header$lon + hx >= bbox["xmin"] & header$lon - hx <= bbox["xmax"])
  iy <- which(header$lat + hy >= bbox["ymin"] & header$lat - hy <= bbox["ymax"])
  if (!length(ix) || !length(iy)) stop("The NetCDF grid does not overlap Oregon.")
  cells <- expand.grid(lon = header$lon[ix], lat = header$lat[iy])
  rectangles <- lapply(seq_len(nrow(cells)), function(i) {
    x <- cells$lon[i]
    y <- cells$lat[i]
    sf::st_polygon(list(cbind(x + c(-hx, hx, hx, -hx, -hx),
                              y + c(-hy, -hy, hy, hy, -hy))))
  })
  grid <- sf::st_sf(cell = seq_len(nrow(cells)), geometry = sf::st_sfc(rectangles, crs = 4326))
  # EPSG:5070 is equal-area; multiply by actual area of the county-cell intersection.
  overlap <- suppressWarnings(sf::st_intersection(sf::st_transform(grid, 5070), counties))
  area <- as.numeric(sf::st_area(overlap))
  w <- matrix(0, nrow(cells), nrow(counties), dimnames = list(NULL, counties$county))
  w[cbind(overlap$cell, match(overlap$county, counties$county))] <- area
  if (any(colSums(w) < 0.99 * as.numeric(sf::st_area(counties)))) {
    stop("The grid extent or cell intersections do not cover at least 99% of each county.")
  }
  list(ix = ix, iy = iy, w = w, lon = header$lon, lat = header$lat)
}

aggregate_year <- function(path, year, grid) {
  nc <- ncdf4::nc_open(path)
  on.exit(ncdf4::nc_close(nc))
  h <- vpd_header(nc)
  if (!identical(h$lon, grid$lon) || !identical(h$lat, grid$lat)) stop("Grid changed: ", path)
  dates <- season_dates(year)
  t <- match(dates, nc_dates(nc, h$time))
  kt <- t[!is.na(t)]
  if (!length(kt)) stop("No dates in May-Oct for ", year)
  dim_order <- match(h$dims, c("lon", "lat", h$time))
  start_at <- c(min(grid$ix), min(grid$iy), min(kt))
  count <- c(length(grid$ix), length(grid$iy), max(kt) - min(kt) + 1L)
  a <- ncdf4::ncvar_get(nc, h$key, start = start_at[dim_order], count = count[dim_order],
                        collapse_degen = FALSE)
  a <- aperm(a, match(c("lon", "lat", h$time), h$dims))
  v <- matrix(a, nrow = nrow(grid$w))[, t - min(kt) + 1L, drop = FALSE] * h$to_kpa
  valid <- is.finite(v) & v >= 0
  v[!valid] <- 0
  valid_area <- crossprod(grid$w, 1 * valid)
  coverage <- valid_area / colSums(grid$w)
  avg <- crossprod(grid$w, v) / valid_area
  avg[coverage < 0.95] <- NA_real_ # reject days with less than 95% valid area
  data.frame(county = rep(colnames(grid$w), times = length(dates)),
             date = rep(dates, each = ncol(grid$w)), year = year,
             vpd = as.vector(avg), valid_area_fraction = as.vector(coverage))
}

if (stage %in% c("prepare", "all")) {
  if (input_source == "csv") {
    if (!length(csv_paths)) stop("No OR_Weather/41_*/vpd.csv files found.")
    message("CSV pilot only: equal-weighted legacy inputs; verify their units before interpreting.")
    pieces <- lapply(csv_paths, function(p) {
      x <- read_legacy(p)
      data.frame(county = county_name(p), date = expected_dates,
                 year = as.integer(format(expected_dates, "%Y")),
                 vpd = x$vpd[match(expected_dates, x$date)], valid_area_fraction = NA_real_)
    })
  } else {
    need(c("sf", "ncdf4"))
    if (any(!file.exists(nc_paths))) stop("Missing VPD NetCDF years: ",
                                        paste(years[!file.exists(nc_paths)], collapse = " "))
    counties <- read_counties()
    nc <- ncdf4::nc_open(nc_paths[1])
    header <- tryCatch(vpd_header(nc), finally = ncdf4::nc_close(nc))
    grid <- build_weights(header, counties)
    pieces <- lapply(seq_along(years), function(i) {
      cat("Aggregating", years[i], "\n")
      aggregate_year(nc_paths[i], years[i], grid)
    })
  }
  daily_qc <- do.call(rbind, pieces)
  daily <- daily_qc[, c("county", "date", "year", "vpd")]
  write_table(daily_qc, "county_daily_qc.csv")
  write_table(daily, "county_daily_vpd.csv")
  cat("Saved", nrow(daily), "county-days in", output, "\n")
  if (stage == "prepare") quit(save = "no")
}

## A2. BLOCK MAXIMA AND THE GEV
need(c("extRemes", "ggplot2"))
if (!file.exists(series_path)) stop("Run --stage prepare first. Expected ", series_path)
daily <- read.csv(series_path)
daily$date <- as.Date(daily$date)
periods <- c(10, 25, 50)
probs <- c(0.95, 0.97, 0.98)
examples <- c("Baker", "Lincoln", "Jackson")
if (anyNA(daily$date) || anyDuplicated(daily[c("county", "date")])) stop("Invalid or duplicate county dates.")

fit_extreme <- function(x, type) {
  if (length(x) < 20 || length(unique(x)) < 3L) return(NULL)
  fit <- tryCatch(
    suppressWarnings(if (type == "GEV") extRemes::fevd(x, type = "GEV", method = "MLE")
                     else extRemes::fevd(x, threshold = 0, type = "GP", method = "MLE")),
    error = function(e) NULL
  )
  p <- fit$results$par
  fields <- if (type == "GEV") c("location", "scale", "shape") else c("scale", "shape")
  if (is.null(fit) || !isTRUE(fit$results$convergence == 0) ||
      any(!is.finite(p[fields])) || !is.finite(fit$results$value) || p[["scale"]] <= 0) return(NULL)
  centered <- if (type == "GEV") x - p[["location"]] else x
  if (any(1 + p[["shape"]] * centered / p[["scale"]] <= 0)) return(NULL)
  fit
}
gev_levels <- function(fit, T) {
  if (is.null(fit)) return(rep(NA_real_, length(T)))
  as.numeric(extRemes::return.level(fit, return.period = T))
}

## A3. PEAKS OVER THRESHOLD AND THE GPD
episode_peaks <- function(vpd, u, gap) {
  # Called on one complete fire season: never join episodes across years.
  hits <- which(vpd > u)
  if (!length(hits)) return(numeric())
  episode <- cumsum(c(TRUE, diff(hits) - 1 >= gap))
  as.numeric(tapply(vpd[hits], episode, max))
}
gpd_q <- function(p, fit) {
  if (is.null(fit)) return(rep(NA_real_, length(p)))
  pars <- fit$results$par
  a <- -log1p(-p)
  xi <- pars[["shape"]]
  if (abs(xi) < 1e-8) pars[["scale"]] * a else pars[["scale"]] * expm1(xi * a) / xi
}
gpd_levels <- function(fit, T, u, rate) {
  # Poisson episodes: choose the peak probability so annual P(max > level) is 1/T.
  result <- rep(NA_real_, length(T))
  if (is.null(fit) || rate <= 0) return(result)
  p <- 1 + log1p(-1/T) / rate
  valid <- p >= 0 & p < 1
  result[valid] <- u + gpd_q(p[valid], fit)
  result
}

bootstrap_ci <- function(x) {
  ok <- is.finite(x)
  if (sum(ok) < max(20L, ceiling(0.8 * B))) return(c(NA_real_, NA_real_))
  as.numeric(quantile(x[ok], c(0.025, 0.975)))
}
example_plot <- function(gev, gp, maxima, peaks, u, rate, county) {
  file <- file.path(output, paste0("diagnostics_", county, ".pdf"))
  pdf(file, width = 11, height = 3.8)
  on.exit(dev.off())
  par(mfrow = c(1, 3), mar = c(4.3, 4.4, 2.5, 0.8))
  if (!is.null(gev)) {
    pp <- ppoints(length(maxima))
    plot(gev_levels(gev, 1/(1-pp)), sort(maxima), main = "GEV Q-Q",
         xlab = "Model quantiles (kPa)", ylab = "Annual maxima (kPa)")
    abline(0, 1, col = "tomato")
  } else plot.new()
  if (!is.null(gp)) {
    plot(u + gpd_q(ppoints(length(peaks)), gp), sort(peaks), main = "GPD Q-Q",
         xlab = "Model quantiles (kPa)", ylab = "Episode peaks (kPa)")
    abline(0, 1, col = "tomato")
  } else plot.new()
  T <- exp(seq(log(2), log(50), length.out = 90))
  g <- gev_levels(gev, T)
  p <- gpd_levels(gp, T, u, rate)
  if (any(is.finite(c(g, p)))) {
    plot(T, g, type = "l", log = "x", ylim = range(c(g, p), finite = TRUE),
         xlab = "Return period (years)", ylab = "VPD (kPa)", main = county, col = "steelblue")
    lines(T, p, col = "tomato")
    o <- sort(maxima)
    points(1/(1-ppoints(length(o))), o, pch = 16, cex = .45)
    legend("topleft", c("GEV", "GPD", "Annual maxima"),
           col = c("steelblue", "tomato", "black"), lty = c(1, 1, NA),
           pch = c(NA, NA, 16), bty = "n", cex = .75)
  } else plot.new()
}

fit_county <- function(x, county) {
  x <- x[order(x$date), ]
  seasons <- split(x, x$year)
  complete <- vapply(seasons, function(s) {
    expected <- season_dates(s$year[1])
    nrow(s) == length(expected) &&
      all(s$date == expected) &&
      all(is.finite(s$vpd))
  }, logical(1))
  years_qc <- data.frame(county = county, year = as.integer(names(seasons)),
                         valid_days = vapply(seasons, function(s) sum(is.finite(s$vpd)), integer(1)),
                         complete = complete)
  seasons <- lapply(seasons[complete], function(s) s$vpd)
  n <- length(seasons)
  cat(county, ":", n, "complete seasons\n")
  maxima <- vapply(seasons, max, numeric(1))
  gev <- fit_extreme(maxima, "GEV")
  g <- gev_levels(gev, periods)
  tail_results <- list()
  point <- rep(NA_real_, length(periods))
  if (n > 0) {
    pool <- unlist(seasons, use.names = FALSE)
    for (prob in probs) {
      u <- as.numeric(quantile(pool, prob))
      for (gap in c(3, 5)) {
        peak_sets <- lapply(seasons, episode_peaks, u = u, gap = gap)
        peaks <- unlist(peak_sets, use.names = FALSE)
        rate <- length(peaks) / n
        gp <- fit_extreme(peaks - u, "GP")
        rl <- gpd_levels(gp, periods, u, rate)
        tail_results[[length(tail_results) + 1L]] <- data.frame(
          county, prob, gap, threshold_kpa = u, episodes = length(peaks), episodes_per_year = rate,
          shape = if (is.null(gp)) NA_real_ else gp$results$par[["shape"]],
          scale_kpa = if (is.null(gp)) NA_real_ else gp$results$par[["scale"]],
          converged = !is.null(gp), period = periods, gpd_kpa = rl)
        # A reproducible primary comparison; review the 95/97/98% sensitivity before reporting.
        if (prob == primary_p && gap == 3) {
          main_peaks <- peak_sets
          main_gp <- gp
          main_u <- u
          main_rate <- rate
          point <- rl
        }
      }
    }
  }

  # Same sampled seasons for GEV and GPD, with each replicate's episode rate.
  # CIs are conditional on the chosen full-record GPD threshold.
  draws <- matrix(NA_real_, nrow = length(periods) * 2L, ncol = B)
  if (n >= 20 && B > 0) {
    for (b in seq_len(B)) {
      i <- sample.int(n, n, replace = TRUE)
      p <- unlist(main_peaks[i], use.names = FALSE)
      draw_gev <- gev_levels(fit_extreme(maxima[i], "GEV"), periods)
      draw_gpd <- gpd_levels(fit_extreme(p - main_u, "GP"), periods, main_u, length(p) / n)
      draws[, b] <- c(draw_gev, draw_gpd)
    }
  }
  gi <- seq_along(periods)
  pi <- gi + length(periods)
  ci_g <- t(vapply(gi, function(i) bootstrap_ci(draws[i, ]), numeric(2)))
  ci_p <- t(vapply(pi, function(i) bootstrap_ci(draws[i, ]), numeric(2)))
  ci_d <- t(vapply(gi, function(i) bootstrap_ci(draws[pi[i], ] - draws[i, ]), numeric(2)))
  estimates <- data.frame(
    county, complete_years = n, period = periods, gev_kpa = g,
    gev_lwr = ci_g[, 1], gev_upr = ci_g[, 2], gpd_kpa = point,
    gpd_lwr = ci_p[, 1], gpd_upr = ci_p[, 2], difference_kpa = point - g,
    difference_pct = ifelse(is.finite(g) & g > 0, 100 * (point - g) / g, NA_real_),
    difference_lwr = ci_d[, 1], difference_upr = ci_d[, 2],
    gev_shape = if (is.null(gev)) NA_real_ else gev$results$par[["shape"]],
    gev_boot_ok = rowSums(is.finite(draws[gi, , drop = FALSE])),
    gpd_boot_ok = rowSums(is.finite(draws[pi, , drop = FALSE])),
    gev_converged = !is.null(gev), gpd_converged = n > 0 && !is.null(main_gp),
    beyond_record = periods > n)
  estimates$flag <- ifelse(!is.finite(g) | !is.finite(point), "fit unavailable",
    ifelse(!is.finite(ci_g[, 1]) | !is.finite(ci_p[, 1]), "CI unavailable",
    ifelse((ci_g[, 2] - ci_g[, 1]) > 0.5 * g | (ci_p[, 2] - ci_p[, 1]) > 0.5 * point,
           "wide CI", "ok")))

  ## A4. EARLY VS LATE; FIX THE FULL-PERIOD THRESHOLD IN BOTH PERIODS
  season_summary <- NULL
  if (n > 0) {
    y <- as.integer(names(seasons))
    season_summary <- data.frame(county, year = y, annual_max = unname(maxima),
                                 episodes = lengths(main_peaks), threshold_kpa = main_u,
                                 period = ifelse(y <= 2001, "1979-2001", "2002-2024"))
    if (county %in% examples) example_plot(gev, main_gp, maxima, unlist(main_peaks),
                                           main_u, main_rate, county)
  }
  list(estimates = estimates, thresholds = do.call(rbind, tail_results),
       seasons = season_summary, qc = years_qc)
}

set.seed(546)
by_county <- split(daily, daily$county)
results <- lapply(names(by_county), function(county) fit_county(by_county[[county]], county))
combine <- function(field) do.call(rbind, lapply(results, "[[", field))
estimates <- combine("estimates")
estimates$gev_rank <- NA_real_
estimates$gpd_rank <- NA_real_
for (T in periods) {
  i <- estimates$period == T
  estimates$gev_rank[i] <- rank(-estimates$gev_kpa[i], na.last = "keep")
  estimates$gpd_rank[i] <- rank(-estimates$gpd_kpa[i], na.last = "keep")
}
estimates$rank_change <- estimates$gpd_rank - estimates$gev_rank
thresholds <- combine("thresholds")
seasons <- combine("seasons")
write_table(estimates, "return_levels.csv")
write_table(combine("qc"), "season_coverage.csv")
if (is.null(seasons)) stop("No complete May-Oct seasons. See season_coverage.csv.")
write_table(thresholds, "threshold_and_gap_sensitivity.csv")
write_table(seasons, "annual_maxima_and_episodes.csv")

compare_periods <- function(s) {
  early <- s[s$year <= 2001, ]
  late <- s[s$year >= 2002, ]
  data.frame(county = s$county[1], early_n = nrow(early), late_n = nrow(late),
             early_median_max = median(early$annual_max), late_median_max = median(late$annual_max),
             early_mean_episodes = mean(early$episodes), late_mean_episodes = mean(late$episodes))
}
change <- do.call(rbind, lapply(split(seasons, seasons$county), compare_periods))
change$max_change_kpa <- change$late_median_max - change$early_median_max
change$episode_rate_change <- change$late_mean_episodes - change$early_mean_episodes
write_table(change, "early_late_change.csv")

## FIGURES
library(ggplot2)
example_daily <- daily[daily$county %in% examples, ]
if (nrow(example_daily)) {
  # Use points for annual maxima; do not connect across the excluded winter months.
  annual <- example_daily[ave(example_daily$vpd, example_daily$county, example_daily$year,
    FUN = function(v) if (anyNA(v)) rep(NA_real_, length(v)) else rep(max(v), length(v))) ==
      example_daily$vpd & is.finite(example_daily$vpd), ]
  annual <- annual[complete.cases(annual) & !duplicated(annual[c("county", "year")]), ]
  series_plot <- ggplot(example_daily, aes(date, vpd)) +
    geom_line(aes(group = year), colour = "grey55", linewidth = 0.2, na.rm = TRUE) +
    geom_point(data = annual, colour = "tomato", size = 1.2) +
    facet_wrap(~county, ncol = 1) + labs(x = NULL, y = "Daily county VPD (kPa)",
    title = "May-October VPD and annual maxima") + theme_minimal()
  ggsave(file.path(output, "example_vpd_series.png"), series_plot, width = 11, height = 6)

  s <- subset(thresholds, county %in% examples & period == 25)
  if (nrow(s)) {
    p <- ggplot(s, aes(prob, gpd_kpa, colour = factor(gap), group = gap)) +
      geom_line(na.rm = TRUE) + geom_point(na.rm = TRUE) + facet_wrap(~county) +
      labs(x = "Threshold quantile", y = "GPD 25-year VPD (kPa)", colour = "Dry-day gap") +
      theme_minimal()
    ggsave(file.path(output, "threshold_sensitivity.png"), p, width = 9, height = 4)
  }
}

counties <- tryCatch(read_counties(), error = function(e) {
  message("Maps skipped: ", conditionMessage(e))
  NULL
})
if (!is.null(counties)) {
  map_metric <- function(x, column, name, label, signed = FALSE) {
    counties$value <- x[[column]][match(counties$county, x$county)]
    if (!any(is.finite(counties$value))) return(invisible(NULL))
    p <- ggplot(counties) + geom_sf(aes(fill = value), colour = "white", linewidth = 0.2) +
      labs(title = label, fill = if (column == "episode_rate_change") "Episodes/year" else "kPa") +
      theme_void()
    p <- p + if (signed) scale_fill_gradient2(low = "steelblue", mid = "white", high = "firebrick") else
      scale_fill_viridis_c()
    ggsave(file.path(output, name), p, width = 8, height = 5.5)
  }
  keep_seasons <- merge(daily, seasons[c("county", "year")], by = c("county", "year"))
  mean_vpd <- aggregate(vpd ~ county, keep_seasons, mean)
  rl25 <- subset(estimates, period == 25)
  rl25$gev_ci_width <- rl25$gev_upr - rl25$gev_lwr
  rl25$gpd_ci_width <- rl25$gpd_upr - rl25$gpd_lwr
  map_metric(mean_vpd, "vpd", "map_mean_vpd.png", "Mean May-October VPD")
  map_metric(rl25, "gev_kpa", "map_gev25.png", "GEV 25-year VPD")
  map_metric(rl25, "gpd_kpa", "map_gpd25.png", "GPD 25-year VPD")
  map_metric(rl25, "gev_ci_width", "map_gev25_ci_width.png", "GEV 25-year VPD: 95% interval width")
  map_metric(rl25, "gpd_ci_width", "map_gpd25_ci_width.png", "GPD 25-year VPD: 95% interval width")
  map_metric(rl25, "difference_kpa", "map_gpd_minus_gev25.png", "25-year VPD: GPD minus GEV", TRUE)
  map_metric(change, "max_change_kpa", "map_change_maxima.png", "Change in median annual maxima", TRUE)
  map_metric(change, "episode_rate_change", "map_change_episodes.png", "Change in mean annual episode counts", TRUE)
}
cat("Finished. Results:", output, "\n")
