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
  record <- list(id = "a", sources = list(list(
    url = "https://epoch.ai/data/notable_ai_models.csv", date = "2026-01-02")))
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

report_record <- function() list(
  id = "a", last_verified = "2026-12-30",
  sources = list(list(url = "https://epoch.ai/publications/huaweis-roadmap-to-2031",
                      title = "Will Huawei catch up to Nvidia by 2030?",
                      author = "Venkat Somala", date = "2026-09-04")))

test_that("an Epoch AI report is cited by its author, as Epoch itself renders it", {
  # Epoch publishes a dataset and it publishes reports, and its own Cite box renders
  # them differently: the dataset as a work of the organisation, a report as
  #   Venkat Somala (2026), "Will Huawei catch up to Nvidia by 2030?". Published
  #   online at epoch.ai. Retrieved from '<url>' [online resource]. Accessed <date>.
  # Crediting the report as the dataset misattributes it under a licence whose one
  # condition is attribution. The string below is Epoch's, not this repo's invention.
  text <- epoch_attribution(list(report_record()))
  expect_match(text, paste0('Venkat Somala (2026), "Will Huawei catch up to Nvidia by ',
                            '2030?". Published online at epoch.ai. Retrieved from ',
                            "'https://epoch.ai/publications/huaweis-roadmap-to-2031' ",
                            "[online resource]. Accessed 30 Dec 2026."), fixed = TRUE)
  expect_false(grepl("Data on AI models", text, fixed = TRUE))
  # The access date is the day the entry was verified, not the day Epoch published
  expect_false(grepl("04 Sep 2026", text, fixed = TRUE))
  # A report with no author cannot be cited as Epoch cites one, so the build stops
  anon <- report_record()
  anon$sources[[1]]$author <- NULL
  expect_error(epoch_attribution(list(anon)), "cited by its author")
  # An Epoch dataset this repo has no citation for is not credited as the models one
  other <- list(id = "c", last_verified = "2026-12-30", sources = list(
    list(url = "https://epoch.ai/data/gpu-clusters.csv", date = "2026-12-29")))
  expect_error(epoch_attribution(list(other)), "Unrecognised Epoch AI dataset URL")
})

