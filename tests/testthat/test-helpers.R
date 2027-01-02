# Tests for R/helpers.R. testthat runs from tests/testthat, so paths go up two levels.
source(testthat::test_path("../../R/helpers.R"))

data_path <- function(file) testthat::test_path("../../data", file)

# Write a throwaway YAML file for loader tests
yaml_file <- function(lines) {
  path <- tempfile(fileext = ".yml")
  writeLines(lines, path)
  path
}

# ---- Entry grade ----

test_that("entry grade takes the weakest key fact", {
  e <- list(status = list(value = 1, evidence_grade = "official"),
            compute = list(value = 1, evidence_grade = "press"),
            accelerators = list(list(value = 1, evidence_grade = "filing")),
            investment = list(value = 1, evidence_grade = "filing"))
  expect_equal(entry_grade(e, FACTORY_KEY_FACTS), "press")
})

test_that("a missing key fact does not improve the grade", {
  e <- list(status = list(value = 1, evidence_grade = "press"))
  expect_equal(entry_grade(e, FACTORY_KEY_FACTS), "press")
})

test_that("every item of a list-valued key fact counts, and non-key facts do not", {
  e <- list(status = list(value = 1, evidence_grade = "official"),
            accelerators = list(list(value = 1, evidence_grade = "filing"),
                                list(value = 1, evidence_grade = "inferred")),
            power = list(value = 1, evidence_grade = "inferred"))
  expect_equal(entry_grade(e, FACTORY_KEY_FACTS), "inferred")
  e$accelerators <- NULL
  expect_equal(entry_grade(e, FACTORY_KEY_FACTS), "official")
})

test_that("an entry with no graded key fact has no grade", {
  expect_identical(entry_grade(list(id = "x"), FACTORY_KEY_FACTS), NA_character_)
  # Scalars and unknown grades contribute nothing, as in the Python validator
  e <- list(status = "Operational", compute = list(value = 1, evidence_grade = "rumour"))
  expect_identical(entry_grade(e, FACTORY_KEY_FACTS), NA_character_)
})

test_that("a block that states no value does not count towards the grade", {
  specs <- list(peak_flops_p = 1, evidence_grade = "operator")
  for (empty in list(list(value = NULL, evidence_grade = "press", note = "n"),
                     list(evidence_grade = "press", note = "n"))) {
    expect_equal(entry_grade(list(specs = specs, mass_production_date = empty),
                             ACCELERATOR_KEY_FACTS), "operator")
    expect_identical(entry_grade(list(mass_production_date = empty), ACCELERATOR_KEY_FACTS),
                     NA_character_)
  }
})

# ---- Agreement with scripts/validate_data.py ----

# Read GRADE_ORDER and every *_KEY_FACTS list out of Python source, wrapped or not.
# Stops on a declaration it cannot read, so a new one is never skipped silently.
python_constants <- function(source) {
  source <- gsub("#[^\n]*", "", paste(source, collapse = "\n"))
  name <- "(GRADE_ORDER|GRADE_METADATA|FIGURE_ANNOTATIONS|[A-Z_]*KEY_FACTS)"
  declared <- regmatches(source, gregexpr(paste0("(?m)^", name, "\\b[^=\n]*="), source, perl = TRUE))[[1]]
  lists <- regmatches(source, gregexpr(paste0("(?m)^", name, "\\b[^=\n]*=\\s*\\[[^\\]]*\\]"), source, perl = TRUE))[[1]]
  if (length(declared) != length(lists)) stop("A key-fact constant is not written as a [...] list")
  values <- lapply(lists, function(x) {
    items <- sub("^[^=]*=", "", x)
    gsub("[\"']", "", regmatches(items, gregexpr("[\"'][^\"']+[\"']", items))[[1]])
  })
  setNames(values, sub("[^A-Z_].*", "", lists))
}

test_that("grade ladder and key facts match the Python validator", {
  py <- python_constants(readLines(testthat::test_path("../../scripts/validate_data.py")))
  expect_true(all(c("GRADE_ORDER", "GRADE_METADATA", "FIGURE_ANNOTATIONS", "FACTORY_KEY_FACTS",
                    "ACCELERATOR_KEY_FACTS", "MODEL_KEY_FACTS", "LAB_KEY_FACTS",
                    "APPLICATION_KEY_FACTS") %in% names(py)))
  for (name in names(py)) expect_identical(get(name), py[[name]], info = name)
})

