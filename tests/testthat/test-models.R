# Tests for the lab and model datasets, their generators and the cadence chart
source(testthat::test_path("../../R/helpers.R"))
library(ggplot2)

# Write a throwaway YAML file for loader tests
yaml_file <- function(lines) {
  path <- tempfile(fileext = ".yml")
  writeLines(lines, path)
  path
}

seed_models <- load_models(testthat::test_path("../../data/models.yml"))
seed_labs <- load_labs(testthat::test_path("../../data/labs.yml"))
seed_accelerators <- load_accelerators(testthat::test_path("../../data/accelerators.yml"))

test_that("cadence plot shades releases by silicon origin", {
  p <- model_cadence_plot(seed_models, seed_accelerators)
  expect_s3_class(p, "ggplot")
  expect_true("origin" %in% names(p$data))
  expect_true("Not disclosed" %in% levels(p$data$origin))
})

test_that("the cadence chart carries all three shades the seed data supports", {
  p <- model_cadence_plot(seed_models, seed_accelerators, seed_labs)
  present <- unique(as.character(p$data$origin))
  expect_true(all(c("Domestic", "Foreign", "Not disclosed") %in% present))
  # The y axis reads as lab names once labs are supplied, and ids without them
  expect_true("DeepSeek" %in% p$data$lab)
  expect_true("deepseek" %in% model_cadence_plot(seed_models, seed_accelerators)$data$lab)
  # The caption states how many releases disclose nothing, so grey is never read
  # as a finding about the chips
  expect_match(p$labels$caption, "disclose no training hardware")
})

test_that("silicon origin is Not disclosed when trained_on is empty or unresolvable", {
  chips <- seed_accelerators
  models <- load_models(yaml_file(c(
    "models:",
    "  - id: a",
    "  - id: b", "    trained_on: [nvidia-h800]",
    "  - id: c", "    trained_on: [ascend-910c]",
    "  - id: d", "    trained_on: [nvidia-h800, ascend-910c]")))
  expect_equal(as.character(model_silicon_origin(models, chips)),
               c("Not disclosed", "Foreign", "Domestic", "Domestic and foreign"))
})

test_that("a disclosure naming both origins shades as both when only one resolves", {
  # The defect this pins: DeepSeek said V4.1-Flash was "jointly trained on NVIDIA and
  # Ascend 950DT GPUs". The 950DT resolves, the bare word NVIDIA names no SKU, and
  # reading the shade off trained_on alone painted the point "Domestic" — the chart
  # contradicting the developer on the strength of a gap in accelerators.yml.
  chips <- seed_accelerators
  models <- load_models(yaml_file(c(
    "models:",
    "  - id: a",
    "    trained_on:",
    "      value: [ascend-910c]",
    "      unresolved_origins: [Foreign]",
    "      evidence_grade: operator",
    "      claimant: Test Lab",
    "      note: Named a foreign part without a SKU.",
    "  - id: b",
    "    trained_on:",
    "      value: []",
    "      unresolved_origins: [Domestic]",
    "      evidence_grade: press",
    "      claimant: Test Wire",
    "      note: Named a domestic part this register does not carry.",
    "  - id: c", "    trained_on: [ascend-910c]")))
  expect_equal(as.character(model_silicon_origin(models, chips)),
               c("Domestic and foreign", "Domestic", "Domestic"))
  # And on the real data: the release whose disclosure names both is shaded both, and
  # the domestic count the Models page prints does not absorb it.
  origin <- model_silicon_origin(seed_models, seed_accelerators)
  expect_equal(as.character(origin[seed_models$id == "deepseek-v4-1-flash"]),
               "Domestic and foreign")
  # The point is that the both-silicon release is not absorbed into the domestic
  # bucket, not how many domestic releases there happen to be. A literal count here
  # failed the moment a new domestic-trained model was entered, which is a fact about
  # the data and not a property of model_silicon_origin.
  expect_false(as.character(origin[seed_models$id == "deepseek-v4-1-flash"]) == "Domestic")
  expect_gte(sum(origin == "Domestic"), 2L)
  expect_equal(sum(origin == "Domestic and foreign"), 1L)
  expect_true("Domestic and foreign" %in%
                as.character(model_cadence_plot(seed_models, seed_accelerators)$data$origin))
})

# ---- The seed datasets ----

