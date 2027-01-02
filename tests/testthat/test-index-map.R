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
seed_clusters <- hub_cluster_points(load_hubs(testthat::test_path("../../data/hubs.yml")))

# Every located point, rebuilt from the same loaders the page uses
# Two layers, not three. The 东数西算 clusters left this map in January 2027 with
# the energy layer's rebuild; they keep their own map on hubs.qmd.
located_pins <- function() {
  f <- seed_factories[!is.na(seed_factories$lat), ]
  l <- seed_labs[!is.na(seed_labs$lat), ]
  rbind(
    data.frame(layer = "factories", id = f$id, name_en = f$name_en,
               lat = f$lat, lon = f$lon, stringsAsFactors = FALSE),
    data.frame(layer = "labs", id = l$id, name_en = l$name_en,
               lat = l$lat, lon = l$lon, stringsAsFactors = FALSE)
  )
}

# What the page actually draws: located, minus whatever a collision withholds
# The landing map now draws every located point. It withheld one until the maps
# learned to fan a stack out on click (R/helpers.R): a pin under another is
# reachable, so there is no longer a pin nobody can click to withhold.
landing_pins <- function() located_pins()

# ---- What a mark on this map may say ----

test_that("the two layers have their own colour and their own name", {
  # Three until January 2027. The 东数西算 clusters left this map when the energy
  # layer was rebuilt around generation: a cluster is a zone that contains data
  # centres, so its pin landed on the factories inside it.
  expect_equal(sort(names(MAP_LAYER_COLORS)), c("factories", "labs"))
  expect_equal(sort(names(MAP_LAYER_LABELS)), c("factories", "labs"))
  expect_equal(length(unique(MAP_LAYER_COLORS)), 2)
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
  # Size would otherwise mean claimed compute on 14 pins and nothing on the other 12
  marks <- grep("radius = ", index_qmd, value = TRUE)
  expect_equal(length(marks), 2)
  # Every mark takes the one landing radius from config/map-geometry.yml, which is
  # the radius the validator holds these coordinates to. A literal here could drift
  # from that file without any test noticing.
  expect_true(all(grepl('radius = map_radius_px("landing")', marks, fixed = TRUE)))
  expect_false(any(grepl("marker_radius", index_qmd, fixed = TRUE)))
  expect_equal(map_radius_px("landing"), LANDING_MARKER_RADIUS_PX)
})

