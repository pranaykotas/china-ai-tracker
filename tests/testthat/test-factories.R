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

  expect_match(pages[["qingyang-unicom-aidc"]], "IT load excludes cooling", fixed = TRUE)
  expect_match(pages[["yangquan-baidu-aicc"]], "量子位 reported: ¥47.08亿元 planned", fixed = TRUE)
  expect_match(pages[["wuhan-guanggu-aidc"]], "excluded from the investment and compute totals", fixed = TRUE)
  expect_false(grepl("excluded from the investment and compute totals", wuhan, fixed = TRUE))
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