test_that("the lab seed data loads with the expected grades", {
  # A lower bound, not a fixed count: entering a lab must not break a test about grades.
  expect_gte(nrow(seed_labs), 12)
  grades <- setNames(seed_labs$entry_grade, seed_labs$id)
  # An entry grade is the weakest of the entry's key facts, never the strongest and never
  # hard-coded. DeepSeek is the case that proves it: its compute_disclosed is `operator`,
  # straight from the V3 technical report and the API change log, and the entry still
  # grades `press`, because the funding and valuation blocks Caixin supports are weaker
  # and a weaker key fact pulls the whole entry down. Before those two blocks were
  # sourced the entry graded `operator` off the same compute disclosure, so this line
  # moving from "operator" to "press" on new evidence is the rule working.
  expect_equal(grades[["deepseek"]], "press")
  # Z.ai is the file's only filing-graded lab, and it got there by losing a figure
  # rather than gaining one. Its funding and compute_disclosed both come from HKEX
  # filings; its valuation block states no value, because the January debut price went
  # stale and nobody published a replacement. A block that states nothing is skipped
  # when the entry grade is computed, so two filing-grade key facts decide it. Had the
  # implied ~US$44bn been entered as an `inferred` value instead, this entry would grade
  # `inferred` — weaker than before, on strictly better evidence.
  expect_equal(grades[["zai"]], "filing")
  # Nothing is sourced for Alibaba's Qwen, so it is not graded — never defaulted upward.
  # The assertion is about the absence of a default, not about which labs happen to be
  # unsourced: ModelBest sat here until its funding and valuation were sourced, at which
  # point it started grading `press`, which is the same rule working in the other
  # direction.
  expect_true(is.na(grades[["alibaba-qwen"]]))
  expect_equal(grades[["modelbest"]], "press")
  expect_equal(seed_labs$compute_accelerators[[which(seed_labs$id == "xingchen-agi-lab")]],
               "ascend-910c")
})

test_that("the model seed data loads with its graded blocks and Epoch join keys", {
  # A lower bound, not a fixed count: this test is about the shape of the loaded
  # columns and the Epoch join keys, and entering a model must not fail it.
  expect_gte(nrow(seed_models), 30)
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  expect_equal(by_id("params_total", "deepseek-v3"), 671)
  expect_equal(by_id("params_active", "kimi-k2"), 32)
  expect_equal(by_id("epoch_model_name", "deepseek-v3"), "DeepSeek-V3")
  expect_true(is.na(by_id("epoch_model_name", "xing4-1-preview")))
  # A params block with a null value states nothing and leaves no figure behind
  expect_true(is.na(by_id("params_total", "glm-image")))
  expect_equal(seed_models$trained_on[[which(seed_models$id == "xing4-1-preview")]],
               "ascend-910c")
  expect_length(seed_models$trained_on[[which(seed_models$id == "glm-image")]], 0)
})

# ---- The three entry-grade cases the December 2026 expansion introduced ----
# Each pins a behaviour of entry_grade(), not a count, so a later data edit that
# changed the reasoning would fail here rather than pass quietly.

test_that("a trained_on block that states no value feeds no grade into the entry", {
  grades <- setNames(seed_models$entry_grade, seed_models$id)
  # LongCat-2.0: weights and both parameter counts are operator, the release date is
  # press, and trained_on is an explicit null graded press. The null states nothing,
  # so the entry grade is the release date's press and not the trained_on block's.
  expect_length(seed_models$trained_on[[which(seed_models$id == "longcat-2-0")]], 0)
  expect_equal(grades[["longcat-2-0"]], "press")
})

test_that("one press-graded key fact outweighs three operator ones", {
  grades <- setNames(seed_models$entry_grade, seed_models$id)
  # TeleChat3: release date, weights and parameters are all operator; only the
  # Ascend 910B link is press, and the entry grade is the weakest, never the mode.
  expect_equal(seed_models$trained_on[[which(seed_models$id == "telechat3-105b")]],
               "ascend-910b")
  expect_equal(seed_models$trained_on_grade[seed_models$id == "telechat3-105b"], "press")
  expect_equal(grades[["telechat3-105b"]], "press")
})

