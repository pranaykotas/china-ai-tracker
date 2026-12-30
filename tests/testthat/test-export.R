# Tests for the download exports (R/helpers.R, "Downloads" section)
source(testthat::test_path("../../R/helpers.R"))

yaml_file <- function(lines) {
  path <- tempfile(fileext = ".yml")
  writeLines(lines, path)
  path
}

fixture <- function() yaml_file(c(
  "models:",
  "  - id: a",
  "    name_en: A",
  "    release_date: {value: '2025-01-01', evidence_grade: press, claimant: Epoch AI}",
  "    params_total: {value: 7, evidence_grade: operator, claimant: A Lab}",
  "  - id: b",
  "    name_en: B",
  "    release_date: null",
  "    params_total: {value: null, evidence_grade: press}",
  "    channels: [API]",
  "  - id: c",
  "    name_en: C",
  "    release_date: '2025-02-02'",
  "    sources:",
  "      - {url: 'https://epoch.ai/x', title: T}"
))

test_that("one record per entry, all with the same columns and the entry grade", {
  records <- export_records(fixture(), "models", load_models)
  expect_length(records, 3)
  expect_equal(names(records[[1]]), names(records[[2]]))
  expect_equal(records[[1]]$entry_grade, "press")
  expect_null(records[[3]]$entry_grade)
})

test_that("claim blocks flatten with their grade and claimant; bare values join the same column", {
  records <- export_records(fixture(), "models", load_models)
  expect_equal(records[[1]]$release_date_claimant, "Epoch AI")
  expect_equal(records[[3]]$release_date_value, "2025-02-02")
  expect_false("release_date" %in% names(records[[1]]))
})

test_that("an absent figure stays null in the table, never zero or blank", {
  df <- export_table(export_records(fixture(), "models", load_models))
  expect_true(is.numeric(df$params_total_value))
  expect_equal(df$params_total_value, c(7, NA, NA))
})

# The writers live in R/export_data.R, which exports everything when sourced, so
# only its function definitions are evaluated here
for (expr in parse(testthat::test_path("../../R/export_data.R"))) {
  if (is.call(expr) && identical(expr[[1]], as.name("<-")) &&
      is.call(expr[[3]]) && identical(expr[[3]][[1]], as.name("function"))) eval(expr)
}

test_that("the CSV writer marks missing values NA, keeps Chinese names and quotes commas", {
  path <- tempfile(fileext = ".csv")
  write_utf8_csv(data.frame(name = 'A, "B" 武汉', n = NA_real_), path)
  expect_equal(readBin(path, "raw", 3), as.raw(c(0xEF, 0xBB, 0xBF)))
  back <- read.csv(path, fileEncoding = "UTF-8-BOM", encoding = "UTF-8")
  expect_equal(back$name, 'A, "B" 武汉')
  expect_true(is.na(back$n))
  expect_match(readLines(path, encoding = "UTF-8")[2], ",NA$")
})

test_that("the JSON writer keeps null as null and figures at full precision", {
  path <- tempfile(fileext = ".json")
  write_json_export(list(list(a = NULL, b = NA, c = 30.592812)), "rows", path)
  text <- paste(readLines(path), collapse = " ")
  expect_match(text, '"a": null')
  expect_match(text, '"b": null')
  expect_match(text, "30.592812")
})

test_that("a list of records becomes a JSON cell that keeps claimants and nulls", {
  cell <- export_cell(list(list(score = NULL, claimant = "A Lab")))
  expect_equal(cell, '[{"score":null,"claimant":"A Lab"}]')
})

test_that("an empty dataset exports as an empty table", {
  path <- yaml_file("models: []")
  records <- export_records(path, "models", load_models)
  expect_length(records, 0)
  expect_equal(nrow(export_table(records)), 0)
})

test_that("the citation carries Epoch AI's wording and the date its source was read", {
  record <- list(id = "a", sources = list(list(url = "https://epoch.ai/data/notable.csv",
                                               date = "2026-01-02")))
  text <- epoch_attribution(list(record))
  expect_match(text, "Epoch AI, 'Data on AI models'. Published online at epoch.ai.", fixed = TRUE)
  expect_match(text, "Accessed 02 Jan 2026.", fixed = TRUE)
  expect_match(text, "CC BY 4.0", fixed = TRUE)
  expect_error(epoch_attribution(list(list(id = "b", sources = list()))),
               "no epoch.ai source")
  expect_error(epoch_attribution(list(list(id = "c", sources = list(
                 list(url = "https://epoch.ai/data/x.csv"))))),
               "undated epoch.ai source")
})

test_that("an Epoch AI report is credited as a report, not as the models dataset", {
  # Epoch publishes a dataset and it publishes reports. Citing a report as 'Data on
  # AI models', with its publication date relabelled "Accessed", misattributes the
  # work under a licence whose one condition is attribution. The Ascend 950DT entry
  # is the first in this repo to cite a report, and it found the bug.
  report <- list(id = "a", sources = list(list(
    url = "https://epoch.ai/publications/huaweis-roadmap-to-2031",
    title = "Will Huawei catch up to Nvidia by 2030? (report, Epoch AI)",
    date = "2026-09-04")))
  text <- epoch_attribution(list(report))
  expect_match(text, "Epoch AI, 'Will Huawei catch up to Nvidia by 2030?'", fixed = TRUE)
  expect_match(text, "epoch.ai/publications/huaweis-roadmap-to-2031'. Published 04 Sep 2026.",
               fixed = TRUE)
  expect_false(grepl("Data on AI models", text, fixed = TRUE))
  expect_false(grepl("Accessed", text, fixed = TRUE))
  # Both works cited at once are credited separately, neither folded into the other
  dataset <- list(id = "b", sources = list(list(url = "https://epoch.ai/data/notable.csv",
                                                date = "2026-12-29")))
  both <- epoch_attribution(list(report, dataset))
  expect_match(both, "Data on AI models", fixed = TRUE)
  expect_match(both, "Will Huawei catch up to Nvidia by 2030?", fixed = TRUE)
})

test_that("a one-item sequence stays an array", {
  records <- export_records(fixture(), "models", load_models)
  expect_true(is.list(records[[2]]$channels))
})

test_that("Epoch AI's citation is added to exactly the rows that draw on it", {
  records <- export_records(fixture(), "models", load_models)
  drawn <- vapply(records, uses_epoch, logical(1))
  expect_equal(drawn, c(TRUE, FALSE, TRUE))
})

test_that("card claims name the claimant", {
  expect_equal(card_claim("Release date", "April 2025", "press", "Epoch AI"),
               "Epoch AI reported release date: April 2025")
  expect_equal(card_claim("Weights", "Open", "operator", "A Lab"), "A Lab says weights: Open")
  expect_equal(card_claim("Status", "Operational", "official"), "Status: Operational")
  expect_equal(card_claim("Status", NA, "press"), "")
  expect_error(card_claim("Status", "Operational", "press"), "needs a claimant")
})
