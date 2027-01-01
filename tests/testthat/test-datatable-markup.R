# Every string that reaches a DataTable cell must be HTML, never markdown.
#
# The defect this file exists to stop: application_effect_html() composed a mixed
# string — a real HTML evidence badge, markdown bold labels, and markdown blank lines
# between them — and was called from two places with different renderers. The profile
# loop in applications.qmd runs under results="asis", so pandoc converted the markdown
# and that path looked right. application_index_table() put the same string into a
# DataTable cell, which renders with escape = FALSE and converts nothing, so readers
# of the Deployments table saw "**Tracker's note:**" with its asterisks and a lost
# paragraph break beside a correctly rendered badge.
#
# A test asserting that today's pages are clean would have passed before that entry
# gained a note, so these tests assert the property, not the output: every cell of
# every table builder, over the real data, plus the specific helpers composed into
# those cells, plus a guard that fails when a new table builder appears uncovered.

source(testthat::test_path("../../R/helpers.R"))

# Where the helpers actually landed. source() defaults to local = FALSE, so they go to
# the global environment, not to this file's frame and not to the test's frame inside
# test_that(). Resolved by looking a known builder up on the search path rather than
# assuming, so the guard below cannot silently scan an empty environment.
helpers_env <- as.environment(find("application_index_table")[1])

d <- function(f) testthat::test_path(paste0("../../data/", f))
dt_factories    <- load_factories(d("factories.yml"))
dt_accelerators <- load_accelerators(d("accelerators.yml"))
dt_models       <- load_models(d("models.yml"))
dt_labs         <- load_labs(d("labs.yml"))
dt_energy       <- load_energy(d("energy.yml"))
dt_hubs         <- load_hubs(d("hubs.yml"))
dt_applications <- load_applications(d("applications.yml"))
dt_policy       <- load_policy(d("policy.yml"))
dt_register     <- load_miit_register(d("applications.yml"))

# Each entry builds the payload one `datatable(escape = FALSE)` call receives.
table_builders <- list(
  accelerator_index_table = function() accelerator_index_table(dt_accelerators),
  model_index_table       = function() model_index_table(dt_models, dt_accelerators, dt_labs),
  lab_index_table         = function() lab_index_table(dt_labs, dt_models),
  energy_index_table      = function() energy_index_table(dt_energy, dt_hubs),
  hub_index_table         = function() hub_index_table(dt_hubs, dt_factories),
  application_index_table = function() application_index_table(dt_applications),
  miit_scenario_table     = function() miit_scenario_table(dt_register),
  policy_index_table      = function() policy_index_table(dt_policy)
)

# Markdown that a DataTable cell will not convert. Kept narrow on purpose: a bare
# hyphen or underscore inside prose is not markup, but bold/italic runs, list markers
# at the start of a line and newlines used as paragraph breaks all are.
markdown_tokens <- c(
  `bold or italic run (**…** or __…__)` = "\\*\\*|__",
  `markdown list marker at line start`  = "(^|\\n)[ \\t]*([-*+]|[0-9]+\\.)[ \\t]+",
  `newline used as a paragraph break`   = "\\n"
)

offenders <- function(payload) {
  found <- character(0)
  for (column in names(payload)) {
    values <- payload[[column]]
    if (!is.character(values)) next
    for (label in names(markdown_tokens)) {
      hit <- grepl(markdown_tokens[[label]], values, perl = TRUE)
      if (any(hit)) {
        found <- c(found, paste0(column, ": ", label, " — e.g. ",
                                 substr(values[hit][1], 1, 120)))
      }
    }
  }
  found
}

for (builder in names(table_builders)) {
  local({
    name <- builder
    test_that(paste0(name, " puts no markdown in a DataTable cell"), {
      payload <- table_builders[[name]]()
      skip_if(nrow(payload) == 0, "no rows to check")
      expect_equal(offenders(payload), character(0))
    })
  })
}

test_that("the markdown scan would catch a cell that regressed", {
  # The scan is only worth having if it fails on the shape the defect took. This is
  # the exact string the Deployments table shipped: a real badge, then markdown.
  regressed <- data.frame(
    Effect = paste0('Something <span class="status-badge">filing</span>',
                    "\n\n**Tracker's note:** the figures are cumulative."),
    stringsAsFactors = FALSE
  )
  found <- offenders(regressed)
  expect_true(any(grepl("bold or italic run", found)), info = toString(found))
  expect_true(any(grepl("paragraph break", found)), info = toString(found))
  # And it must not fire on the HTML the fix produces
  fixed <- data.frame(
    Effect = paste0('Something <span class="status-badge">filing</span>',
                    "<br><br><strong>Tracker's note:</strong> the figures are cumulative."),
    stringsAsFactors = FALSE
  )
  expect_equal(offenders(fixed), character(0))
})

test_that("a new table builder cannot be added without being scanned", {
  # ls() over the sourced helpers, so adding a builder and forgetting this file fails
  # here rather than on a published page. export_table is excluded by name: it writes
  # CSV and JSON downloads, not a DataTable payload.
  declared <- names(table_builders)
  named <- ls(envir = helpers_env, pattern = "_table$")
  defined <- setdiff(
    named[vapply(named, function(n) is.function(get(n, envir = helpers_env)), logical(1))],
    c("export_table", "table_builders")
  )
  # The guard is worthless if it cannot see the builders in the first place
  expect_true(all(declared %in% defined))
  expect_equal(sort(setdiff(defined, declared)), character(0))
})

test_that("the helpers composed into a table cell return HTML, not markdown", {
  # The root cause was tracker_note(). Pinning it directly means the next author sees
  # why it is HTML even if no table currently carries a note.
  note <- tracker_note("The figures are cumulative.")
  expect_match(note, "<strong>Tracker's note:</strong>", fixed = TRUE)
  expect_false(grepl("\\*\\*", note))
  expect_equal(tracker_note(NA_character_), "")

  expect_equal(html_paragraphs("a", "", "b"), "a<br><br>b")
  expect_false(grepl("\\n", html_paragraphs("a", "b")))

  for (i in seq_len(nrow(dt_applications))) {
    html <- application_effect_html(dt_applications[i, ])
    expect_false(grepl("\\*\\*", html),
                 info = paste(dt_applications$id[i], "has markdown bold in its effect"))
    expect_false(grepl("\\n", html),
                 info = paste(dt_applications$id[i], "has a newline in its effect"))
  }
})