test_that("Hy4.1 flash carries a release date, so its badge is earned and not skipped", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # The date comes from the Hugging Face repository, graded operator, because
  # Tencent's card states none. An absent date would be skipped by entry_grade()
  # and would leave the least documented release in the register wearing the
  # strongest badge on the page.
  expect_equal(format(by_id("release_date", "hy4-1-flash"), "%Y-%m-%d"), "2026-12-22")
  expect_equal(by_id("release_date_grade", "hy4-1-flash"), "operator")
  expect_equal(by_id("release_date_claimant", "hy4-1-flash"), "Hugging Face")
  expect_equal(seed_models$entry_grade[seed_models$id == "hy4-1-flash"], "operator")
})

# ---- The two grading cases the GLM-5 and DeepSeek-V4.1 additions introduced ----

test_that("a parameter count nobody but Epoch AI states drags the entry down to press", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # GLM-5.3: Z.ai dated the release and wrote the licence, so both are operator, and
  # trained_on states nothing. The only parameter figure anywhere is Epoch AI's, read
  # off the card's "same base model as GLM-5.2" line, so params_total is press — and
  # one press key fact sets the entry grade however strong the other three are.
  expect_equal(by_id("params_total", "glm-5-3"), 744)
  expect_equal(by_id("params_total_grade", "glm-5-3"), "press")
  expect_equal(by_id("release_date_grade", "glm-5-3"), "operator")
  expect_equal(by_id("entry_grade", "glm-5-3"), "press")
})

test_that("a two-part disclosure joins the half that names a SKU and no more", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # DeepSeek-V4.1-Flash: the change log says the run used "NVIDIA and Ascend 950DT
  # GPUs". The register now carries ascend-950dt, so that half joins. "NVIDIA" names
  # no SKU, so no Nvidia id may appear here however obvious a guess looks — the list
  # is exactly one long, and the missing half lives in the note.
  expect_equal(seed_models$trained_on[[which(seed_models$id == "deepseek-v4-1-flash")]],
               "ascend-950dt")
  expect_equal(by_id("trained_on_grade", "deepseek-v4-1-flash"), "operator")
  expect_equal(by_id("entry_grade", "deepseek-v4-1-flash"), "operator")
  # The lab-level disclosure carries both links it can: two models, two years apart.
  expect_equal(seed_labs$compute_accelerators[[which(seed_labs$id == "deepseek")]],
               c("nvidia-h800", "ascend-950dt"))
})

test_that("a parameter total this tracker summed itself is inferred, not operator", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # GLM-5.4: Z.ai states no total, so 754 is this tracker's sum over the published
  # safetensors files. It is a count of unique stored weights, not effective depth.
  # Grading it operator would put words in Z.ai's mouth on the page, and Epoch AI's
  # identical sum for GLM-5.1 is press, so this cannot stand stronger than inferred.
  # The entry grade follows the weakest key fact wherever that lands: a grade is not
  # a quality score, and nothing here may be graded upward to flatter the entry.
  expect_equal(by_id("params_total", "glm-5-4"), 754)
  expect_equal(by_id("params_total_grade", "glm-5-4"), "inferred")
  expect_equal(by_id("weights_grade", "glm-5-4"), "operator")
  expect_equal(by_id("release_date_grade", "glm-5-4"), "operator")
  expect_equal(by_id("entry_grade", "glm-5-4"), "inferred")
})

# ---- The grading cases the GLM-4.6/4.7 and GLM-5.1/5.2/5.3-Flash additions introduced ----

test_that("GLM-4.6 and GLM-4.7 fall to press on a parameter count only Epoch AI states", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # Z.ai published a total for GLM-4.5 and for nothing between it and GLM-5. Both
  # bridge releases take Epoch AI's figure, so both are press however strong their
  # dates and licences are — Z.ai dated each one on its own release-notes page.
  for (id in c("glm-4-6", "glm-4-7")) {
    expect_equal(by_id("params_total_grade", id), "press", info = id)
    expect_equal(by_id("params_total_claimant", id), "Epoch AI", info = id)
    expect_equal(by_id("release_date_grade", id), "operator", info = id)
    expect_equal(by_id("weights_grade", id), "operator", info = id)
    expect_equal(by_id("entry_grade", id), "press", info = id)
  }
  expect_equal(by_id("params_total", "glm-4-6"), 357)
  expect_equal(by_id("params_total", "glm-4-7"), 358)
  # GLM-4.5's own total is Z.ai's; it reaches press by its Epoch-supplied date instead
  expect_equal(by_id("params_total_grade", "glm-4-5"), "operator")
  expect_equal(by_id("release_date_grade", "glm-4-5"), "press")
})

