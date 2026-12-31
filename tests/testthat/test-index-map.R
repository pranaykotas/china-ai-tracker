# Tests for the landing map: the one canvas that carries three layers at once.
#
# The combined map encodes exactly one thing, which layer a pin belongs to, and these
# tests hold it to that: no mark may be sized, no within-layer palette may leak into
# it, every pin must carry a popup that names its own layer and its own point, and no
# two pins may share a coordinate. The last of those is checked twice over: against
# the shipped data here, and against the rendered widget payload where the page is
# built, because a map can lose a pin between a correct frame and a drawn circle.
source(testthat::test_path("../../R/helpers.R"))

index_qmd <- readLines(testthat::test_path("../../index.qmd"))

seed_factories <- load_factories(testthat::test_path("../../data/factories.yml"))
seed_labs <- load_labs(testthat::test_path("../../data/labs.yml"))
seed_clusters <- energy_cluster_points(load_energy(testthat::test_path("../../data/energy.yml")))

# Every located point, rebuilt from the same loaders the page uses
located_pins <- function() {
  f <- seed_factories[!is.na(seed_factories$lat), ]
  l <- seed_labs[!is.na(seed_labs$lat), ]
  c_ <- seed_clusters[!is.na(seed_clusters$lat), ]
  rbind(
    data.frame(layer = "factories", id = f$id, name_en = f$name_en,
               lat = f$lat, lon = f$lon, stringsAsFactors = FALSE),
    data.frame(layer = "labs", id = l$id, name_en = l$name_en,
               lat = l$lat, lon = l$lon, stringsAsFactors = FALSE),
    data.frame(layer = "energy", id = paste0(c_$hub_id, ":", c_$name_en),
               name_en = c_$name_en, lat = c_$lat, lon = c_$lon,
               stringsAsFactors = FALSE)
  )
}

# What the page actually draws: located, minus whatever a collision withholds
landing_pins <- function() {
  pins <- located_pins()
  pins[!pins$id %in% cross_layer_collisions(pins)$hidden_id, ]
}

# ---- What a mark on this map may say ----

test_that("the three layers have their own colour and their own name", {
  expect_equal(sort(names(MAP_LAYER_COLORS)), c("energy", "factories", "labs"))
  expect_equal(sort(names(MAP_LAYER_LABELS)), c("energy", "factories", "labs"))
  expect_equal(length(unique(MAP_LAYER_COLORS)), 3)
  # No hue may carry two meanings across the four maps: a colour that means
  # "Operational" or "Independent Lab" on a layer map must not mean "AI factory" here
  within_layer <- unique(c(
    vapply(c("Operational", "Under Construction", "Approved", "Announced", "On Hold",
             "Cancelled", "Idle"), status_color, character(1)),
    vapply(c("State-Backed", "Private", "JV", "Foreign-Invested"), category_color,
           character(1)),
    vapply(c("Independent Lab", "Tech-Giant Programme", "Industry Incumbent",
             "Academic/Institute"), lab_category_color, character(1)),
    unname(HUB_COLORS)))
  expect_equal(intersect(unname(MAP_LAYER_COLORS), within_layer), character(0))
  expect_equal(map_layer_color("applications"), "#757575")
  expect_true(is.na(map_layer_label("accelerators")))
  expect_true(is.na(map_layer_label(NA_character_)))
})

test_that("a popup row names the layer its pin belongs to", {
  for (layer in names(MAP_LAYER_LABELS)) {
    row <- popup_layer_row(layer)
    expect_match(row, "Layer:")
    expect_match(row, map_layer_label(layer), fixed = TRUE)
  }
  # A layer with no geography would say so rather than print NA at the reader
  expect_match(popup_layer_row("policy"), "not recorded")
})

test_that("nothing on the landing map is sized", {
  # Size would otherwise mean claimed compute on 13 pins and nothing on the other 22
  marks <- grep("radius = ", index_qmd, value = TRUE)
  expect_equal(length(marks), 3)
  # Every mark takes the one landing radius from config/map-geometry.yml, which is
  # the radius the validator holds these coordinates to. A literal here could drift
  # from that file without any test noticing.
  expect_true(all(grepl('radius = map_radius_px("landing")', marks, fixed = TRUE)))
  expect_false(any(grepl("marker_radius", index_qmd, fixed = TRUE)))
  expect_equal(map_radius_px("landing"), LANDING_MARKER_RADIUS_PX)
})

