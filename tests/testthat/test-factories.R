# Tests for factory totals, claim rendering, boundary and the page generator
source(testthat::test_path("../../R/helpers.R"))

test_that("totals exclude cancelled and idle factories", {
  df <- data.frame(id = c("a","b","c"),
                   status = c("Operational","Cancelled","Idle"),
                   investment_rmb_100m = c(100, 500, 300),
                   investment_basis = "spent",
                   claimed_flops_p = c(1000, 5000, 2000))
  tot <- factory_totals(df)
  expect_equal(tot$investment_rmb_100m, 100)
  expect_equal(tot$claimed_flops_p, 1000)
  expect_equal(tot$count, 1)
})

test_that("operational and target figures are totalled apart, each with its denominator", {
  df <- data.frame(status = c("Operational", "Operational", "Under Construction", "Cancelled"),
                   investment_rmb_100m = c(10, 47.08, NA, 25),
                   investment_basis = c("spent", "planned", NA, "planned"),
                   investment_usd_million = c(NA_real_, NA, NA, NA),
                   claimed_flops_p = c(200, NA, 120000, 25000))
  tot <- factory_totals(df)
  expect_equal(tot$count, 3)
  expect_equal(c(tot$claimed_flops_p, tot$n_claimed_flops_p, tot$count_operational), c(200, 1, 2))
  expect_equal(c(tot$target_flops_p, tot$n_target_flops_p, tot$count_not_operational), c(120000, 1, 1))
  expect_equal(c(tot$investment_rmb_100m, tot$n_investment_rmb_100m), c(10, 1))
  expect_equal(c(tot$planned_investment_rmb_100m, tot$n_planned_investment_rmb_100m), c(47.08, 1))
  # Nobody discloses dollars: that is unknown, not zero
  expect_true(is.na(tot$investment_usd_million))
})

test_that("an investment with no stated basis is not counted as committed or spent", {
  df <- data.frame(status = "Operational", claimed_flops_p = 1, investment_usd_million = NA_real_,
                   investment_rmb_100m = 5, investment_basis = NA_character_)
  tot <- factory_totals(df)
  expect_true(is.na(tot$investment_rmb_100m))
  expect_equal(tot$planned_investment_rmb_100m, 5)
})

test_that("a graded claim is voiced, badged and carries any inference note", {
  press <- graded_claim_html("Operational", "press", "量子位")
  expect_match(press, "量子位 reported: Operational", fixed = TRUE)
  expect_match(press, "evidence-press", fixed = TRUE)
  inferred <- graded_claim_html("Ascend 910", "inferred", note = "Three-step chain.")
  expect_match(inferred, "evidence-inferred", fixed = TRUE)
  expect_match(inferred, "Three-step chain.", fixed = TRUE)
  expect_error(graded_claim_html("x", "inferred"), "inference_note")
  expect_error(graded_claim_html("x", "press"), "claimant")
})

test_that("a block holding only an annotation states nothing and is not graded", {
  block <- list(claimed_flops_p = NULL, precision = "unspecified",
                evidence_grade = "press", claimant = "\u65b0\u534e\u793e")
  expect_true(states_nothing(block))
  expect_true(is.na(entry_grade(list(compute = block), FACTORY_KEY_FACTS)))
})

test_that("the drawn China boundary contains nothing inside India's official boundary", {
  old <- setwd(testthat::test_path("../..")); on.exit(setwd(old))
  b <- suppressMessages(suppressWarnings(load_boundaries()))
  # Aksai Chin, inside India's official boundary
  point <- sf::st_sfc(sf::st_point(c(79.3, 35.2)), crs = 4326)
  expect_true(any(sf::st_intersects(point, b$india, sparse = FALSE)))
  expect_false(any(sf::st_intersects(point, b$china, sparse = FALSE)))
})

test_that("a frame with no basis column counts every figure as planned", {
  df <- data.frame(status = "Operational", claimed_flops_p = 1,
                   investment_rmb_100m = 5, investment_usd_million = NA_real_)
  expect_true(is.na(factory_totals(df)$investment_rmb_100m))
  expect_equal(factory_totals(df)$planned_investment_rmb_100m, 5)
})

test_that("a total's basis is worded by grade and refuses an ungraded figure", {
  rows <- data.frame(x = c(1, 2), x_grade = c("official", "operator"),
                     x_claimant = c(NA, "Huawei"))
  text <- total_basis_html(rows, "x", "x")
  expect_match(text, "Stated by government bodies", fixed = TRUE)
  expect_match(text, "Claims made by Huawei", fixed = TRUE)
  expect_false(grepl("reported", text))
  expect_match(text, "evidence-operator", fixed = TRUE)
  rows$x_grade <- c("official", NA)
  expect_error(total_basis_html(rows, "x", "x"), "grade")
})