test_that("GLM-5.2 joins no Epoch row yet still takes Epoch AI's figure", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # Epoch AI carries no GLM-5.2 row, so epoch_model_name is null and the Epoch join
  # must not resolve. The 744 comes from the parameters note on Epoch's GLM-5.3 row,
  # which is still a published third-party figure and still press — never operator,
  # because Z.ai states no total, and never inferred, because this tracker did not
  # sum it.
  expect_true(is.na(by_id("epoch_model_name", "glm-5-2")))
  expect_equal(by_id("params_total", "glm-5-2"), 744)
  expect_equal(by_id("params_total_grade", "glm-5-2"), "press")
  expect_equal(by_id("params_total_claimant", "glm-5-2"), "Epoch AI")
  expect_equal(by_id("entry_grade", "glm-5-2"), "press")
  # GLM-5.1 takes Epoch's file sum, which is a different method on the same line
  expect_equal(by_id("params_total", "glm-5-1"), 754)
  expect_equal(by_id("params_total_grade", "glm-5-1"), "press")
})

test_that("GLM-5.3-Flash is its own entry and the only post-GLM-5 Z.ai total Z.ai states", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # It is not a faster GLM-5.3: a different parameter count that Z.ai publishes
  # itself, a different modality, and plain MIT where GLM-5.3 carries a revenue
  # trigger. Recording it inside glm-5-3 would have lost all three.
  expect_equal(by_id("params_total", "glm-5-3-flash"), 320)
  expect_equal(by_id("params_total_grade", "glm-5-3-flash"), "operator")
  expect_equal(by_id("modality", "glm-5-3-flash"), "Vision-Language")
  expect_equal(by_id("weights_licence", "glm-5-3-flash"), "MIT")
  expect_equal(by_id("weights", "glm-5-3-flash"), "Open")
  expect_equal(by_id("weights_licence", "glm-5-3"), "GLM-5.3 License")
  expect_equal(by_id("weights", "glm-5-3"), "Open-with-restrictions")
  expect_equal(by_id("entry_grade", "glm-5-3-flash"), "operator")
  # Of the Z.ai releases after GLM-5, this is the only operator-graded total
  later <- seed_models[seed_models$developer_id == "zai" &
                         seed_models$release_date > as.Date("2026-02-12"), ]
  expect_equal(later$id[later$params_total_grade == "operator"], "glm-5-3-flash")
})

test_that("Z.ai's line is complete between GLM-4.5 and GLM-5.4", {
  zai <- seed_models[seed_models$developer_id == "zai", ]
  expect_equal(zai$id[order(zai$release_date)],
               c("glm-4-5", "glm-4-6", "glm-4-7", "glm-image", "glm-5", "glm-5-1",
                 "glm-5-2", "glm-5-3", "glm-5-3-flash", "glm-5-4"))
  # Every GLM release carries a licence; none is left unnamed
  expect_true(all(nzchar(zai$weights_licence)))
})

test_that("GLM-5's hardware note names the silicon its own launch post names", {
  by_id <- function(col, id) seed_models[[col]][seed_models$id == id]
  # The post lists seven non-Nvidia vendors it supports deploying on. trained_on stays
  # null because that is a serving claim, but the note may not pass over the sentence
  # in silence: an absence is a claim, and the register carries parts from five of the
  # seven. A future edit that trims the note back to "inference frameworks" fails here.
  note <- by_id("trained_on_note", "glm-5")
  for (vendor in c("Huawei Ascend", "Moore Threads", "Cambricon", "Kunlun Chip",
                   "MetaX", "Enflame", "Hygon")) {
    expect_match(note, vendor, fixed = TRUE, info = vendor)
  }
  expect_length(seed_models$trained_on[[which(seed_models$id == "glm-5")]], 0)
})

test_that("a release is listed on ModelScope only where its own launch post says so", {
  has_ms <- function(id) "ModelScope" %in%
    seed_models$channels[[which(seed_models$id == id)]]
  # Z.ai's posts for these five name HuggingFace and ModelScope together
  for (id in c("glm-4-6", "glm-4-7", "glm-5", "glm-5-1", "glm-5-2")) {
    expect_true(has_ms(id), info = id)
  }
  # GLM-5.3-Flash's post names HuggingFace alone, so no ModelScope channel is claimed
  expect_false(has_ms("glm-5-3-flash"))
})