test_that("each of the three popups says what its pin is and which layer it is on", {
  for (builder in c("factory_popup", "lab_popup", "cluster_popup")) {
    start <- grep(paste0("^", builder, " <- function"), index_qmd)
    expect_equal(length(start), 1, info = builder)
    body <- index_qmd[start:(start + 20)]
    expect_true(any(grepl("popup_layer_row", body, fixed = TRUE)), info = builder)
    expect_true(any(grepl("popup_point_row", body, fixed = TRUE)), info = builder)
    expect_true(any(grepl("popup_profile_row", body, fixed = TRUE)), info = builder)
  }
})

# ---- No pin may be drawn over another, whichever file it came from ----

test_that("the pixel geometry matches scripts/validate_data.py and Leaflet", {
  # Web Mercator at zoom 16: 40075016.686 / (256 * 65536) at the equator
  expect_equal(metres_per_pixel(0, 16), 2.38865, tolerance = 1e-4)
  expect_equal(metres_per_pixel(60, 16), metres_per_pixel(0, 16) / 2, tolerance = 1e-3)
  expect_equal(metres_per_pixel(0, 15), 2 * metres_per_pixel(0, 16))
  # Both circles are radius_px, so the centres must clear the sum of the two radii
  expect_equal(min_pin_separation_m(0, 7), 14 * metres_per_pixel(0))
  # The geometry the renderer uses is the geometry the file holds, not a literal
  cfg <- yaml::read_yaml(testthat::test_path("../../config/map-geometry.yml"))
  expect_equal(MAP_MAX_ZOOM, cfg$zoom$max)
  expect_equal(TILE_SIZE_PX, cfg$web_mercator$tile_size_px)
  expect_equal(EARTH_CIRCUMFERENCE_M, cfg$web_mercator$earth_circumference_m)
  expect_equal(map_radius_px("landing"), cfg$marker_radius_px$landing)
  expect_equal(map_radius_px("factories"),
               cfg$factory_marker_radius_px$base + cfg$factory_marker_radius_px$scale)
})

# ---- Both consumers read config/map-geometry.yml, and neither remembers it ----
#
# This replaces a test that grepped scripts/validate_data.py for the values written
# in R/helpers.R. That test could only prove the two copies matched; it could not
# stop them diverging, and it would have gone on passing against a stale expectation
# if both copies were changed and the expectation was not.
#
# The test below changes the file instead. It builds a scratch tree holding nothing
# but a tampered config and a copy of each consumer, runs each consumer there, and
# requires both to report the tampered geometry. A consumer that stopped reading the
# file — a literal 16 put back into either language — reports 16 and fails here.
test_that("changing config/map-geometry.yml changes what both consumers report", {
  root <- normalizePath(testthat::test_path("../.."))
  scratch <- tempfile("map-geometry-")
  for (d in c("config", "R", "scripts")) dir.create(file.path(scratch, d), recursive = TRUE)

  cfg <- yaml::read_yaml(file.path(root, "config", "map-geometry.yml"))
  cfg$zoom$max <- 14
  cfg$marker_radius_px$landing <- 9
  cfg$factory_marker_radius_px$base <- 5
  cfg$factory_marker_radius_px$scale <- 12
  tampered <- file.path(scratch, "config", "map-geometry.yml")
  yaml::write_yaml(cfg, tampered)
  # Confirm the tamper landed before believing anything the consumers report: a
  # tamper that silently failed to write would make a hardcoded consumer look right.
  back <- yaml::read_yaml(tampered)
  expect_equal(back$zoom$max, 14)
  expect_equal(back$marker_radius_px$landing, 9)
  expect_false(identical(back$factory_marker_radius_px$base,
                         MAP_GEOMETRY$factory_marker_radius_px$base))

  expect_true(file.copy(file.path(root, "R", "helpers.R"),
                        file.path(scratch, "R", "helpers.R")))
  expect_true(file.copy(file.path(root, "scripts", "validate_data.py"),
                        file.path(scratch, "scripts", "validate_data.py")))

  # The renderer: sourced from the scratch tree, it must find the scratch config
  probe_r <- file.path(scratch, "probe.R")
  writeLines(c(sprintf('source("%s")', file.path(scratch, "R", "helpers.R")),
               'cat(MAP_MAX_ZOOM, map_radius_px("landing"), map_radius_px("factories"))'),
             probe_r)
  r_said <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                     shQuote(probe_r), stdout = TRUE, stderr = FALSE))
  # yaml::write_yaml writes R numerics as 14.0, which Python reads as a float, so
  # the comparison is numeric rather than a string match on the printed form
  expect_equal(as.numeric(strsplit(trimws(tail(r_said, 1)), " +")[[1]]), c(14, 9, 17))

  # The validator: imported from the scratch tree, same config, same three numbers
  python <- file.path(root, ".venv", "bin", "python")
  if (!file.exists(python)) python <- unname(Sys.which("python3"))
  skip_if(python == "", "no Python interpreter to run the validator with")
  probe_py <- file.path(scratch, "probe.py")
  writeLines(c("import sys",
               sprintf('sys.path.insert(0, "%s")', file.path(scratch, "scripts")),
               "import validate_data as v",
               paste0('print(v.MAP_MAX_ZOOM, v.MARKER_RADIUS_PX["landing"], ',
                      'v.MARKER_RADIUS_PX["factories"])')),
             probe_py)
  py_said <- suppressWarnings(system2(python, shQuote(probe_py), stdout = TRUE,
                                      stderr = TRUE))
  expect_equal(as.numeric(strsplit(trimws(tail(py_said, 1)), " +")[[1]]), c(14, 9, 17))
})