test_that("a compute total shows what it is made of, and whether it is like for like", {
  rows <- data.frame(name_en = c("A", "B"), claimed_flops_p = c(200, 16700),
                     precision = c("unspecified", NA_character_))
  text <- compute_composition_html(rows)
  expect_match(text, "No source behind any of these 2 figures states a precision", fixed = TRUE)
  expect_match(text, "may not be like for like", fixed = TRUE)
  expect_match(text, "Made of: A, 200 PFLOPS (precision unstated); B, 16,700 PFLOPS (precision unstated).",
               fixed = TRUE)

  # One figure is not a sum, and is not described as one
  one <- compute_composition_html(rows[2, ])
  expect_match(one, "This is one figure, not a sum", fixed = TRUE)
  expect_false(grepl("like for like", one, fixed = TRUE))

  # A stated precision is printed instead of the disclaimer
  rows$precision <- c("FP16", "FP16")
  both <- compute_composition_html(rows)
  expect_match(both, "Every figure in this sum states its precision.", fixed = TRUE)
  expect_match(both, "A, 200 PFLOPS (FP16)", fixed = TRUE)
  expect_false(grepl("may not be like for like", both, fixed = TRUE))

  # Two different stated precisions still do not add
  rows$precision <- c("FP16", "FP8")
  expect_match(compute_composition_html(rows), "not all at the same one", fixed = TRUE)

  # A partly stated set names how many state one
  rows$precision <- c("FP16", NA_character_)
  expect_match(compute_composition_html(rows), "1 of 2 figures state a precision", fixed = TRUE)

  expect_equal(compute_composition_html(rows[0, ]), "")
})

test_that("the real compute totals carry their composition, not a silent sum", {
  f <- load_factories(testthat::test_path("../../data/factories.yml"))
  sets <- factory_subsets(f)
  totals <- factory_totals(f)
  # 200 + 20,000 + 4,000: three of the five sites reported operating disclose a figure
  expect_equal(totals$claimed_flops_p, 24200)
  expect_equal(totals$n_claimed_flops_p, 3)
  expect_equal(totals$count_operational, 5)
  text <- compute_composition_html(sets$claimed_flops_p)
  expect_match(text, "any of these 3 figures", fixed = TRUE)
  disclosed <- sets$claimed_flops_p[!is.na(sets$claimed_flops_p$claimed_flops_p), ]
  for (site in disclosed$name_en) expect_match(text, site, fixed = TRUE)
  # A site that discloses no figure is in no sum and is named in no composition
  silent <- sets$claimed_flops_p[is.na(sets$claimed_flops_p$claimed_flops_p), ]
  expect_equal(nrow(silent), 2)
  for (site in silent$name_en) expect_false(grepl(site, text, fixed = TRUE))
  # No figure in the file states a precision yet, so none may be printed as if it did
  expect_false(grepl("FP16", text, fixed = TRUE))
  cards <- paste(utils::capture.output(factory_summary_cards(totals, sets)), collapse = "\n")
  expect_match(cards, "total-composition", fixed = TRUE)
  expect_match(cards, "20,000 PFLOPS (precision unstated)", fixed = TRUE)
})

test_that("cancelled sites do not shrink the circles of built ones", {
  r <- marker_radius(c(100, 25000, NA), c("Operational", "Cancelled", "Operational"))
  expect_equal(r[1], 22)
  expect_equal(r[c(2, 3)], c(12, 6))
  expect_equal(marker_radius(numeric(0), character(0)), numeric(0))
})

# ---- The generator, run on the real data in a throwaway directory ----
generate_pages <- function() {
  dir <- tempfile("site")
  dir.create(dir)
  file.copy(testthat::test_path(c("../../R", "../../data")), dir, recursive = TRUE)
  old <- setwd(dir); on.exit(setwd(old))
  utils::capture.output(sys.source("R/generate_factory_pages.R", envir = new.env()))
  files <- list.files("factories", full.names = TRUE)
  setNames(lapply(files, function(f) paste(readLines(f, encoding = "UTF-8"), collapse = "\n")),
           sub("\\.qmd$", "", basename(files)))
}