test_that("every benchmark claim in the dataset names its claimant and is graded as a claim", {
  claims <- unlist(seed_models$benchmark_claims, recursive = FALSE)
  expect_gt(length(claims), 0)
  for (claim in claims) {
    expect_true(claim$evidence_grade %in% c("operator", "press"), info = claim$benchmark)
    expect_true(nzchar(claim$claimant %||% ""), info = claim$benchmark)
  }
})

# ---- The generators, run on the real data in a throwaway directory ----

generate_pages <- function() {
  dir <- tempfile("site")
  dir.create(dir)
  file.copy(testthat::test_path(c("../../R", "../../data", "../../config")), dir,
            recursive = TRUE)
  old <- setwd(dir); on.exit(setwd(old))
  for (script in c("R/generate_lab_pages.R", "R/generate_model_pages.R")) {
    utils::capture.output(sys.source(script, envir = new.env()))
  }
  read_dir <- function(d) {
    files <- list.files(d, full.names = TRUE)
    setNames(lapply(files, function(f) paste(readLines(f, encoding = "UTF-8"), collapse = "\n")),
             sub("\\.qmd$", "", basename(files)))
  }
  list(labs = read_dir("labs"), models = read_dir("models"))
}

test_that("generated model pages voice every claim and keep notes outside them", {
  pages <- generate_pages()$models
  expect_setequal(names(pages), seed_models$id)

  v3 <- pages[["deepseek-v3"]]
  expect_match(v3, 'DeepSeek says: <a href="../accelerators/nvidia-h800.html">H800</a>', fixed = TRUE)
  expect_match(v3, "DeepSeek says: MMLU (EM): 88.5", fixed = TRUE)
  expect_match(v3, "Epoch AI reported: 24 December 2024", fixed = TRUE)
  expect_match(v3, "<strong>Tracker's note:</strong> The technical report states", fixed = TRUE)
  expect_match(v3, "`DeepSeek-V3`", fixed = TRUE)

  # An undisclosed training run says so, and is never filled in from what is likely
  r1 <- pages[["deepseek-r1"]]
  expect_match(r1, "absence of evidence about the hardware, not a finding about it",
               fixed = TRUE)
  expect_false(grepl("H800", r1, fixed = TRUE))
  # R1 has an Epoch row, so the page joins rather than reporting a gap
  expect_match(r1, "`DeepSeek-R1`", fixed = TRUE)

  expect_match(pages[["minicpm4-8b"]], "Epoch AI carries no row", fixed = TRUE)
  expect_match(pages[["xing4-1-preview"]],
               paste0("Xingchen AGI Lab says: ",
                      '<a href="../accelerators/ascend-910c.html">Ascend 910C</a>'),
               fixed = TRUE)
  expect_match(pages[["glm-4-5"]], "<strong>Tracker's note:</strong> Z.ai publishes this one score",
               fixed = TRUE)
  expect_false(grepl("\\bNA\\b", paste(unlist(pages), collapse = "\n")))
})

test_that("generated lab pages link releases and say when nothing is sourced", {
  pages <- generate_pages()$labs
  expect_setequal(names(pages), seed_labs$id)

  expect_match(pages[["deepseek"]], "[DeepSeek-V3](../models/deepseek-v3.html)", fixed = TRUE)
  expect_match(pages[["deepseek"]], "DeepSeek says: DeepSeek-V3 was trained on a cluster",
               fixed = TRUE)
  expect_match(pages[["xingchen-agi-lab"]],
               "[Ascend 910C](../accelerators/ascend-910c.html)", fixed = TRUE)
  # No "<claimant> reported:" line over a null valuation. The block keeps its grade to
  # mark how strong the evidence on the question is, and carries no claimant, so the
  # page must not compose an attribution out of an absence.
  expect_false(grepl("Caixin reported:", pages[["zai"]], fixed = TRUE))
  expect_match(pages[["zai"]], "No current valuation is recorded", fixed = TRUE)
  expect_match(pages[["zai"]], "none this tracker can resolve to a SKU", fixed = TRUE)
  expect_match(pages[["alibaba-qwen"]], "Nobody has sourced this", fixed = TRUE)
  expect_match(pages[["alibaba-qwen"]], "disclosed nothing about the silicon", fixed = TRUE)
  # A compute block that states no value still carries its note, and the note is usually
  # the substance. Qwen has no note and gets the canned line alone; MiniMax's filing
  # explains the absence, and that explanation must reach the page. compute_section()
  # used to return early on a null value, so a sourced absence and an unexamined one
  # rendered identically.
  expect_false(grepl("Tracker's note", pages[["alibaba-qwen"]], fixed = TRUE))
  expect_match(pages[["minimax"]], "disclosed nothing about the silicon", fixed = TRUE)
  expect_match(pages[["minimax"]], "cloud services expenses", fixed = TRUE)
  expect_false(grepl("\\bNA\\b", paste(unlist(pages), collapse = "\n")))
})