test_that("each work is credited once, with every date it was read on", {
  # A header that repeats the same dataset once per access date credits nobody
  # better and reads as two sources.
  reads <- lapply(c("2026-12-28", "2026-12-29"), function(d)
    list(id = d, sources = list(list(url = "https://epoch.ai/data/notable_ai_models.csv",
                                     date = d))))
  text <- epoch_attribution(reads)
  expect_equal(lengths(regmatches(text, gregexpr("Data on AI models", text)))[[1]], 1L)
  expect_match(text, "Accessed 28 Dec 2026, 29 Dec 2026.", fixed = TRUE)
  # Two different works are both credited, neither folded into the other
  both <- epoch_attribution(c(reads, list(report_record())))
  expect_match(both, "Data on AI models", fixed = TRUE)
  expect_match(both, "Venkat Somala (2026)", fixed = TRUE)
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

# ---- A grade beside an empty value would let a consumer manufacture a claim ----
# The validator rejects a claimant on a block whose value is null; these pin the
# second lock, on the files the exporter writes.

blank_fixture <- function() yaml_file(c(
  "models:",
  "  - id: a",
  "    name_en: A",
  "    release_date: {value: '2025-01-01', evidence_grade: press, claimant: Epoch AI}",
  "    params_total:",
  "      value: null",
  "      evidence_grade: press",
  "      note: No total is published; the card gives two figures.",
  "    trained_on: {value: null, evidence_grade: operator, note: The card names no part.}"
))

test_that("a grade and a claimant beside an empty value are blanked in the exports", {
  record <- export_records(blank_fixture(), "models", load_models)[[1]]
  expect_null(record$params_total_value)
  expect_null(record$params_total_evidence_grade)
  expect_null(record$trained_on_evidence_grade)
  # The note is what the entry does say, so it travels
  expect_match(record$params_total_note, "No total is published")
  # A stated value keeps its grade and its claimant
  expect_equal(record$release_date_evidence_grade, "press")
  expect_equal(record$release_date_claimant, "Epoch AI")
  row <- export_table(list(record))
  expect_true(is.na(row$params_total_evidence_grade))
  expect_equal(row$release_date_claimant, "Epoch AI")
})

test_that("a claimant left beside an empty value never reaches a row", {
  record <- list(id = "x", mass_production_date_value = NULL,
                 mass_production_date_evidence_grade = "press",
                 mass_production_date_claimant = "TMTPOST",
                 mass_production_date_note = "No date was published.")
  blanked <- blank_grades_on_null_value(record)
  expect_null(blanked$mass_production_date_evidence_grade)
  expect_null(blanked$mass_production_date_claimant)
  expect_match(blanked$mass_production_date_note, "No date")
})

test_that("the nested blanker clears a grade beside an empty value and nothing else", {
  nested <- list(id = "r",
                 designated_total = list(value = NULL, evidence_grade = "official",
                                         claimant = "MIIT", note = "none published"),
                 summary = list(value = "text", evidence_grade = "press", claimant = "Caixin"))
  out <- blank_nested_grades(nested)
  expect_null(out$designated_total$evidence_grade)
  expect_null(out$designated_total$claimant)
  expect_equal(out$designated_total$note, "none published")
  expect_equal(out$summary$claimant, "Caixin")
})

test_that("the register's own export path blanks, like the one export_records takes", {
  # R/export_data.R writes sixteen files: a CSV and a JSON for each of seven datasets,
  # and two for the MIIT register, which does not go through export_records. Rather
  # than grep the script, run both of the register's writers over a register that
  # states nothing and read what they produced.
  register <- list(id = "r", name_en = "R",
                   designated_total = list(value = NULL, evidence_grade = "official",
                                           claimant = "MIIT", note = "none published"),
                   directions = list(list(name_en = "D", count = 3)))
  row <- export_table(list(blank_grades_on_null_value(flatten_entry(register))))
  expect_true(is.na(row$designated_total_evidence_grade))
  expect_true(is.na(row$designated_total_claimant))
  expect_equal(row$designated_total_note, "none published")
  json <- jsonlite::toJSON(blank_nested_grades(register), auto_unbox = TRUE, null = "null")
  parsed <- jsonlite::fromJSON(json, simplifyVector = FALSE)
  expect_null(parsed$designated_total$evidence_grade)
  expect_null(parsed$designated_total$claimant)
  expect_equal(parsed$designated_total$note, "none published")
})

test_that("a named-key block whose every figure is empty loses its grade and claimant", {
  # The Siyuan 590 shipped specs_evidence_grade=press and specs_claimant=TrendForce
  # beside six empty figures: the same composition as a null value, in the shape the
  # `value` idiom does not cover.
  record <- list(id = "siyuan-590",
                 specs_peak_flops_p = NULL, specs_precision = "unspecified",
                 specs_memory_gb = NULL, specs_power_w = NULL,
                 specs_evidence_grade = "press", specs_claimant = "TrendForce",
                 specs_note = "Cambricon publishes none.")
  blanked <- blank_grades_on_null_value(record)
  expect_null(blanked$specs_evidence_grade)
  expect_null(blanked$specs_claimant)
  expect_equal(blanked$specs_note, "Cambricon publishes none.")
})

test_that("one figure present keeps the whole block's grade and claimant", {
  record <- list(id = "a", specs_peak_flops_p = 0.8, specs_memory_gb = NULL,
                 specs_evidence_grade = "press", specs_claimant = "Tom's Hardware")
  kept <- blank_grades_on_null_value(record)
  expect_equal(kept$specs_evidence_grade, "press")
  expect_equal(kept$specs_claimant, "Tom's Hardware")
})

test_that("zero, FALSE, an empty string and an empty list are stated, not empty", {
  # The validator reads each of these as a value, so the lock must too, or the two
  # disagree about what a block says.
  for (value in list(0, FALSE, "", list())) {
    record <- list(x_value = value, x_evidence_grade = "press", x_claimant = "C")
    kept <- blank_grades_on_null_value(record)
    expect_equal(kept$x_evidence_grade, "press")
    expect_equal(kept$x_claimant, "C")
  }
})

test_that("the nested blanker walks into sequences", {
  nested <- list(id = "m", benchmark_claims = list(
    list(benchmark = NULL, score = NULL, evidence_grade = "operator", claimant = "Lab"),
    list(benchmark = "MMLU", score = 84.3, evidence_grade = "operator", claimant = "Lab")))
  out <- blank_nested_grades(nested)
  expect_null(out$benchmark_claims[[1]]$claimant)
  expect_null(out$benchmark_claims[[1]]$evidence_grade)
  expect_equal(out$benchmark_claims[[2]]$claimant, "Lab")
})

test_that("an exported coordinate is the coordinate in the YAML, never a display value", {
  # china-semicon jitters its display coordinates and drops the jittered columns
  # from its exporter. This repo does not jitter: the map is separated by sourcing
  # better coordinates and by zooming, so the one coordinate in the file is both
  # what is drawn and what is published. This test is what keeps that true — if a
  # display offset is ever introduced, the exported figure must stay the record.
  raw <- yaml::read_yaml(testthat::test_path("../../data/factories.yml"))$factories
  records <- export_records(testthat::test_path("../../data/factories.yml"), "factories",
                            load_factories)
  table <- export_table(records)
  for (f in raw) {
    row <- table[table$id == f$id, ]
    expect_equal(as.numeric(row$location_lat), f$location$lat)
    expect_equal(as.numeric(row$location_lon), f$location$lon)
  }
})
