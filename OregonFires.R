# Export Oregon FPA FOD records, 7th edition (doi:10.2737/RDS-2013-0009.7).
# Run from OregonProj: sbatch OregonAnalysis.bash OregonFires.R
# Requires base R 4.0+ and python3 with its standard sqlite3 module. No sf/GDAL needed.
gpkg <- "FPA_FOD/Data/FPA_FOD_20260615.gpkg"
output <- "oregon_fire_data.csv"
if (!file.exists(gpkg)) stop("Missing ", gpkg, " under ", getwd())
python <- Sys.which("python3")
if (!nzchar(python)) stop("python3 is not available in this job.")

# Use the same read-only SQLite reader that successfully counted the Oregon records.
export_code <- r"---(
import csv
import sqlite3
import sys
from pathlib import Path
from tempfile import NamedTemporaryFile

source, output = map(Path, sys.argv[1:])
db = sqlite3.connect(source.resolve().as_uri() + "?mode=ro", uri=True)
where = " FROM Fires WHERE STATE = 'OR' AND FIRE_YEAR BETWEEN 1992 AND 2024"
expected = db.execute("SELECT COUNT(*)" + where).fetchone()[0]
geom = db.execute("SELECT column_name FROM gpkg_geometry_columns WHERE lower(table_name)='fires'").fetchone()[0]
fields = [row[1] for row in db.execute("PRAGMA table_info(Fires)") if row[1].lower() != geom.lower()]
columns = ", ".join('"' + name.replace('"', '""') + '"' for name in fields)
names = [name.upper() for name in fields]
lon, lat, year = [names.index(name) for name in ("LONGITUDE", "LATITUDE", "FIRE_YEAR")]

# Keep the previous CSV intact until the complete export has passed its checks.
years = set()
count = 0
temp = NamedTemporaryFile(mode="w", dir=output.parent, prefix=output.name + ".", suffix=".part",
                          encoding="utf-8", newline="", delete=False)
try:
    with temp:
        writer = csv.writer(temp)
        writer.writerow(fields + ["geometry"])
        for row in db.execute("SELECT " + columns + where):
            point = "POINT EMPTY" if row[lon] is None or row[lat] is None else f"POINT ({row[lon]} {row[lat]})"
            writer.writerow([*row, point])
            years.add(int(row[year]))
            count += 1
    if count != expected or years != set(range(1992, 2025)):
        raise ValueError("Count or year coverage check failed; output was not replaced.")
    Path(temp.name).replace(output)
finally:
    db.close()
    if Path(temp.name).exists():
        Path(temp.name).unlink()
print(f"Saved {count:,} Oregon fire records (1992-2024) to {output}")
)---"

helper <- tempfile(fileext = ".py")
writeLines(export_code, helper)
status <- system2(python, shQuote(c(helper, gpkg, output)))
unlink(helper)
if (status != 0) stop("Oregon fire export failed; see the error above.")
