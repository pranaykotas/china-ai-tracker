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
  path <- tempfile(fileext = ".csv")
  write.table(df, path, sep = ",", row.names = FALSE, na = "NA", qmethod = "double")
  expect_false(any(grepl(",,|,\"\"(,|$)", readLines(path))))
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

test_that("card claims name the kind of claimant", {
  expect_equal(card_claim("Status", "Operational", "press"), "Reported status: Operational")
  expect_equal(card_claim("Status", "Operational", "operator"), "Operator-stated status: Operational")
  expect_equal(card_claim("Status", "Operational", "official"), "Status: Operational")
  expect_equal(card_claim("Status", NA, "press"), "")
})
