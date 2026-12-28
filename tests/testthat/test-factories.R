# Tests for factory totals, claim rendering, boundary clipping and the page generator
source(testthat::test_path("../../R/helpers.R"))

test_that("totals exclude cancelled and idle factories", {
  df <- data.frame(id = c("a","b","c"),
                   status = c("Operational","Cancelled","Idle"),
                   investment_rmb_100m = c(100, 500, 300),
                   claimed_flops_p = c(1000, 5000, 2000))
  tot <- factory_totals(df)
  expect_equal(tot$investment_rmb_100m, 100)
  expect_equal(tot$claimed_flops_p, 1000)
  expect_equal(tot$count, 1)
})

test_that("each total carries how many in-scope entries disclose the figure", {
  df <- data.frame(status = c("Operational", "Under Construction", "Cancelled"),
                   investment_rmb_100m = c(47.08, NA, 25),
                   investment_usd_million = c(NA_real_, NA, NA),
                   claimed_flops_p = c(200, 300, 25000))
  tot <- factory_totals(df)
  expect_equal(tot$count, 2)
  expect_equal(tot$n_investment_rmb_100m, 1)
  expect_equal(tot$n_claimed_flops_p, 2)
  # No entry discloses dollars: that is unknown, not zero
  expect_equal(tot$n_investment_usd_million, 0)
  expect_true(is.na(tot$investment_usd_million))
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

test_that("territory China holds and India claims is cut out of the China polygon", {
  square <- function(x0, x1) sf::st_polygon(list(rbind(c(x0,0), c(x1,0), c(x1,1), c(x0,1), c(x0,0))))
  china <- sf::st_sf(id = 1, geometry = sf::st_sfc(square(0, 10), crs = 4326))
  disputed <- sf::st_sf(
    note_brk = c("Admin. by China; Claimed by India", "Admin. by China; Claimed by Vietnam"),
    geometry = sf::st_sfc(square(0, 2), square(8, 10), crs = 4326))
  clipped <- suppressMessages(clip_india_claims(china, disputed))
  expect_equal(unname(sf::st_bbox(clipped)[c("xmin", "xmax")]), c(2, 10))
  expect_error(clip_india_claims(china, disputed[2, ]), "disputed")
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
  expect_match(pages[["yangquan-baidu-aicc"]], "量子位 reported: ¥47.08亿元", fixed = TRUE)
  expect_match(pages[["wuhan-guanggu-aidc"]], "excluded from the investment and compute totals", fixed = TRUE)
  expect_false(grepl("excluded from the investment and compute totals", wuhan, fixed = TRUE))
})