test_that("generated profile pages voice press claims and show inference notes", {
  pages <- generate_pages()
  expect_setequal(names(pages), load_factories(testthat::test_path("../../data/factories.yml"))$id)

  wuhan <- pages[["wuhan-aicc"]]
  expect_match(wuhan, "人民日报 reported: Operational", fixed = TRUE)
  expect_match(wuhan, "/accelerators/ascend-910.html", fixed = TRUE)
  expect_match(wuhan, "so the SKU follows from the system name", fixed = TRUE)
  expect_match(wuhan, "Not disclosed", fixed = TRUE)

  # The zone's own caption corroborates the SKU without replacing the derivation
  expect_match(wuhan, "in a display case rather than in any stated", fixed = TRUE)

  expect_match(pages[["qingyang-unicom-aidc"]], "IT load excludes cooling", fixed = TRUE)
  expect_match(pages[["yangquan-baidu-aicc"]], "量子位 reported: ¥47.08亿元 planned", fixed = TRUE)
  expect_match(pages[["wuhan-guanggu-aidc"]], "excluded from the investment and compute totals", fixed = TRUE)
  expect_false(grepl("excluded from the investment and compute totals", wuhan, fixed = TRUE))
})

test_that("filing-graded facts are stated plainly, with no claimant voice over them", {
  page <- generate_pages()[["wuhan-guanggu-aidc"]]
  # A filing states the fact; it is not "上海证券报 reported" any more
  expect_match(page, "evidence-filing", fixed = TRUE)
  expect_false(grepl("上海证券报 reported:", page, fixed = TRUE))
  expect_match(page, "at least 25,000 PFLOPS planned (precision unstated)", fixed = TRUE)
  expect_match(page, "1225633028.PDF", fixed = TRUE)
  expect_match(page, "1220338072.PDF", fixed = TRUE)
})

test_that("the Hohhot field holds a present-tense figure, not one stated of a future state", {
  page <- generate_pages()[["hohhot-cmcc-aidc"]]
  # 人民日报, 6 Dec 2026, present tense. Not 内蒙古日报's 投运后 figures, which are
  # stated of the site after it enters operation and so are not installed capacity.
  expect_match(page, "人民日报 reported: more than 20,000 PFLOPS (precision unstated)", fixed = TRUE)
  expect_false(grepl("| 16,700 PFLOPS", page, fixed = TRUE))
  expect_false(grepl("| 6,700 PFLOPS", page, fixed = TRUE))
  # Both unrecorded figures are named in the narrative rather than dropped
  expect_match(page, "16,700 P is intelligent compute", fixed = TRUE)
  expect_match(page, "overstates this site's AI compute", fixed = TRUE)
  # The contract value published for the expansion is named and kept out of investment
  expect_match(page, "¥2.7 billion", fixed = TRUE)
  expect_match(page, "**Investment (as reported)** | Not disclosed", fixed = TRUE)
})

test_that("a published figure that is not installed compute is not rendered as an absence", {
  pages <- generate_pages()
  for (id in c("qingyang-ceec-park", "qingyang-cmcc-dc")) {
    page <- pages[[id]]
    expect_match(page, "No figure recorded as installed compute.", fixed = TRUE)
    expect_false(grepl("**Claimed compute** | Not disclosed", page, fixed = TRUE))
  }
  expect_match(pages[["qingyang-ceec-park"]], "60,000 PFLOPS, the peak", fixed = TRUE)
  expect_match(pages[["qingyang-cmcc-dc"]], "it can carry about 92,000 PFLOPS", fixed = TRUE)
  # A site that genuinely discloses nothing still says so
  f <- load_factories(testthat::test_path("../../data/factories.yml"))
  row <- f[f$id == "wuhan-aicc", ]
  row$claimed_flops_p <- NA_real_
  row$compute_no_figure_reason <- NA_character_
  expect_equal(factory_compute_html(row), "Not disclosed")
})

test_that("the same IT-load conversion is graded the same way wherever it is made", {
  f <- load_factories(testthat::test_path("../../data/factories.yml"))
  converted <- f[f$id %in% c("qingyang-unicom-aidc", "qingyang-ceec-park"), ]
  expect_equal(unique(converted$power_grade), "inferred")
  expect_true(all(grepl("IT load excludes cooling", converted$power_inference_note)))
})

test_that("the Qingyang figure is marked as the site's own, not the cluster's", {
  page <- generate_pages()[["qingyang-unicom-aidc"]]
  expect_match(page, "largest compute figure anywhere in this file", fixed = TRUE)
  expect_match(page, "306,000 P", fixed = TRUE)
  expect_match(page, "陇东报 reported: 120,000 PFLOPS planned (precision unstated)", fixed = TRUE)
})

test_that("a factory page links to its hub node, and says so when none is recorded", {
  pages <- generate_pages()
  expect_match(pages[["hohhot-cmcc-aidc"]],
               "[Inner Mongolia national hub node](../energy.html)", fixed = TRUE)
  expect_match(pages[["qingyang-unicom-aidc"]],
               "[Gansu national hub node](../energy.html)", fixed = TRUE)
  # A site with no hub sourced is not a site outside every hub
  expect_match(pages[["wuhan-aicc"]], "**Hub node** | Not recorded", fixed = TRUE)
})