test_that("a wrapped Python declaration is read, and an unreadable one fails", {
  wrapped <- c("MODEL_KEY_FACTS = [", "    \"weights\",  # licence", "    'params_total',", "]")
  expect_identical(python_constants(wrapped),
                   list(MODEL_KEY_FACTS = c("weights", "params_total")))
  expect_error(python_constants("LAB_KEY_FACTS = (\"funding\",)"), "not written as")
})

# ---- Claim voice ----

test_that("operator and press claims render in the claimant's voice", {
  expect_match(claim_voice("2.8x H20 performance", "operator", "Huawei"), "^Huawei says")
  expect_match(claim_voice("budget shifted", "press", "Reuters"), "^Reuters reported")
  expect_equal(claim_voice("revenue of 2.1bn", "filing", "Hygon"), "revenue of 2.1bn")
  expect_equal(claim_voice("8 hubs", "official", "NDRC"), "8 hubs")
  expect_equal(claim_voice("about 144 MW", "inferred", NA), "about 144 MW")
})

test_that("a claim is never put in the tracker's voice by accident", {
  expect_error(claim_voice("fast", "operator", NA), "claimant")
  expect_error(claim_voice("fast", "press", ""), "claimant")
  expect_error(claim_voice("fast", NA, "Huawei"), "grade")
  expect_equal(claim_voice(NA, "press", "Reuters"), "")
  expect_equal(claim_voice("", "operator", "Huawei"), "")
})

# ---- Badges and staleness ----

test_that("each grade has its own badge and an ungraded entry says so", {
  badges <- vapply(GRADE_ORDER, function(g) as.character(evidence_grade_badge_html(g)), character(1))
  expect_equal(length(unique(badges)), 5)
  for (g in GRADE_ORDER) expect_match(badges[[g]], paste0("evidence-", g))
  expect_match(evidence_grade_badge_html(NA), "Not graded")
  expect_error(evidence_grade_badge_html("rumour"), "rumour")
})

test_that("stale entries are flagged and fresh ones are not", {
  expect_match(staleness_note_html("2024-01-01", as.Date("2026-12-28")), "last verified")
  expect_match(staleness_note_html("2024-01-01", as.Date("2026-12-28")), "01 January 2024.*35 months")
  expect_equal(staleness_note_html("2026-12-20", as.Date("2026-12-28")), "")
})

test_that("staleness starts after 180 days and a missing date is flagged", {
  today <- as.Date("2026-12-28")
  expect_equal(staleness_note_html(today - 180, today), "")
  expect_match(staleness_note_html(today - 181, today), "last verified")
  expect_match(staleness_note_html(NA, today), "no last verified date")
})

# ---- Loaders ----

loaders <- list(load_factories, load_accelerators, load_labs,
                load_models, load_energy, load_applications)
keys <- c("factories", "accelerators", "labs", "models", "energy", "applications")

test_that("loaders return an empty data frame for an absent or empty file", {
  for (i in seq_along(loaders)) {
    for (path in c(tempfile(), yaml_file(character(0)), yaml_file(paste0(keys[i], ": []")))) {
      df <- loaders[[i]](path)
      expect_s3_class(df, "data.frame")
      expect_equal(nrow(df), 0, info = keys[i])
      # Columns survive, so filtering an empty result does not error
      expect_true(all(c("id", "name_en", "entry_grade") %in% names(df)), info = keys[i])
    }
  }
})

test_that("loaders stop on a duplicate id", {
  for (i in seq_along(loaders)) {
    path <- yaml_file(c(paste0(keys[i], ":"), "  - id: a", "  - id: a"))
    expect_error(loaders[[i]](path), "Duplicate id")
  }
})