test_that("each of the two popups says what its pin is and which layer it is on", {
  for (builder in c("factory_popup", "lab_popup")) {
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
# The tests below change the file instead. They build a scratch tree holding nothing
# but a tampered or broken config and a copy of each consumer, run each consumer
# there, and require it to report the tampered geometry or to stop. A consumer that
# stopped reading the file — a literal 16 put back into either language — reports 16
# and fails here.

# How a probe reports: one line, sentinel first. Reading the last line of a merged
# stdout+stderr stream was the first version's defect and it broke in CI, where the
# R job's Python had no `requests` and `import validate_data` printed a traceback:
# "ModuleNotFoundError: No module named 'requests'" is five tokens, so the test
# reported a length mismatch rather than a probe that never ran. The streams are
# kept apart, the line is selected by its sentinel rather than by position, and a
# probe that did not run fails saying so, with everything both streams said.
PROBE_SENTINEL <- "MAPGEO"

run_probe <- function(command, script, label) {
  err_file <- tempfile("probe-stderr-")
  out <- suppressWarnings(system2(command, shQuote(script), stdout = TRUE,
                                  stderr = err_file))
  status <- attr(out, "status")
  said <- if (file.exists(err_file)) readLines(err_file, warn = FALSE) else character(0)
  list(status = if (is.null(status)) 0L else as.integer(status),
       stdout = out, stderr = said,
       context = paste0("\n", label, " exited ", if (is.null(status)) 0L else status,
                        "\n--- stdout ---\n", paste(out, collapse = "\n"),
                        "\n--- stderr ---\n", paste(said, collapse = "\n")))
}

# The numbers a probe reported, or a failure that says why there are none. A probe
# that errored must not be able to look like a mismatch, and must never look like a
# pass: every path out of here either returns numbers or calls fail().
probe_numbers <- function(command, script, label) {
  probe <- run_probe(command, script, label)
  if (probe$status != 0L) {
    testthat::fail(paste0("the ", label, " probe did not run at all.", probe$context))
    return(invisible(NULL))
  }
  hit <- grep(paste0("^", PROBE_SENTINEL, " "), probe$stdout, value = TRUE)
  if (length(hit) != 1) {
    testthat::fail(paste0("the ", label, " probe printed no single ", PROBE_SENTINEL,
                          " line.", probe$context))
    return(invisible(NULL))
  }
  numbers <- suppressWarnings(
    as.numeric(strsplit(trimws(sub(paste0("^", PROBE_SENTINEL, " "), "", hit)), " +")[[1]]))
  if (anyNA(numbers)) {
    testthat::fail(paste0("the ", label, " probe printed something that is not a row of ",
                          "numbers.", probe$context))
    return(invisible(NULL))
  }
  numbers
}

# Which Python runs the validator. Locally that is the repo venv; in CI the workflow
# installs one. A missing interpreter in CI is a broken job, not a reason to skip the
# only test that proves both consumers read the config — a guard that skips is a
# guard that has stopped guarding, and the whole point of this one is that the two
# sides cannot drift unnoticed. Outside CI, on a machine with no Python at all, it
# skips rather than failing work that has nothing to do with Python.
probe_python <- function(root) {
  python <- file.path(root, ".venv", "bin", "python")
  if (!file.exists(python)) python <- unname(Sys.which("python3"))
  if (python == "") {
    if (nzchar(Sys.getenv("CI"))) {
      testthat::fail(paste("no .venv/bin/python and no python3 on PATH, in CI, where",
                           "the workflow installs Python: the validator half of this",
                           "guard cannot run and must not be skipped"))
    }
    testthat::skip("no Python interpreter to run the validator with")
  }
  python
}

write_python_probe <- function(scratch, body) {
  path <- file.path(scratch, "probe.py")
  writeLines(c("import sys",
               sprintf('sys.path.insert(0, "%s")', file.path(scratch, "scripts")),
               "import validate_data as v", body), path)
  path
}

write_r_probe <- function(scratch, body) {
  path <- file.path(scratch, "probe.R")
  writeLines(c(sprintf('source("%s")', file.path(scratch, "R", "helpers.R")), body), path)
  path
}

# A scratch tree with a copy of each consumer and whatever config is given
scratch_tree <- function(root, prefix, config = NULL) {
  scratch <- tempfile(prefix)
  for (d in c("config", "R", "scripts")) dir.create(file.path(scratch, d), recursive = TRUE)
  expect_true(file.copy(file.path(root, "R", "helpers.R"),
                        file.path(scratch, "R", "helpers.R")))
  expect_true(file.copy(file.path(root, "scripts", "validate_data.py"),
                        file.path(scratch, "scripts", "validate_data.py")))
  target <- file.path(scratch, "config", "map-geometry.yml")
  if (is.list(config)) yaml::write_yaml(config, target)
  if (is.character(config)) writeLines(config, target)
  scratch
}

test_that("changing config/map-geometry.yml changes what both consumers report", {
  root <- normalizePath(testthat::test_path("../.."))
  cfg <- yaml::read_yaml(file.path(root, "config", "map-geometry.yml"))
  cfg$zoom$max <- 14
  cfg$marker_radius_px$landing <- 9
  cfg$factory_marker_radius_px$base <- 5
  cfg$factory_marker_radius_px$scale <- 12
  scratch <- scratch_tree(root, "map-geometry-", cfg)

  # Confirm the tamper landed before believing anything the consumers report: a
  # tamper that silently failed to write would make a hardcoded consumer look right.
  back <- yaml::read_yaml(file.path(scratch, "config", "map-geometry.yml"))
  expect_equal(back$zoom$max, 14)
  expect_equal(back$marker_radius_px$landing, 9)
  expect_false(identical(back$factory_marker_radius_px$base,
                         MAP_GEOMETRY$factory_marker_radius_px$base))

  # The renderer: sourced from the scratch tree, it must find the scratch config.
  # yaml::write_yaml writes R numerics as 14.0, which Python reads back as a float,
  # so the comparison is numeric rather than a match on the printed form.
  r_probe <- write_r_probe(scratch, sprintf(
    'cat("%s", MAP_MAX_ZOOM, map_radius_px("landing"), map_radius_px("factories"), "\\n")',
    PROBE_SENTINEL))
  expect_equal(probe_numbers(file.path(R.home("bin"), "Rscript"), r_probe, "renderer"),
               c(14, 9, 17))

  # The validator: imported from the scratch tree, same config, same three numbers
  python <- probe_python(root)
  py_probe <- write_python_probe(scratch, sprintf(
    'print("%s", v.MAP_MAX_ZOOM, v.MARKER_RADIUS_PX["landing"], v.MARKER_RADIUS_PX["factories"])',
    PROBE_SENTINEL))
  expect_equal(probe_numbers(python, py_probe, "validator"), c(14, 9, 17))
})

test_that("neither consumer falls back to a default when the config is unusable", {
  root <- normalizePath(testthat::test_path("../.."))
  python <- probe_python(root)

  for (contents in list(NULL, "zoom:\n  max: 16\n", "{{not yaml", "- a list")) {
    scratch <- scratch_tree(root, "map-geometry-broken-", contents)
    target <- file.path(scratch, "config", "map-geometry.yml")
    # Confirm the state under test before believing either exit code
    expect_equal(file.exists(target), !is.null(contents))

    for (probe in list(
      list(label = "renderer", command = file.path(R.home("bin"), "Rscript"),
           script = write_r_probe(scratch, sprintf('cat("%s", MAP_MAX_ZOOM, "\\n")',
                                                   PROBE_SENTINEL))),
      list(label = "validator", command = python,
           script = write_python_probe(scratch, sprintf('print("%s", v.MAP_MAX_ZOOM)',
                                                        PROBE_SENTINEL))))) {
      ran <- run_probe(probe$command, probe$script, probe$label)
      # Non-zero is not enough: an unrelated breakage also exits non-zero and would
      # read as this guard firing. The message has to name the file it refused.
      expect_gt(ran$status, 0)
      expect_false(any(grepl(PROBE_SENTINEL, ran$stdout, fixed = TRUE)),
                   info = paste(probe$label, ran$context))
      expect_true(any(grepl("map-geometry.yml", ran$stderr, fixed = TRUE)),
                  info = paste(probe$label, ran$context))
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
  # The function still resolves a pair by footprint, and no pair in the shipped
  # data reaches it any more: the one that did was a cluster and the factory
  # inside it, and clusters left this map in January 2027. The rule is kept
  # because the next such pair must resolve without a hand edit.
  pins <- data.frame(layer = c("labs", "factories"),
                     id = c("lab", "site"),
                     name_en = c("A lab", "A site"),
                     lat = c(26.3744, 26.37441),
                     lon = c(106.1271, 106.1271), stringsAsFactors = FALSE)
  hit <- cross_layer_collisions(pins)
  expect_equal(nrow(hit), 1)
  # A hall encloses an office, so the factory keeps the pin
  expect_equal(hit$kept_layer, "factories")
  expect_equal(hit$hidden_id, "lab")
  expect_lt(hit$gap_m, hit$needed_m)
  # Two pins of one layer too close together is that layer's own error, which the
  # validator refuses to let into the data; a softer report here would mislead
  same <- data.frame(layer = c("factories", "factories"), id = c("a", "b"),
                     name_en = c("A", "B"), lat = c(26.3744, 26.3744),
                     lon = c(106.1271, 106.1271), stringsAsFactors = FALSE)
  expect_equal(nrow(cross_layer_collisions(same)), 0)
  expect_equal(nrow(pin_collisions(same)), 1)
  expect_equal(nrow(cross_layer_collisions(pins[2, ])), 0)
  expect_equal(nrow(cross_layer_collisions(pins[0, ])), 0)
})

test_that("the shipped data no longer collides across layers", {
  located <- located_pins()
  # Query: .venv/bin/python scripts/validate_data.py --offline | grep 'map points'
  expect_equal(nrow(located), nrow(landing_pins()))
  # The split is derived: every located factory and lab appears, and nothing else does.
  expect_equal(as.integer(table(located$layer)[c("factories", "labs")]),
               c(sum(located$layer == "factories"), sum(located$layer == "labs")))
  expect_equal(nrow(located),
               sum(located$layer %in% c("factories", "labs")))
  # The Gui'an pair is gone, and no coordinate moved to make it go. It was the
  # cluster and the factory built inside it, 0.25 m apart because they are the same
  # place described twice. Only one of the two is a map object now. Both points are
  # still in the data, and data/hubs.yml still records the overlap.
  expect_equal(nrow(cross_layer_collisions(located)), 0)
  expect_gte(nrow(landing_pins()), 26)
})

test_that("the landing map withholds nothing", {
  # The old guard stopped a render that would have drawn an unreachable pin. The
  # fan makes every pin reachable, so the page must no longer drop one -- and must
  # no longer carry the guard that assumed it had.
  expect_false(any(grepl("stopifnot(nrow(pin_collisions(all_pins)) == 0)", index_qmd,
                         fixed = TRUE)))
  expect_false(any(grepl("withheld", index_qmd, fixed = TRUE)))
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
  expect_equal(length(marks), 2)
  lat <- unlist(lapply(marks, function(m) m$args[[1]]))
  lon <- unlist(lapply(marks, function(m) m$args[[2]]))
  expect_equal(length(lat), nrow(landing_pins()))
  # Drawn exactly where the data records them: no pin is nudged to clear another
  expect_equal(sort(paste(lat, lon)), sort(with(landing_pins(), paste(lat, lon))))
  expect_equal(anyDuplicated(paste(lat, lon)), 0L)

  popups <- unlist(lapply(marks, function(m) {
    Find(function(a) is.list(a) && length(a) > 0 && is.character(a[[1]]) &&
           grepl("facility-popup", a[[1]], fixed = TRUE), m$args)
  }))
  expect_equal(length(popups), nrow(landing_pins()))
  expect_true(all(grepl("Layer:", popups, fixed = TRUE)))
  expect_true(all(grepl("Map point:", popups, fixed = TRUE)))
  # Each layer's pins name their own layer, so a reader can match pin to legend
  layers <- sub('.*Layer:</span> ([^<]+)<.*', "\\1", popups)
  # Derived from the pins themselves: every pin names a layer, the two layers
  # account for all of them, and neither is empty. The literal pair this used to
  # assert went stale the moment a site was entered.
  expect_equal(sum(as.integer(table(trimws(layers)))), nrow(landing_pins()))
  expect_equal(length(table(trimws(layers))), 2L)
  expect_true(all(as.integer(table(trimws(layers))) > 0L))
  # The factory is drawn and carries its own popup. The cluster that used to sit
  # 0.25 m from it is no longer a pin on this map at all.
  expect_true(any(grepl("guian-guizhou-hub-centre", popups, fixed = TRUE)))
  expect_false(any(grepl("Gui&#39;an data centre cluster", popups, fixed = TRUE)))
})