test_that("neither consumer falls back to a default when the config is unusable", {
  root <- normalizePath(testthat::test_path("../.."))
  python <- file.path(root, ".venv", "bin", "python")
  if (!file.exists(python)) python <- unname(Sys.which("python3"))

  for (contents in list(NULL, "zoom:\n  max: 16\n", "{{not yaml")) {
    scratch <- tempfile("map-geometry-broken-")
    for (d in c("config", "R", "scripts")) dir.create(file.path(scratch, d), recursive = TRUE)
    file.copy(file.path(root, "R", "helpers.R"), file.path(scratch, "R", "helpers.R"))
    file.copy(file.path(root, "scripts", "validate_data.py"),
              file.path(scratch, "scripts", "validate_data.py"))
    target <- file.path(scratch, "config", "map-geometry.yml")
    if (!is.null(contents)) writeLines(contents, target)
    expect_equal(file.exists(target), !is.null(contents))

    probe_r <- file.path(scratch, "probe.R")
    writeLines(c(sprintf('source("%s")', file.path(scratch, "R", "helpers.R")),
                 "cat(MAP_MAX_ZOOM)"), probe_r)
    status <- suppressWarnings(system2(file.path(R.home("bin"), "Rscript"),
                                       shQuote(probe_r), stdout = FALSE, stderr = FALSE))
    expect_gt(status, 0)

    if (python != "") {
      probe_py <- file.path(scratch, "probe.py")
      writeLines(c("import sys",
                   sprintf('sys.path.insert(0, "%s")', file.path(scratch, "scripts")),
                   "import validate_data as v", "print(v.MAP_MAX_ZOOM)"), probe_py)
      status <- suppressWarnings(system2(python, shQuote(probe_py), stdout = FALSE,
                                         stderr = FALSE))
      expect_gt(status, 0)
    }
  }
})

test_that("two pins collide when the map cannot separate them, not when the numbers match", {
  # The pair exact equality passed: different in the seventh decimal place, 0.25 m
  # apart, and one dot at every zoom the map allows
  gap <- great_circle_m(26.4687897, 106.4830925, 26.46879, 106.48309)
  expect_equal(gap, 0.25, tolerance = 0.2)
  expect_lt(gap, min_pin_separation_m(26.4687897))
  expect_equal(min_pin_separation_m(26.4687897), 29.94, tolerance = 1e-3)
})

test_that("a collision keeps the enclosing layer's pin and withholds the one inside it", {
  pins <- data.frame(layer = c("factories", "energy", "labs"),
                     id = c("site", "hub:cluster", "lab"),
                     name_en = c("A site", "A cluster", "A lab"),
                     lat = c(26.3744, 26.37441, 39.98),
                     lon = c(106.1271, 106.1271, 116.3), stringsAsFactors = FALSE)
  hit <- cross_layer_collisions(pins)
  expect_equal(nrow(hit), 1)
  # A cluster contains the sites inside it, so the cluster keeps the pin
  expect_equal(hit$kept_layer, "energy")
  expect_equal(hit$hidden_id, "site")
  expect_lt(hit$gap_m, hit$needed_m)
  # Two pins of one layer too close together is that layer's own error, which the
  # validator refuses to let into the data; a softer report here would mislead
  same <- data.frame(layer = c("factories", "factories"), id = c("a", "b"),
                     name_en = c("A", "B"), lat = c(26.3744, 26.3744),
                     lon = c(106.1271, 106.1271), stringsAsFactors = FALSE)
  expect_equal(nrow(cross_layer_collisions(same)), 0)
  expect_equal(nrow(pin_collisions(same)), 1)
  expect_equal(nrow(cross_layer_collisions(pins[3, ])), 0)
  expect_equal(nrow(cross_layer_collisions(pins[0, ])), 0)
})