test_that("the factory seed data loads with the expected grades", {
  df <- load_factories(data_path("factories.yml"))
  # A lower bound: this test is about the loaded columns, not the number of sites.
  expect_gte(nrow(df), 14)
  grades <- setNames(df$entry_grade, df$id)
  expect_equal(grades[["wuhan-aicc"]], "inferred")
  expect_equal(grades[["hohhot-cmcc-aidc"]], "press")
  # The only entry whose status, compute and investment all come from filings
  expect_equal(grades[["wuhan-guanggu-aidc"]], "filing")
  expect_equal(sum(df$entry_grade == "filing"), 1)
  # 人民日报's present-tense figure, not 内蒙古日报's "after it enters operation" one
  expect_equal(df$claimed_flops_p[df$id == "hohhot-cmcc-aidc"], 20000)
  expect_equal(df$compute_qualifier[df$id == "hohhot-cmcc-aidc"], "more than")
  expect_equal(df$compute_claimant[df$id == "hohhot-cmcc-aidc"], "\u4eba\u6c11\u65e5\u62a5")
  expect_true(is.na(df$compute_claimant[df$id == "wuhan-guanggu-aidc"]))
  # A published carrying capacity is not installed compute and is not recorded as one
  ceilings <- df$id %in% c("qingyang-ceec-park", "qingyang-cmcc-dc")
  expect_true(all(is.na(df$claimed_flops_p[ceilings])))
  expect_equal(sort(df$carrying_capacity_flops_p[ceilings]), c(60000, 92000))
  expect_equal(sum(!is.na(df$carrying_capacity_flops_p)), 2)
  expect_equal(grades[["qingyang-ceec-park"]], "press")
  expect_equal(grades[["qingyang-cmcc-dc"]], "press")
  # Eight sites state a compute figure; six state none, and each of those six says
  # in its own field why — a ceiling, a plan, a card count or a rack capability.
  expect_equal(sum(!is.na(df$claimed_flops_p)), 8)
  expect_type(df$status, "character")
  # Four money figures: three cover a site, the Hohhot one covers a contract
  expect_equal(sum(!is.na(df$investment_rmb_100m)), 4)
  expect_equal(df$investment_scope[df$id == "hohhot-cmcc-aidc"], "contract")
  expect_equal(sort(df$investment_scope[!is.na(df$investment_rmb_100m)]),
               c("contract", "site", "site", "site"))
  expect_equal(df$utilisation[df$id == "qingyang-unicom-aidc"], "Unknown")
  expect_equal(df$accelerators[[which(df$id == "wuhan-aicc")]][[1]]$sku_id, "ascend-910")
  # Two entries carry an accelerator block; only Shaoguan's names a part, a count and
  # a press claimant, so it is the one that is not derived.
  expect_equal(sum(lengths(df$accelerators) > 0), 2)
  shaoguan <- df$accelerators[[which(df$id == "shaoguan-ct-gba-aicc")]][[1]]
  expect_equal(shaoguan$sku_id, "ascend-910c")
  expect_equal(shaoguan$count, 11520L)
  expect_equal(shaoguan$evidence_grade, "press")
})

test_that("the accelerator seed data loads and keeps the sparsity flag", {
  df <- load_accelerators(data_path("accelerators.yml"))
  # A lower bound: this test is about the sparsity flag and the loaded column types,
  # and entering a chip must not fail it.
  expect_gte(nrow(df), 14)
  sparse <- setNames(df$sparsity_enabled, df$id)
  expect_true(sparse[["nvidia-h800"]])
  expect_false(sparse[["ascend-910c"]])
  expect_true(is.na(sparse[["mtt-s4000"]]))
  expect_equal(df$peak_flops_p[df$id == "nvidia-h800"], 1.513)  # not normalised
  expect_equal(df$entry_grade[df$id == "nvidia-h800"], "operator")
  expect_s3_class(df$mass_production_date, "Date")
  expect_true(all(is.na(df$mass_production_date)))
  # MTT S4000's first source is undated; the dated one still counts
  expect_equal(df$latest_source_date[df$id == "mtt-s4000"], as.Date("2023-12-20"))
})

test_that("a graded block with a null value loads as missing and leaves the entry ungraded", {
  path <- yaml_file(c("factories:", "  - id: a", "    status:",
                      "      value: null", "      evidence_grade: press",
                      "    sources:", "      - url: https://example.org", "        date: null"))
  df <- load_factories(path)
  expect_true(is.na(df$status))
  expect_equal(df$status_grade, "press")
  expect_identical(df$entry_grade, NA_character_)
  expect_true(is.na(df$latest_source_date))
})

