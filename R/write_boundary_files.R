# Serialize the map boundary geometry — the object load_boundaries() returns —
# to GeoJSON in data/boundaries/, so the boundary layer is fetched at runtime
# instead of being pasted into every map page. Needs a network: the disputed-areas
# layer comes from Natural Earth.
#
# Run: Rscript R/write_boundary_files.R
source("R/helpers.R")
library(sf)

dir.create("data/boundaries", showWarnings = FALSE)
b <- load_boundaries()

st_write(b$china, "data/boundaries/china-clipped.geojson",
         driver = "GeoJSON", quiet = TRUE, delete_dsn = TRUE,
         options = c("COORD_PRECISION=17"))

cat("china-clipped:", format(file.size("data/boundaries/china-clipped.geojson"), big.mark = ","), "bytes\n")