test_that("the shipped data has one known collision, and the map resolves it", {
  located <- located_pins()
  # Query: .venv/bin/python scripts/validate_data.py --offline | grep 'map points'
  expect_equal(nrow(located), 35)
  expect_equal(as.integer(table(located$layer)[c("factories", "labs", "energy")]),
               c(13L, 12L, 10L))
  hit <- cross_layer_collisions(located)
  expect_equal(nrow(hit), 1)
  expect_equal(hit$hidden_id, "guian-guizhou-hub-centre")
  expect_equal(hit$kept_name, "Gui'an data centre cluster")
  # The frame the page draws carries no pair the map cannot separate, within a layer
  # or across one. This is the predicate the caption's promise rests on.
  pins <- landing_pins()
  expect_equal(nrow(pins), 34)
  expect_equal(nrow(pin_collisions(pins)), 0)
  expect_gt(nearest_pin_pair(pins)$gap_m, nearest_pin_pair(pins)$needed_m)
})

test_that("the page checks its own clickability promise before publishing", {
  # A render must fail rather than publish a map carrying a pin nobody can reach
  expect_true(any(grepl("stopifnot(nrow(pin_collisions(all_pins)) == 0)", index_qmd,
                        fixed = TRUE)))
})

test_that("no hub node carries a point of its own", {
  # A hub node is a designation over whole provinces: the landing map draws the
  # clusters inside it, and says so above the map
  energy <- load_energy(testthat::test_path("../../data/energy.yml"))
  expect_false("lat" %in% names(energy))
  expect_false("lon" %in% names(energy))
})

# ---- The rendered payload, where the pins actually become circles ----

test_that("every pin in the rendered landing map can be clicked", {
  site <- testthat::test_path("../../_site/index.html")
  skip_if_not(file.exists(site), "the site has not been rendered in this checkout")
  skip_if_not_installed("jsonlite")
  html <- paste(readLines(site, warn = FALSE), collapse = "\n")
  json <- regmatches(html, regexpr(
    '<script type="application/json" data-for="htmlwidget-[^"]+">.*?</script>',
    html, perl = TRUE))
  expect_equal(length(json), 1)
  widget <- jsonlite::fromJSON(sub("</script>$", "",
                                   sub('^<script[^>]*>', "", json)),
                               simplifyVector = FALSE)
  # A ceiling of 10 is about 130 m to the pixel, at which two correct coordinates
  # 300 m apart render as one dot: it was the second cause of the factories defect
  expect_equal(widget$x$options$maxZoom, 16)

  marks <- Filter(function(call) call$method == "addCircleMarkers", widget$x$calls)
  expect_equal(length(marks), 3)
  lat <- unlist(lapply(marks, function(m) m$args[[1]]))
  lon <- unlist(lapply(marks, function(m) m$args[[2]]))
  expect_equal(length(lat), 34)
  # Drawn exactly where the data records them: no pin is nudged to clear another
  expect_equal(sort(paste(lat, lon)), sort(with(landing_pins(), paste(lat, lon))))
  expect_equal(anyDuplicated(paste(lat, lon)), 0L)

  popups <- unlist(lapply(marks, function(m) {
    Find(function(a) is.list(a) && length(a) > 0 && is.character(a[[1]]) &&
           grepl("facility-popup", a[[1]], fixed = TRUE), m$args)
  }))
  expect_equal(length(popups), 34)
  expect_true(all(grepl("Layer:", popups, fixed = TRUE)))
  expect_true(all(grepl("Map point:", popups, fixed = TRUE)))
  # Each layer's pins name their own layer, so a reader can match pin to legend
  layers <- sub('.*Layer:</span> ([^<]+)<.*', "\\1", popups)
  expect_equal(sort(as.integer(table(trimws(layers)))), sort(c(10L, 12L, 12L)))
  # The withheld pin is genuinely absent from the payload, not merely drawn under one
  expect_false(any(grepl("guian-guizhou-hub-centre", popups, fixed = TRUE)))
})