test_that("models load whether a fact is bare or a graded block", {
  path <- yaml_file(c("models:",
                      "  - id: a", "    release_date: '2026-01-02'", "    trained_on: [ascend-910c]",
                      "  - id: b", "    release_date: {value: '2026-03-04', evidence_grade: operator}",
                      "    trained_on: {value: [nvidia-h800, nvidia-h20], evidence_grade: press}",
                      "  - id: c"))
  df <- load_models(path)
  expect_equal(df$release_date, as.Date(c("2026-01-02", "2026-03-04", NA)))
  expect_equal(df$trained_on[[1]], "ascend-910c")
  expect_equal(df$trained_on[[2]], c("nvidia-h800", "nvidia-h20"))
  expect_length(df$trained_on[[3]], 0)
  expect_equal(df$entry_grade, c(NA, "press", NA))
})

# ---- Deliberate divergences from china-semicon ----

test_that("an idle site looks like neither an announced nor an operational one", {
  expect_false(status_color("Idle") %in% c(status_color("Announced"), status_color("Operational")))
  expect_match(status_badge_html("Idle"), "badge-idle")
  # The class has to be styled, or the badge renders white on nothing
  scss <- readLines(testthat::test_path("../../styles.scss"))
  expect_true(any(grepl(".badge-idle", scss, fixed = TRUE)))
})

test_that("the description fallback names this tracker", {
  for (empty in list(NA_character_, "")) {
    expect_equal(social_description(empty), "Part of the China AI Tracker.")
  }
})

# ---- Derivations travel with inferred figures ----

test_that("every graded block carries its inference note into the frame", {
  block <- function(extra) paste0("{", extra, "evidence_grade: inferred, inference_note: why}")
  factories <- load_factories(yaml_file(c(
    "factories:", "  - id: a",
    paste("    status:", block("value: Idle, ")),
    paste("    compute:", block("")), paste("    power:", block("")),
    paste("    investment:", block("")), paste("    utilisation:", block("")))))
  for (f in c("status", "compute", "power", "investment", "utilisation")) {
    expect_equal(factories[[paste0(f, "_inference_note")]], "why", info = f)
  }
  chips <- load_accelerators(yaml_file(c(
    "accelerators:", "  - id: a",
    paste("    specs:", block("")), paste("    fabrication:", block("")),
    paste("    mass_production_date:", block("")),
    paste("    export_control_status:", block("")))))
  for (f in c("specs", "fabrication", "mass_production", "export_control")) {
    expect_equal(chips[[paste0(f, "_inference_note")]], "why", info = f)
  }
  models <- load_models(yaml_file(c(
    "models:", "  - id: a",
    paste("    release_date:", block("")), paste("    weights:", block("")),
    paste("    params_total:", block("")), paste("    trained_on:", block("")))))
  for (f in c("release_date", "weights", "params_total", "trained_on")) {
    expect_equal(models[[paste0(f, "_grade")]], "inferred", info = f)
    expect_equal(models[[paste0(f, "_inference_note")]], "why", info = f)
  }
})

# ---- A present but malformed file is loud ----

test_that("a file without its expected top-level key stops the loader", {
  for (i in seq_along(loaders)) {
    for (lines in list(c("mistyped:", "  - id: a"), c("- id: a"))) {
      expect_error(loaders[[i]](yaml_file(lines)), paste0("top-level '", keys[i], "'"))
    }
    expect_equal(nrow(loaders[[i]](yaml_file("# only a comment"))), 0)
    expect_equal(nrow(loaders[[i]](yaml_file(paste0(keys[i], ":")))), 0)
  }
})

test_that("an ungraded badge is styled apart from a press one", {
  expect_no_match(evidence_grade_badge_html(NA), "badge-announced")
  scss <- readLines(testthat::test_path("../../styles.scss"))
  expect_true(any(grepl(".evidence-none", scss, fixed = TRUE)))
})

# ---- What four maps share, and what they deliberately do not ----

test_that("the shared base map opens at a zoom that can separate two close pins", {
  # maxZoom 10 is about 130 m to the pixel: two correct coordinates 300 m apart
  # render as one dot and the pin underneath cannot be clicked. This was one of the
  # two causes of the factories map's defect, and it would have been a cause on the
  # labs, energy and landing maps too, so the ceiling lives in one place.
  skip_if_not_installed("leaflet")
  map <- tracker_map()
  expect_equal(map$x$options$maxZoom, 16)
  expect_equal(map$x$options$minZoom, 3)
  # The China polygon clipped of India's claimed territory is attached by every map
  expect_true(!is.null(map$x$options$mapFactory))
})