test_that("a note on a graded fact travels with the figure onto the page", {
  pages <- generate_pages()$models

  # A licence that is not uniform and a parameter count the developer never totalled
  # are only visible to a reader if the note is rendered
  image <- pages[["glm-image"]]
  expect_match(image, "**Tracker's note on the weights:** The model card releases the overall model under MIT but keeps the VQ tokenizer",
               fixed = TRUE)
  expect_match(image, "**Tracker's note on the parameter counts:** The model card describes a 9-billion-parameter",
               fixed = TRUE)
  expect_match(image, "**Tracker's note on the release date:** Global Times reported",
               fixed = TRUE)

  expect_match(pages[["deepseek-v3"]],
               "**Tracker's note on the weights:** The model card licenses the code repository under MIT",
               fixed = TRUE)
  expect_match(pages[["kimi-k2"]],
               "**Tracker's note on the weights:** Moonshot states that both the code repository",
               fixed = TRUE)
  # A fact with no note renders no note line for it: GLM-4.5's weights block carries
  # none, and its release-date block does
  expect_false(grepl("Tracker's note on the weights", pages[["glm-4-5"]], fixed = TRUE))
  expect_match(pages[["glm-4-5"]], "**Tracker's note on the release date:** Epoch AI",
               fixed = TRUE)
})

test_that("an inferred money figure carries its derivation onto the lab page", {
  dir <- tempfile("site")
  dir.create(dir)
  file.copy(testthat::test_path(c("../../R", "../../data", "../../config")), dir,
            recursive = TRUE)
  old <- setwd(dir); on.exit(setwd(old))
  writeLines(c(
    "labs:",
    "  - id: test-lab",
    "    name_en: Test Lab",
    "    category: Independent Lab",
    "    valuation:",
    "      usd_million: 1200",
    "      evidence_grade: inferred",
    "      inference_note: twelve times the disclosed annual revenue",
    "    sources:",
    "      - url: https://example.org",
    "        title: Example"), file.path("data", "labs.yml"), useBytes = TRUE)
  utils::capture.output(sys.source("R/generate_lab_pages.R", envir = new.env()))
  page <- paste(readLines(file.path("labs", "test-lab.qmd"), encoding = "UTF-8"),
                collapse = "\n")
  expect_match(page, "How this was inferred: twelve times the disclosed annual revenue",
               fixed = TRUE)
})

# ---- data/model_stats.yml, generated by scripts/fetch_model_stats.py ----

one_model <- function(...) {
  load_models(yaml_file(c("models:", "  - id: a", ...)))[1, ]
}
graded_lines <- c(
  "    params_total: {value: 671, evidence_grade: operator, claimant: DeepSeek}",
  "    params_active: {value: 37, evidence_grade: operator, claimant: DeepSeek}",
  "    weights: {value: Closed, evidence_grade: operator, claimant: DeepSeek}",
  "    release_date: {value: '2024-12-24', evidence_grade: press, claimant: Epoch AI}",
  "    trained_on: {value: [ascend-910c], evidence_grade: operator, claimant: DeepSeek}")

test_that("model stats load by id and a missing file is empty", {
  stats <- load_model_stats(yaml_file(c(
    "as_of: '2026-12-28'", "models:",
    "  a: {epoch: {parameters: 671000000000.0}, hugging_face: {downloads: 0}}")))
  expect_equal(stats$as_of, as.Date("2026-12-28"))
  expect_equal(stats$models$a$epoch$parameters, 671e9)
  expect_length(load_model_stats(tempfile())$models, 0)
})

