# Tests for maker links, accelerator claim rendering and the page generator
source(testthat::test_path("../../R/helpers.R"))

test_that("maker link points at china-semicon for domestic makers only", {
  expect_match(maker_link("hisilicon", NA, "HiSilicon"),
               "fabs-china\\.pranaykotas\\.com/design-firms/hisilicon\\.html")
  expect_equal(maker_link(NA, "Nvidia", "Nvidia"), "Nvidia")
})

real_chips <- function() load_accelerators(testthat::test_path("../../data/accelerators.yml"))

test_that("the index never puts a sparsity figure in the dense column", {
  table <- accelerator_index_table(real_chips())
  h800 <- table[grepl("accelerators/nvidia-h800.html", table$Name, fixed = TRUE), ]
  expect_false(grepl("1.513", h800$`Peak PFLOPS, dense`, fixed = TRUE))
  expect_match(h800$`Peak PFLOPS, with sparsity`, "Lenovo says: 1.513 PFLOPS", fixed = TRUE)
  expect_true(is.na(h800$dense_flops))
  expect_equal(h800$sparse_flops, 1.513)

  c910 <- table[grepl("accelerators/ascend-910c.html", table$Name, fixed = TRUE), ]
  # The source said "up to 800 TFLOPS"; the hedge travels with the figure
  expect_match(c910$`Peak PFLOPS, dense`,
               "Tom's Hardware reported: up to 0.8 PFLOPS (FP16)", fixed = TRUE)
  expect_true(is.na(c910$sparse_flops))
  expect_equal(c910$Origin, "Domestic")
  expect_match(c910$`Entry grade`, "evidence-press", fixed = TRUE)
})

test_that("the Ascend 950DT carries operator specs over a press foundry and no date", {
  chips <- real_chips()
  dt <- chips[chips$id == "ascend-950dt", ]
  # Huawei's architecture whitepaper publishes the compute, memory and interconnect,
  # so specs are operator. The foundry and node are Epoch AI's reading of
  # Huawei's supply chain, not Huawei's, so fabrication is press. No source read for
  # the entry states a volume-production date: an availability quarter, a cloud
  # launch month and an analyst's expectation are three other things. So only two of
  # the three key facts contribute a grade here, the null block being skipped, and
  # the weaker of those two sets the badge.
  expect_equal(dt$peak_flops_p, 1.034)
  expect_equal(dt$precision, "FP8")
  expect_false(dt$sparsity_enabled)
  expect_equal(dt$memory_gb, 144)
  expect_equal(dt$specs_grade, "operator")
  expect_equal(dt$fabrication_grade, "press")
  expect_equal(dt$foundry, "SMIC")
  expect_true(is.na(dt$mass_production_date))
  expect_equal(dt$entry_grade, "press")
  expect_equal(dt$maker_id, "hisilicon")
  expect_equal(dt$origin, "Domestic")
})

# ---- The generator, run on the real data in a throwaway directory ----
generate_accelerators <- function(models = NULL) {
  dir <- tempfile("site")
  dir.create(dir)
  file.copy(testthat::test_path(c("../../R", "../../data", "../../config")), dir,
            recursive = TRUE)
  if (!is.null(models)) writeLines(models, file.path(dir, "data", "models.yml"), useBytes = TRUE)
  old <- setwd(dir); on.exit(setwd(old))
  utils::capture.output(sys.source("R/generate_accelerator_pages.R", envir = new.env()))
  files <- list.files("accelerators", full.names = TRUE)
  setNames(lapply(files, function(f) paste(readLines(f, encoding = "UTF-8"), collapse = "\n")),
           sub("\\.qmd$", "", basename(files)))
}

