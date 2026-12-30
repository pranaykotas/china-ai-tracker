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

# The frame the page builds, rebuilt from the same loaders
landing_pins <- function() {
  f <- seed_factories[!is.na(seed_factories$lat), ]
  l <- seed_labs[!is.na(seed_labs$lat), ]
  c_ <- seed_clusters[!is.na(seed_clusters$lat), ]
  rbind(
    data.frame(layer = "factories", name_en = f$name_en, lat = f$lat, lon = f$lon),
    data.frame(layer = "labs", name_en = l$name_en, lat = l$lat, lon = l$lon),
    data.frame(layer = "energy", name_en = c_$name_en, lat = c_$lat, lon = c_$lon)
  )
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
  expect_true(all(grepl("radius = 7", marks, fixed = TRUE)))
  expect_false(any(grepl("marker_radius", index_qmd, fixed = TRUE)))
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

test_that("cross_layer_collisions reports a point two layers share and nothing else", {
  pins <- data.frame(layer = c("factories", "energy", "labs"),
                     name_en = c("A site", "A cluster", "A lab"),
                     lat = c(26.3744, 26.3744, 39.98), lon = c(106.1271, 106.1271, 116.3))
  hit <- cross_layer_collisions(pins)
  expect_equal(nrow(hit), 2)
  expect_equal(sort(hit$layer), c("energy", "factories"))
  # Two pins of one layer on one point is that layer's own error, which the validator
  # refuses to let into the data; reporting it here as a softer defect would mislead
  same <- data.frame(layer = c("factories", "factories"), name_en = c("A", "B"),
                     lat = c(26.3744, 26.3744), lon = c(106.1271, 106.1271))
  expect_equal(nrow(cross_layer_collisions(same)), 0)
  expect_equal(nrow(cross_layer_collisions(pins[3, ])), 0)
  expect_equal(nrow(cross_layer_collisions(pins[0, ])), 0)
})

test_that("the shipped data puts all 35 landing-map pins on their own points", {
  pins <- landing_pins()
  # Query: .venv/bin/python scripts/validate_data.py --offline | grep 'map points'
  expect_equal(nrow(pins), 35)
  expect_equal(as.integer(table(pins$layer)[c("factories", "labs", "energy")]),
               c(13L, 12L, 10L))
  expect_equal(anyDuplicated(paste(pins$lat, pins$lon)), 0L)
  expect_equal(nrow(cross_layer_collisions(pins)), 0)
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
  expect_equal(length(lat), 35)
  # Drawn exactly where the data records them: no pin is nudged to clear another
  expect_equal(sort(paste(lat, lon)), sort(with(landing_pins(), paste(lat, lon))))
  expect_equal(anyDuplicated(paste(lat, lon)), 0L)

  popups <- unlist(lapply(marks, function(m) {
    Find(function(a) is.list(a) && length(a) > 0 && is.character(a[[1]]) &&
           grepl("facility-popup", a[[1]], fixed = TRUE), m$args)
  }))
  expect_equal(length(popups), 35)
  expect_true(all(grepl("Layer:", popups, fixed = TRUE)))
  expect_true(all(grepl("Map point:", popups, fixed = TRUE)))
  # Each layer's pins name their own layer, so a reader can match pin to legend
  layers <- sub('.*Layer:</span> ([^<]+)<.*', "\\1", popups)
  expect_equal(sort(as.integer(table(trimws(layers)))), sort(c(10L, 12L, 13L)))
})