test_that("every map carries the spiderfier, and it reads what it needs to", {
  # The hook is attached to the base map rather than to each page, so a new map
  # page cannot ship without it. These assertions are on the emitted JS because
  # that is the only form the behaviour has here; the behaviour itself is checked
  # in a browser against the rendered pages, which this cannot do.
  skip_if_not_installed("leaflet")
  map <- tracker_map()
  js <- paste(vapply(map$jsHooks$render, function(h) as.character(h$code),
                     character(1)), collapse = "\n")
  expect_match(js, "L.CircleMarker", fixed = TRUE)
  # The popup is taken off the marker so that one click cannot both fan the stack
  # and open a popup; if this goes, every stacked pin opens the wrong popup.
  expect_match(js, "unbindPopup", fixed = TRUE)
  # A fanned pin must be put back, or the map keeps coordinates it invented
  expect_match(js, "setLatLng(m.__home)", fixed = TRUE)
  expect_match(js, "zoomstart movestart click", fixed = TRUE)
  # Both classes of obstacle the ring has to miss: other pins, and the controls
  # the legend and layer switch are drawn in
  expect_match(js, "leaflet-control", fixed = TRUE)
  expect_match(js, "outsiders", fixed = TRUE)
})

test_that("the sentence describing the fan is written once, not once per page", {
  # Four pages print this. The repo has shipped six sentences whose twin on
  # another page went stale, so the pages must read it rather than repeat it.
  # energy.qmd left the list in January 2027: it draws no map, because its entries
  # are generation projects and dispersed wind and solar has no honest point.
  # hubs.qmd took its place, drawing the 东数西算 clusters.
  expect_match(FANNED_PINS_SENTENCE, "fans it out", fixed = TRUE)
  pages <- c("index.qmd", "labs.qmd", "hubs.qmd", "factories.qmd")
  for (page in pages) {
    body <- paste(readLines(file.path("../..", page), warn = FALSE), collapse = "\n")
    expect_match(body, "FANNED_PINS_SENTENCE", fixed = TRUE,
                 info = paste(page, "must use the shared sentence"))
    # ...and must not have grown its own copy of the wording alongside it
    expect_false(grepl("fans it out", body, fixed = TRUE),
                 info = paste(page, "has its own copy of the fan wording"))
  }
})

test_that("the boundary polygon is not a click target", {
  # The factory fetches the GeoJSON, so the boundary path is painted AFTER every
  # circle marker and sits above all of them in the overlay pane. A filled SVG
  # path takes pointer events by default, so without this option the boundary
  # swallowed every click on every marker inside China, on all four maps at once:
  # the markers kept their popups in the payload and simply could not be reached.
  # Asserting on the emitted JS is the only check available here, because the
  # option is set inside a string the browser evaluates, not in the widget's data.
  skip_if_not_installed("leaflet")
  factory <- as.character(tracker_map()$x$options$mapFactory)
  expect_match(factory, "interactive: false", fixed = TRUE)
  # ...and that it belongs to the L.polygon call, not some later addition
  polygon_call <- sub("^.*L\\.polygon\\(rings, \\{", "", factory)
  polygon_call <- sub("\\}\\).*$", "", polygon_call)
  expect_match(polygon_call, "interactive: false", fixed = TRUE)
})

test_that("a popup row says what its own pin is, for each term in the enum", {
  for (precision in names(LOCATION_POINT_TEXT)) {
    row <- popup_point_row(precision)
    expect_match(row, "Map point:")
    expect_match(row, location_point_text(precision), fixed = TRUE)
  }
  # An entry with no precision says so rather than printing NA at the reader
  expect_match(popup_point_row(NA_character_), "not recorded")
})

test_that("the popup profile row carries the href it was given", {
  expect_match(popup_profile_row("labs/deepseek.html", "Lab profile →"),
               'href="labs/deepseek.html"', fixed = TRUE)
  expect_match(popup_profile_row("factories/x.html"), "Full Profile", fixed = TRUE)
})

test_that("and_list joins one, two and three names as prose", {
  expect_equal(and_list(character(0)), "")
  expect_equal(and_list("A"), "A")
  expect_equal(and_list(c("A", "B")), "A and B")
  expect_equal(and_list(c("A", "B", "C")), "A, B and C")
})

test_that("partial is in the enum and is not described as a precision", {
  expect_true("partial" %in% names(LOCATION_POINT_TEXT))
  expect_match(location_point_text("partial"), "one of several places")
})