test_that("generated accelerator pages voice claims and keep notes outside them", {
  pages <- generate_accelerators()
  expect_setequal(names(pages), real_chips()$id)

  c910 <- pages[["ascend-910c"]]
  expect_match(c910, "Tom's Hardware reported: up to 0.8 PFLOPS (FP16)", fixed = TRUE)
  expect_match(c910, "AI News reported: SMIC", fixed = TRUE)
  expect_match(c910, "Notebookcheck reported: TSMC has said", fixed = TRUE)
  expect_match(c910, "<strong>Tracker's note:</strong> From Notebookcheck, 3 October 2025", fixed = TRUE)
  expect_match(c910, "fabs-china.pranaykotas.com/design-firms/hisilicon.html", fixed = TRUE)
  expect_match(c910, "## Mass Production\n\nNo date recorded.\n\n<strong>Tracker's note:</strong>", fixed = TRUE)
  expect_false(grepl("sparsity", c910, fixed = TRUE))

  # A section that holds only foundry history is not headed as an export control
  expect_match(pages[["ascend-910"]], "## Foundry History", fixed = TRUE)
  expect_false(grepl("## Export Control", pages[["ascend-910"]], fixed = TRUE))
  expect_match(c910, "## Export Control", fixed = TRUE)
  expect_false(grepl("built on them", paste(unlist(pages), collapse = "\n"), fixed = TRUE))

  # The inferred factory link carries its derivation
  expect_match(pages[["ascend-910"]], "/factories/wuhan-aicc.html", fixed = TRUE)
  expect_match(pages[["ascend-910"]], "so the SKU follows from the system name", fixed = TRUE)
  # models.yml exists now, so the empty-dataset wording is gone; the first-generation
  # 910 is simply not named by any release in it
  expect_match(pages[["ascend-910"]], "No model in this tracker is recorded", fixed = TRUE)

  # The join DeepSeek's change log made possible, rendered from the chip's side
  dt <- pages[["ascend-950dt"]]
  expect_match(dt, "DeepSeek says: [DeepSeek-V4.1-Flash](../models/deepseek-v4-1-flash.html)",
               fixed = TRUE)
  expect_match(dt, "## Mass Production\n\nNo date recorded.", fixed = TRUE)
  # The capacity carries its hedge because Huawei lists a 96 GB configuration too.
  # The architecture whitepaper replaced the old roadmap-only, as-announced specs.
  expect_match(dt, "Huawei says: up to 144 GB of HiZQ 2.0 HBM", fixed = TRUE)
  expect_match(dt, "Huawei says: up to 1.034 PFLOPS (FP8)", fixed = TRUE)
  expect_false(grepl("as announced", dt, fixed = TRUE))
  expect_match(dt, "Epoch AI reported: SMIC", fixed = TRUE)

  h800 <- pages[["nvidia-h800"]]
  expect_match(h800, "Not comparable with dense figures", fixed = TRUE)
  expect_match(h800, "Lenovo says: 1.513 PFLOPS (FP16, with structural sparsity enabled)", fixed = TRUE)
  expect_match(h800, "does not mean the part is on sale in China", fixed = TRUE)
  expect_false(grepl("design-firms", h800, fixed = TRUE))
  expect_false(grepl("**Chinese name:**", h800, fixed = TRUE))
})

test_that("a peak figure keeps its source's hedge and loses nothing without one", {
  chips <- real_chips()
  hedged <- chips[chips$id == "ascend-910c", ]
  expect_equal(hedged$specs_qualifier, "up to")
  expect_match(accelerator_peak_html(hedged), "reported: up to 0.8 PFLOPS (FP16)", fixed = TRUE)
  plain <- chips[chips$id == "nvidia-h20", ]
  expect_true(is.na(plain$specs_qualifier))
  expect_match(accelerator_peak_html(plain), "reported: 0.148 PFLOPS (FP16)", fixed = TRUE)
})

test_that("a part with no fabrication block or export status says so", {
  pages <- generate_accelerators()
  expect_match(pages[["nvidia-h800"]], "No foundry or process node is recorded", fixed = TRUE)
  expect_match(pages[["nvidia-h20"]], "inferring one from the Hopper architecture", fixed = TRUE)
  expect_match(pages[["mtt-s4000"]], "No export control status is recorded", fixed = TRUE)
  expect_false(grepl("\\bNA\\b", paste(unlist(pages), collapse = "\n")))
})

test_that("models trained on a part are listed in their claimant's voice", {
  pages <- generate_accelerators(c(
    "models:",
    "  - id: test-model",
    "    name_en: Test Model",
    "    developer_id: test-lab",
    "    trained_on: {value: [nvidia-h800], evidence_grade: operator, claimant: Test Lab}"
  ))
  expect_match(pages[["nvidia-h800"]], "Test Lab says: [Test Model](../models/test-model.html)", fixed = TRUE)
  expect_false(grepl("Test Model", pages[["nvidia-h20"]], fixed = TRUE))
  expect_match(pages[["nvidia-h20"]], "No model in this tracker is recorded", fixed = TRUE)
})