test_that("each Epoch difference shows both figures, with Epoch's in its own voice", {
  out <- epoch_differences(one_model(graded_lines), list(
    parameters = 700e9, active_parameters = 40e9, open_weights = "Yes",
    publication_date = "2024-12-26", training_hardware = "NVIDIA H800 SXM5"), seed_accelerators)
  expect_length(out, 5)
  expect_match(out[1], "671B")
  expect_match(out[1], "Epoch AI reported: 700B")
  expect_match(out[1], "evidence-press")
  expect_match(out[5], "NVIDIA H800 SXM5")
})

test_that("agreement and missing values produce no difference", {
  m <- one_model(graded_lines)
  expect_length(epoch_differences(m, list(
    parameters = 671e9, active_parameters = 37e9, open_weights = "No",
    publication_date = "2024-12-24", training_hardware = "Huawei Ascend 910C"),
    seed_accelerators), 0)
  expect_length(epoch_differences(m, list(parameters = NULL), seed_accelerators), 0)
  expect_length(epoch_differences(m, NULL, seed_accelerators), 0)
  expect_length(epoch_differences(one_model(), list(parameters = 1e9), seed_accelerators), 0)
})

test_that("Hugging Face's count is named as the platform's own, dated by its own fetch", {
  stat <- list(repo = "o/m", downloads = 0, as_of = "2026-01-01",
               evidence_grade = "operator", claimant = "Hugging Face")
  line <- hf_downloads_line(stat)
  expect_match(line, paste("Hugging Face says: the platform's own download count for the",
                           "repository o/m alone was 0 in the 30 days to 01 Jan 2026"))
  expect_match(line, "evidence-operator")
  expect_equal(hf_downloads_line(NULL), "")
})

test_that("a count that could not be fetched is not reported as unrecorded", {
  line <- hf_downloads_line(list(repo = "o/m", downloads = NULL, fetch_failed = TRUE))
  expect_match(line, "could not be fetched")
})

test_that("hardware matching follows the shared cases", {
  cases <- yaml::read_yaml(testthat::test_path("../fixtures/hardware_match_cases.yml"))$cases
  for (case in cases) {
    expect_identical(hardware_differs(unlist(case$entered), case$epoch), case$differs,
                     info = paste(paste(case$entered, collapse = "+"), "vs", case$epoch))
  }
})

test_that("a generated page keeps the entered headline when a stat disagrees", {
  root <- normalizePath(testthat::test_path("../.."))
  work <- tempfile("site")
  dir.create(work)
  file.copy(file.path(root, c("R", "data", "config")), work, recursive = TRUE)
  stats <- yaml::read_yaml(file.path(work, "data/model_stats.yml"))
  stats$models[["deepseek-v3"]]$epoch$parameters <- 700e9
  yaml::write_yaml(stats, file.path(work, "data/model_stats.yml"))
  old <- setwd(work)
  on.exit(setwd(old))
  system2(file.path(R.home("bin"), "Rscript"), "R/generate_model_pages.R",
          stdout = FALSE, stderr = FALSE)
  page <- paste(readLines("models/deepseek-v3.qmd"), collapse = "\n")
  expect_match(page, "\\*\\*Parameters\\*\\* \\| DeepSeek says: 671B parameters in total")
  expect_match(page, "entered here as 671B. Epoch AI reported: 700B")
  expect_match(page, "creativecommons.org/licenses/by/4.0")
  accessed <- format(as.Date(stats$as_of), "%d %b %Y")
  expect_match(page, paste0("Epoch AI, 'Data on AI models'. Published online at epoch.ai. ",
                            "Retrieved from 'https://epoch.ai/data/ai-models' [online resource]. ",
                            "Accessed ", accessed, "."), fixed = TRUE)
  expect_match(page, "Changes made: the rows are filtered to Chinese organisations")
})

