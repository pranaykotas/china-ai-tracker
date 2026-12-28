# R script to export the tracker's data as CSV and JSON downloads
# Run: Rscript R/export_data.R
#
# Writes to downloads/, which Quarto copies into the built site (see
# `resources` in _quarto.yml). One row per entry. Nested facts are flattened to
# prefixed columns, so every figure keeps its grade and claimant beside it.
source("R/helpers.R")
library(yaml)
library(jsonlite)

if (!dir.exists("downloads")) dir.create("downloads")

# ---- Helper: write a UTF-8 CSV (keeps Chinese names intact in Excel) ----
# DIVERGES from china-semicon: a missing value is written NA, not left blank,
# because a spreadsheet does arithmetic on a blank cell as though it were zero.
write_utf8_csv <- function(df, path) {
  # The BOM at the start tells Excel the file is UTF-8, so 中文 names
  # display correctly instead of as garbled characters.
  con <- file(path, open = "wb")
  writeBin(as.raw(c(0xEF, 0xBB, 0xBF)), con)
  close(con)
  suppressWarnings(write.table(df, path, sep = ",", row.names = FALSE, na = "NA",
                               append = TRUE, qmethod = "double", fileEncoding = "UTF-8"))
}

# ---- Helper: write a JSON file with a licence/attribution header ----
write_json_export <- function(records, key, path, third_party = NULL) {
  out <- list(
    licence = "CC BY 4.0 — https://creativecommons.org/licenses/by/4.0/",
    attribution = paste0("China AI Tracker, Takshashila Institution (", SITE_URL, ")"),
    exported = format(Sys.Date())
  )
  if (!is.null(third_party)) out$third_party <- third_party
  out[[key]] <- records
  # digits = NA keeps coordinates and small figures at full precision
  jsonlite::write_json(out, path, auto_unbox = TRUE, pretty = TRUE, null = "null", na = "null",
                       digits = NA)
}

datasets <- list(
  factories = load_factories,
  accelerators = load_accelerators,
  labs = load_labs,
  models = load_models,
  energy = load_energy,
  applications = load_applications
)

# The date the Epoch AI rows were retrieved, for its citation
epoch_accessed <- load_model_stats()$as_of

for (name in names(datasets)) {
  records <- export_records(file.path("data", paste0(name, ".yml")), name, datasets[[name]])
  table <- export_table(records)
  drawn <- vapply(records, uses_epoch, logical(1))
  credit <- NULL
  if (any(drawn)) {
    credit <- epoch_attribution(epoch_accessed)
    # A CSV has no header block, so the citation sits on each row that needs it
    table$third_party_attribution <- ifelse(drawn, credit, NA)
    records <- Map(function(r, d) c(r, list(third_party_attribution = if (d) credit)),
                   records, drawn)
  }
  write_utf8_csv(table, file.path("downloads", paste0(name, ".csv")))
  write_json_export(records, name, file.path("downloads", paste0(name, ".json")), credit)
  cat("Exported", nrow(table), name, "\n")
}
