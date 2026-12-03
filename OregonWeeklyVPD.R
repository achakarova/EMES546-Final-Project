setwd("/nas/longleaf/home/achakaro/OregonProj/")
library(extRemes)
library(ggplot2)
folder <- "VPD_outputs/netcdf_1991_2024"
daily <- read.csv(file.path(folder,"county_daily_vpd.csv"))
daily$date <- as.Date(daily$date)
daily <- daily[order(daily$county,daily$date), ]
seasons <- split(daily,list(daily$county,daily$year),drop=TRUE)
annual <- do.call(rbind,lapply(seasons,function(x) {
  stopifnot(nrow(x)==184, all(diff(x$date)==1), all(is.finite(x$vpd)))
  week <- stats::filter(x$vpd,rep(1/7,7),sides=1) #no windows cross seasons
  data.frame(county=x$county[1],year=x$year[1],weekly_max=max(week,na.rm=TRUE))
}))
weekly_level <- function(x) {
  fit <- tryCatch(fevd(x,type="GEV",method="MLE"),error=function(e) NULL)
  if (is.null(fit) || !isTRUE(fit$results$convergence==0)) return(NA_real_)
  as.numeric(return.level(fit,return.period=25))
}
w <- aggregate(weekly_max ~ county,annual,weekly_level)
names(w)[2] <- "weekly_gev_kpa"
levels <- read.csv(file.path(folder,"return_levels.csv"))
result <- merge(subset(levels,period==25),w,by="county")
stopifnot(nrow(result)==36)
result$weekly_rank <- rank(-result$weekly_gev_kpa,na.last="keep")
result$places_up <- result$gev_rank-result$weekly_rank
result <- result[order(-abs(result$places_up)), ]
write.csv(annual,file.path(folder,"annual_7day_maxima.csv"),row.names=FALSE)
write.csv(result,file.path(folder,"county_peak_vs_sustained.csv"),row.names=FALSE)
print(result[,c("county","gev_rank","weekly_rank","places_up")],row.names=FALSE)
print(cor(result$gev_kpa,result$weekly_gev_kpa,method="spearman",use="complete.obs"))
movers <- head(subset(result,is.finite(places_up)),10)
p <- ggplot(movers,aes(places_up,reorder(county,places_up))) + geom_vline(xintercept=0,color="grey60") +
  geom_point(size=3,color="steelblue") + labs(title="Where does sustained dryness change county rankings?",
  x="Places gained: weekly versus daily 25-year GEV",y=NULL) + theme_minimal()
ggsave(file.path(folder,"weekly_rank_changes.png"),p,width=8,height=5)