# The silicon join is written into two places with different depths and
# different markup rules: a profile page under models/, where markdown would
# render, and the DT table on models.html, where it would not. One markdown
# string cannot serve both, so the link is HTML and the depth is a parameter.
test_that("the trained-on link is HTML, so a DT cell does not print markup", {
  root <- normalizePath(testthat::test_path("../.."))
  models <- load_models(file.path(root, "data/models.yml"))
  accelerators <- load_accelerators(file.path(root, "data/accelerators.yml"))
  m <- models[models$id == "deepseek-v3", ]
  cell <- model_trained_on_html(m, accelerators)
  expect_match(cell, '<a href="../accelerators/nvidia-h800.html">H800</a>', fixed = TRUE)
  expect_false(grepl("](", cell, fixed = TRUE))
})

test_that("the trained-on link is root-relative in the models index table", {
  root <- normalizePath(testthat::test_path("../.."))
  models <- load_models(file.path(root, "data/models.yml"))
  accelerators <- load_accelerators(file.path(root, "data/accelerators.yml"))
  labs <- load_labs(file.path(root, "data/labs.yml"))
  table <- model_index_table(models, accelerators, labs)
  cell <- table[["Trained on"]][models$id == "deepseek-v3"]
  expect_match(cell, '<a href="accelerators/nvidia-h800.html">H800</a>', fixed = TRUE)
  # "../" from a root-level page would leave the site entirely.
  expect_false(grepl("../accelerators/", cell, fixed = TRUE))
  expect_false(grepl("](", cell, fixed = TRUE))
})

# ---- The labs map: a developer is the only geography a model honestly has ----

test_that("every lab loads a coordinate that says what it is", {
  expect_equal(sum(!is.na(seed_labs$lat) & !is.na(seed_labs$lon)), nrow(seed_labs))
  expect_true(all(seed_labs$location_precision %in% names(LOCATION_POINT_TEXT)))
  expect_true(all(nzchar(trimws(seed_labs$location_precision_note))))
  # A stacked pin is unreachable: the one underneath cannot be clicked at any zoom
  expect_equal(anyDuplicated(paste(seed_labs$lat, seed_labs$lon)), 0L)
})

test_that("a lab popup links every model that lab has released", {
  for (id in unique(seed_models$developer_id)) {
    html <- lab_models_html(seed_models, id)
    mine <- seed_models[seed_models$developer_id == id, ]
    for (model_id in mine$id) {
      expect_true(grepl(paste0('href="models/', model_id, '.html"'), html, fixed = TRUE),
                  info = paste(id, model_id))
    }
    expect_match(html, paste0("\\(", nrow(mine), "\\)"))
  }
})

test_that("the popup list reads deliberately at one model and at ten", {
  # Query: sort(table(load_models("data/models.yml")$developer_id), decreasing = TRUE)
  counts <- table(seed_models$developer_id)
  expect_equal(max(counts), 10L)
  expect_equal(min(counts), 1L)
  one <- names(counts)[counts == 1][1]
  expect_match(lab_models_html(seed_models, one), "Model tracked (1)", fixed = TRUE)
  most <- names(counts)[which.max(counts)]
  ten <- lab_models_html(seed_models, most)
  expect_match(ten, "Models tracked (10)", fixed = TRUE)
  # Ten fits the popup, so all ten are listed rather than trimmed
  expect_equal(length(gregexpr('href="models/', ten, fixed = TRUE)[[1]]), 10L)
  expect_false(grepl("more on the lab", ten, fixed = TRUE))
})

test_that("past max_shown the popup leads with the newest and says what it hides", {
  trimmed <- lab_models_html(seed_models, "zai", max_shown = 3)
  expect_equal(length(gregexpr('href="models/', trimmed, fixed = TRUE)[[1]]), 3L)
  expect_match(trimmed, "and 7 more on the lab's page", fixed = TRUE)
  # Newest first, so the three shown are the three most recent
  mine <- seed_models[seed_models$developer_id == "zai", ]
  newest <- mine$id[order(mine$release_date, decreasing = TRUE)][1:3]
  for (model_id in newest) {
    expect_true(grepl(paste0('href="models/', model_id, '.html"'), trimmed, fixed = TRUE))
  }
})

test_that("a lab with no releases says so rather than printing an empty list", {
  expect_match(lab_models_html(seed_models, "no-such-lab"), "none yet")
})

test_that("each lab category gets its own marker colour, and an unknown one a grey", {
  colours <- vapply(unique(seed_labs$category), lab_category_color, character(1))
  expect_equal(length(unique(colours)), length(colours))
  expect_equal(lab_category_color("Something Else"), "#757575")
})
