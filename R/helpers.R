# helpers.R — Shared functions for the China AI Tracker
#
# The first section is copied from ../china-semicon/R/helpers.R so that
# `diff -r ../china-semicon/R R/` reports drift. Change those functions there first.
# Deliberate differences are marked "DIVERGES from china-semicon".
library(yaml)
library(dplyr)
library(tidyr)
library(glue)
library(htmltools)

`%||%` <- function(a, b) if (!is.null(a)) a else b

# =============================================================================
# Copied from china-semicon
# =============================================================================

# ---- Newest source date in an entry's sources[] list (NA when unlisted) ----
max_source_date <- function(sources) {
  if (is.null(sources) || length(sources) == 0) return(as.Date(NA))
  ds <- suppressWarnings(as.Date(vapply(sources, function(s) as.character(s$date %||% ""), character(1))))
  suppressWarnings(max(ds, na.rm = TRUE))
}

# ---- First sentence of the narrative, safe as an og:description meta tag ----
# DIVERGES from china-semicon: the fallback names this tracker.
social_description <- function(text, max_chars = 155) {
  if (is.na(text) || nchar(text) == 0) return("Part of the China AI Tracker.")
  sentences <- strsplit(text, "(?<=[.!?])\\s", perl = TRUE)[[1]]
  sentence <- trimws(sentences[1])
  if (nchar(sentence) > max_chars) sentence <- paste0(substr(sentence, 1, max_chars), "…")
  gsub('["\u201c\u201d]', "", sentence)  # quotes would break the YAML meta string
}

# ---- Stop hard on a duplicate id within one entity file. A duplicate id
# would make its generator overwrite one entry's generated profile page
# with another's, silently. Called by every loader before building rows. ----
stop_on_duplicate_ids <- function(entries, file_label) {
  ids <- sapply(entries, function(e) e$id)
  if (any(duplicated(ids))) {
    stop("Duplicate id(s) found in ", file_label, ": ", paste(unique(ids[duplicated(ids)]), collapse = ", "))
  }
}

# ---- Load China's boundary CLIPPED of India's officially claimed territory,
# and India's own official boundary, for every map on this site. Never draw
# the raw (unclipped) China polygon: ne_countries()'s China boundary overlaps
# India's DataMeet boundary by ~41,000 sq km (Aksai Chin, Shaksgam valley) —
# an opaque China outline drawn over that area would depict Indian territory
# as Chinese even with India's layer added on top afterward. Clipping first
# removes the China polygon from that area entirely, so there is nothing left
# for China's stroke to outline there. Requires library(sf) and
# library(rnaturalearth) loaded by the caller. ----
load_boundaries <- function() {
  china_raw <- rnaturalearth::ne_countries(country = "China", scale = "medium", returnclass = "sf")
  india <- sf::st_read("data/shp/datameet/india-composite.geojson", quiet = TRUE)

  china_v <- sf::st_make_valid(china_raw)
  india_v <- sf::st_make_valid(india)
  china_clipped <- sf::st_make_valid(sf::st_difference(china_v, sf::st_union(india_v)))

  list(china = china_clipped, india = india_v)
}

# ---- Add the clipped China boundary to a leaflet map. ----
# The geometry ships as a GeoJSON file (R/write_boundary_files.R) and is
# attached through the leaflet widget's documented `mapFactory` hook instead
# of being embedded in every page: identical coordinates, identical
# L.polygon() call and path options (including the binding's own flattening
# of multipolygon rings into one polygon), only ~6 MB less HTML per map page.
# India is deliberately NOT drawn any more — this is a China map — but the
# China polygon remains clipped of India's claimed territory (see
# load_boundaries above), so nothing Indian is ever painted as Chinese.
add_boundary_layers <- function(map, boundaries = NULL) {
  map$x$options$mapFactory <- htmlwidgets::JS(
    "function(el, options) {
      var map = L.map(el, options);
      fetch('data/boundaries/china-clipped.geojson')
        .then(function (r) { return r.json(); })
        .then(function (gj) {
          gj.features.forEach(function (f) {
            if (!f.geometry) return;
            // Mirror leaflet-htmlwidgets' addPolygons exactly: every ring of
            // every polygon, flattened into a single L.polygon.
            var polys = f.geometry.type === 'Polygon' ? [f.geometry.coordinates]
                      : f.geometry.type === 'MultiPolygon' ? f.geometry.coordinates : [];
            var rings = [];
            polys.forEach(function (p) {
              p.forEach(function (r) { rings.push(r.map(function (c) { return [c[1], c[0]]; })); });
            });
            L.polygon(rings, {
              color: '#620d3c', weight: 2, opacity: 0.5,
              fillColor: '#E8EAF0', fillOpacity: 0.1, fill: true, stroke: true,
              // The fetch resolves AFTER the markers are drawn, so this path is
              // painted last and sits above every circle marker in the overlay
              // pane. A filled SVG path takes pointer events by default, so an
              // interactive boundary swallows every click on every marker inside
              // China -- the whole map. R's addPolygons escapes this only because
              // it runs before the markers. The boundary is decoration and has no
              // popup, so it must never be a click target.
              interactive: false
            }).addTo(map);
          });
        });
      return map;
    }"
  )
  map
}

# ---- Delete generated profile pages whose id no longer exists in the YAML
# (e.g. after an id is renamed). Without this, Quarto keeps rendering the
# orphaned page and it stays live on the site. ----
remove_orphan_pages <- function(dir, ids) {
  existing <- list.files(dir, pattern = "\\.qmd$")
  orphans <- setdiff(existing, paste0(ids, ".qmd"))
  if (length(orphans) > 0) {
    file.remove(file.path(dir, orphans))
    cat("Removed orphaned pages:", paste(orphans, collapse = ", "), "\n")
  }
}

# ---- Format RMB investment (亿 = 100 million yuan), with optional USD ----
format_investment <- function(rmb_100m, usd_m = NA_real_, short = FALSE) {
  parts <- c()
  if (!is.na(rmb_100m) && rmb_100m > 0) {
    suffix <- if (short) "亿" else "亿元"
    parts <- c(parts, paste0("¥", format(rmb_100m, big.mark = ","), suffix))
  }
  if (!is.na(usd_m) && usd_m > 0) {
    parts <- c(parts, paste0("$", format(usd_m, big.mark = ","), "M"))
  }
  if (length(parts) == 0) return("Not disclosed")
  paste(parts, collapse = " / ")
}

# ---- Map status to display colour (India tracker enum, via china-semicon) ----
# DIVERGES from china-semicon: adds "Idle" (built, reportedly unused), which is a
# different claim from "Announced" and must not fall through to its grey.
status_color <- function(status) {
  switch(status,
    "Operational"        = "#2f6b4a",
    "Under Construction" = "#1565C0",
    "Approved"           = "#f1a222",
    "Announced"          = "#8C8480",
    "On Hold"            = "#a3282d",
    "Cancelled"          = "#a3282d",
    "Idle"               = "#6A1B9A",
    "#8C8480"
  )
}

# ---- Map ownership category to marker colour ----
category_color <- function(category) {
  switch(category,
    "State-Backed"      = "#620d3c",
    "Private"           = "#2f6b6b",
    "JV"                = "#6A1B9A",
    "Foreign-Invested"  = "#1565C0",
    "#757575"
  )
}

# ---- Render an HTML status badge (from the India tracker, via china-semicon) ----
# DIVERGES from china-semicon: adds "Idle"; .badge-idle is styled in styles.scss.
status_badge_html <- function(status, detail = "") {
  css_class <- switch(status,
    "Operational"        = "badge-operational",
    "Under Construction" = "badge-construction",
    "Approved"           = "badge-approved",
    "Announced"          = "badge-announced",
    "On Hold"            = "badge-onhold",
    "Cancelled"          = "badge-cancelled",
    "Idle"               = "badge-idle",
    "badge-announced"
  )
  # Escape the tooltip text so a quote or angle bracket in status_detail
  # cannot break the surrounding HTML attribute.
  title_attr <- if (nchar(detail) > 0) paste0(' title="', htmltools::htmlEscape(detail, attribute = TRUE), '"') else ""
  glue('<span class="status-badge {css_class}"{title_attr}>{status}</span>')
}

# ---- Render a category badge ----
category_badge_html <- function(category) {
  css_class <- switch(category,
    "State-Backed"     = "badge-approved",
    "Private"          = "badge-operational",
    "JV"               = "badge-construction",
    "Foreign-Invested" = "badge-onhold",
    "badge-announced"
  )
  glue('<span class="status-badge {css_class}">{category}</span>')
}

# ---- Build the Chinese-name subtitle line, gracefully empty if unverified ----
zh_name_line <- function(name_zh, name_pinyin) {
  if (is.na(name_zh) || is.na(name_pinyin) || nchar(name_zh) == 0) return("")
  glue('<span class="zh-name">{name_zh} · {name_pinyin}</span><br/>')
}

# ---- Build leaflet popup HTML ----
# Popups are an overview, not the full story: long prose fields are clipped
# at a word boundary so the popup fits the viewport (paired with maxHeight in
# popupOptions); the "Full Profile" link carries the reader to everything.
truncate_text <- function(s, max_chars = 260) {
  if (is.na(s) || nchar(s) <= max_chars) return(s)
  cut_at <- if (grepl("[.!?] ", substr(s, 1, max_chars))) {
    m <- gregexpr("[.!?] ", substr(s, 1, max_chars))[[1]]
    if (length(m) > 0) max(m) + 1 else max_chars
  } else {
    w <- gregexpr("\\s", substr(s, 1, max_chars))[[1]]
    if (length(w) > 0) max(w) - 1 else max_chars
  }
  paste0(substr(s, 1, cut_at), " …")
}

# =============================================================================
# Page generators: shared by every R/generate_*_pages.R script
# =============================================================================

# ---- The canonical site URL, used to build absolute social-card paths ----
SITE_URL <- "https://ai-china.pranaykotas.com"

# ---- Strip quotes that would close a YAML front-matter string early ----
yaml_safe <- function(s) gsub('"', "", s)

# ---- The explanation attached to a block is this tracker's, so it sits
# outside the claimant's voice ----
#
# The label is HTML and not markdown, and that is load-bearing. This output is
# composed into strings that reach two renderers: the generated profile pages and the
# `results="asis"` blocks, where pandoc would convert markdown, and DataTable cells
# rendered with escape = FALSE, where nothing converts it and `**Tracker's note:**`
# reaches the reader with its asterisks. Inline HTML passes through pandoc unchanged,
# so one representation serves both paths. Anything composed into a table cell must
# follow this rule; see the markdown scan in tests/testthat/test-helpers.R.
tracker_note <- function(note) {
  if (is.na(note) || !nzchar(note)) "" else
    paste0("<strong>Tracker's note:</strong> ", trimws(note))
}

# ---- Paragraph joining for a string that may land in a DataTable cell, where a
# markdown blank line is not a paragraph break and shows up as whitespace or as a
# literal \n. <br> works in both renderers. ----
html_paragraphs <- function(...) {
  parts <- c(...)
  paste(parts[nzchar(parts)], collapse = "<br><br>")
}

# ---- Paragraphs, dropping the empty ones ----
paragraphs <- function(...) {
  parts <- c(...)
  paste(parts[nzchar(parts)], collapse = "\n\n")
}

# ---- A named-vector lookup that falls back instead of stopping on a missing name.
# `map[[key]]` raises "subscript out of bounds", which `%||%` never sees, so a
# dangling id would crash a generator rather than fall back to the id itself. ----
name_or <- function(map, key, fallback = key) {
  if (is.null(key) || is.na(key) || !key %in% names(map)) return(fallback)
  unname(map[[key]])
}

# ---- An entry's sources[] list as a markdown bullet list ----
source_lines <- function(sources) {
  if (length(sources) == 0) return("*No sources linked yet.*")
  lines <- vapply(sources, function(s) {
    date <- if (is.null(s$date)) "" else paste0(" (", format(as.Date(s$date), "%d %b %Y"), ")")
    paste0("- [", s$title, "](", s$url, ")", date)
  }, character(1))
  paste(lines, collapse = "\n")
}

# =============================================================================
# Evidence grade
# =============================================================================

# ---- The ladder, strongest first. Must match scripts/validate_data.py ----
GRADE_ORDER <- c("filing", "official", "operator", "press", "inferred")

# ---- Key facts per dataset: only these decide an entry's grade ----
# The first two must match the Python constants of the same name (a test checks).
# The other three follow spec section 6; the validator does not define them yet.
FACTORY_KEY_FACTS     <- c("status", "compute", "accelerators", "investment")
ACCELERATOR_KEY_FACTS <- c("specs", "fabrication", "mass_production_date")
MODEL_KEY_FACTS       <- c("weights", "params_total", "trained_on", "release_date")
LAB_KEY_FACTS         <- c("funding", "valuation", "compute_disclosed")
APPLICATION_KEY_FACTS <- c("claimed_effect")

# ---- TRUE for a block that states nothing: `value: null`, or, with no `value`
# key, nothing but the grade, its annotations and keys that only describe a
# figure. Matches the Python validator. ----
GRADE_METADATA <- c("evidence_grade", "inference_note", "claimant", "note")
# `precision` and the qualifiers describe another key's figure rather than state
# one, so a block holding nothing else is an empty claim and must not be graded
# `no_figure_reason` is one too: it says why the figure is absent, not what it is
FIGURE_ANNOTATIONS <- c("precision", "qualifier", "pue_qualifier", "no_figure_reason",
                        "carrying_capacity_qualifier")

states_nothing <- function(block) {
  if ("value" %in% names(block)) return(is.null(block[["value"]]))
  described <- c(GRADE_METADATA, FIGURE_ANNOTATIONS)
  all(vapply(block[setdiff(names(block), described)], is.null, logical(1)))
}

# ---- Weakest grade among an entry's key facts (NA when none is graded) ----
# Mirrors entry_grade() in scripts/validate_data.py. A missing key fact
# contributes nothing; it is never treated as well evidenced.
entry_grade <- function(entry, key_facts) {
  grades <- character(0)
  for (field in key_facts) {
    value <- entry[[field]]
    # A YAML sequence reads as an unnamed list, a mapping as a named one
    blocks <- if (is.list(value) && is.null(names(value))) value else list(value)
    for (block in blocks) {
      if (!is.list(block) || states_nothing(block)) next
      grade <- block[["evidence_grade"]]
      if (!is.null(grade) && grade %in% GRADE_ORDER) grades <- c(grades, grade)
    }
  }
  if (length(grades) == 0) return(NA_character_)
  GRADE_ORDER[max(match(grades, GRADE_ORDER))]
}

# ---- Badge for one grade. The badge-* colour classes are china-semicon's ----
evidence_grade_badge_html <- function(grade) {
  if (is.null(grade) || is.na(grade)) {
    return('<span class="status-badge evidence-none" title="No key fact carries an evidence grade">Not graded</span>')
  }
  if (!grade %in% GRADE_ORDER) stop("Unknown evidence grade: ", grade)
  css_class <- switch(grade,
    filing   = "badge-operational",
    official = "badge-construction",
    operator = "badge-approved",
    press    = "badge-announced",
    inferred = "badge-onhold"
  )
  meaning <- switch(grade,
    filing   = "Exchange filing, prospectus, audited report or Federal Register",
    official = "A government body stating a fact it administers",
    operator = "The operator or developer stating a fact about itself",
    press    = "Credible journalism, not traceable to a primary document",
    inferred = "Derived by this tracker from other figures"
  )
  glue('<span class="status-badge {css_class} evidence-{grade}" title="{meaning}">{grade}</span>')
}

# ---- Put operator and press claims in the claimant's voice ----
# Stops rather than falling back to the tracker's voice when the grade or the
# claimant is missing. Returns "" when there is no claim.
claim_voice <- function(text, grade, claimant) {
  if (is.null(text) || is.na(text) || !nzchar(text)) return("")
  if (is.null(grade) || !grade %in% GRADE_ORDER) {
    stop("Cannot voice a claim without a known evidence grade: ", text)
  }
  if (!grade %in% c("operator", "press")) return(text)
  if (is.null(claimant) || is.na(claimant) || !nzchar(claimant)) {
    stop("A claim graded ", grade, " needs a claimant: ", text)
  }
  # A claim can be made jointly, and "Zhaofeng and Leju says" is the kind of
  # wart that makes a sourced page read as machine-assembled. Only the present
  # tense needs the agreement; "reported" is the same either way.
  plural <- grepl(" and ", claimant, fixed = TRUE)
  verb <- if (grade == "operator") (if (plural) "say" else "says") else "reported"
  paste0(claimant, " ", verb, ": ", text)
}

# ---- Visible note on entries not verified in the last 180 days ----
staleness_note_html <- function(last_verified, as_of = Sys.Date()) {
  verified <- as.Date(last_verified %||% NA)
  if (is.na(verified)) {
    return('<p class="staleness-note"><strong>Check before citing:</strong> this entry has no last verified date.</p>')
  }
  days <- as.numeric(as.Date(as_of) - verified)
  if (days <= 180) return("")
  months <- floor(days / (365.25 / 12))
  as.character(glue('<p class="staleness-note"><strong>Check before citing:</strong> last verified on {format(verified, "%d %B %Y")}, {months} months ago.</p>'))
}

# =============================================================================
# AI factories: totals and graded figures
# =============================================================================

# ---- Factories whose compute and money count: cancelled and idle ones do not ----
active_factories <- function(df) {
  df %>% filter(!status %in% c("Cancelled", "Idle"))
}

# ---- TRUE for an investment figure not stated to be committed or spent. A
# missing basis counts as planned, so money is never promoted to spent. ----
planned_investment <- function(df) {
  if (is.null(df[["investment_basis"]])) return(rep(TRUE, nrow(df)))
  !df[["investment_basis"]] %in% c("committed", "spent")
}

# ---- TRUE for a money figure that covers the facility this entry describes.
# investment.scope is site | phase | contract, and only a site figure is the
# site's investment: a contractor's award for one phase is a part, and adding a
# part to other sites' wholes would make a total of nothing in particular. A row
# with no figure has no scope and is TRUE here; it carries no number into a sum. ----
site_investment <- function(df) {
  money <- function(column) {
    values <- df[[column]]
    if (is.null(values)) rep(FALSE, nrow(df)) else !is.na(values)
  }
  stated <- money("investment_rmb_100m") | money("investment_usd_million")
  scope <- df[["investment_scope"]] %||% rep(NA_character_, nrow(df))
  # No default, as in scripts/validate_data.py: a figure whose scope nobody set could
  # be a whole site or one contractor's invoice, and either default is wrong in one
  # direction. The validator rejects it, but this must not depend on which script ran
  # first, so the renderer refuses it too.
  if (any(stated & is.na(scope))) {
    stop("A money figure has no investment scope, so it cannot be told from a figure ",
         "for part of a site: ", paste(df$id[stated & is.na(scope)], collapse = ", "))
  }
  is.na(scope) | scope == "site"
}

# ---- Active factories split into what exists and what is only announced or
# targeted. The two are never added together. ----
factory_subsets <- function(df) {
  active <- active_factories(df)
  operational <- active$status == "Operational"
  planned <- planned_investment(active)
  whole <- site_investment(active)
  list(
    active = active,
    claimed_flops_p = active[operational, ],
    target_flops_p = active[!operational, ],
    # A carrying ceiling is what a site's halls could hold, not what is in them, so
    # it is totalled on its own and added to neither compute total. It is counted at
    # every active site, built or not: a ceiling is a property of the building.
    carrying_capacity_flops_p = active,
    investment_rmb_100m = active[!planned & whole, ],
    planned_investment_rmb_100m = active[planned & whole, ],
    investment_usd_million = active[!planned & whole, ],
    planned_investment_usd_million = active[planned & whole, ]
  )
}

# ---- Headline totals, each with its denominator: `n_<total>` entries disclose
# it, out of `count` active entries (`count_operational` and
# `count_not_operational` for compute). A total nobody discloses is NA, never zero. ----
factory_totals <- function(df) {
  sets <- factory_subsets(df)
  totals <- list(count = nrow(sets$active),
                 count_operational = nrow(sets$claimed_flops_p),
                 count_not_operational = nrow(sets$target_flops_p))
  # Money figures that cover a part of a site, so enter neither investment total
  partial <- sets$active[!site_investment(sets$active), ]
  totals$count_partial_investment <- sum(!is.na(partial$investment_rmb_100m) |
                                           !is.na(partial$investment_usd_million))

  for (name in setdiff(names(sets), "active")) {
    column <- sub("^planned_", "", sub("^target_", "claimed_", name))
    values <- as.numeric(sets[[name]][[column]])
    values <- values[!is.na(values)]
    totals[[name]] <- if (length(values) > 0) sum(values) else NA_real_
    totals[[paste0("n_", name)]] <- length(values)
  }
  totals
}

# ---- A claim in the right voice with its badge; an inferred one also carries
# its derivation. Returns "" when there is no claim. ----
graded_claim_html <- function(text, grade, claimant = NA_character_, note = NA_character_) {
  voiced <- claim_voice(text, grade, claimant)
  if (voiced == "") return("")
  out <- paste(voiced, evidence_grade_badge_html(grade))
  if (grade == "inferred") {
    if (is.null(note) || is.na(note) || !nzchar(note)) {
      stop("An inferred claim needs an inference_note: ", text)
    }
    out <- paste0(out, ' <span class="inference-note">How this was inferred: ', trimws(note), "</span>")
  }
  as.character(out)
}

format_number <- function(x) format(x, big.mark = ",", scientific = FALSE, trim = TRUE)

# ---- The three figures shown on profile pages, the table and map popups.
# `f` is one row of load_factories(). ----
factory_status_html <- function(f) {
  graded_claim_html(f$status, f$status_grade, f$status_claimant, f$status_inference_note)
}

# ---- A published ceiling on what a site's halls could hold. It is a claim like
# any other, carrying the compute block's grade and claimant, and it is never the
# site's compute: it is added to no compute total and sizes no map circle. Returns
# "" where none is recorded. ----
factory_carrying_capacity_html <- function(f) {
  if (is.null(f$carrying_capacity_flops_p) || is.na(f$carrying_capacity_flops_p)) return("")
  qualifier <- if (is.na(f$carrying_capacity_qualifier)) "" else
    paste0(f$carrying_capacity_qualifier, " ")
  precision <- if (is.na(f$precision) || f$precision == "unspecified") "precision unstated" else f$precision
  text <- paste0("a carrying capacity of ", qualifier,
                 format_number(f$carrying_capacity_flops_p), " PFLOPS (", precision, ")")
  paste0("<strong>Carrying capacity, not installed compute:</strong> ",
         graded_claim_html(text, f$compute_grade, f$compute_claimant, f$compute_inference_note),
         " This is a ceiling on what the halls could hold, not a count of what is in ",
         "them, and it enters no compute total.")
}

factory_compute_html <- function(f) {
  ceiling <- factory_carrying_capacity_html(f)
  # A published figure that is not installed compute is not an absence. Saying
  # "Not disclosed" over one would be the absence rule running backwards: the
  # entry would deny in a table what its narrative sets out.
  if (is.na(f$claimed_flops_p)) {
    reason <- f$compute_no_figure_reason
    if ((is.null(reason) || is.na(reason) || !nzchar(reason)) && !nzchar(ceiling)) {
      return("Not disclosed")
    }
    stated <- if (is.null(reason) || is.na(reason) || !nzchar(reason)) "" else trimws(reason)
    return(trimws(paste("No figure recorded as installed compute.", stated, ceiling)))
  }
  qualifier <- if (is.na(f$compute_qualifier)) "" else paste0(f$compute_qualifier, " ")
  # Compute at a site not reported as built is a plan, not capacity
  planned <- if (f$status %in% c("Operational", "Idle")) "" else " planned"
  precision <- if (is.na(f$precision) || f$precision == "unspecified") "precision unstated" else f$precision
  text <- paste0(qualifier, format_number(f$claimed_flops_p), " PFLOPS", planned, " (", precision, ")")
  trimws(paste(graded_claim_html(text, f$compute_grade, f$compute_claimant,
                                 f$compute_inference_note), ceiling))
}

factory_investment_html <- function(f) {
  text <- format_investment(f$investment_rmb_100m, f$investment_usd_million)
  if (text == "Not disclosed") return(text)
  if (planned_investment(f)) text <- paste(text, "planned")
  # A figure for one phase or one contract is a part of the site. Saying so is the
  # whole point of recording the scope, so it is printed with the figure and never
  # left to the narrative.
  scope <- if (is.null(f$investment_scope)) NA_character_ else f$investment_scope
  covers <- switch(if (is.na(scope)) "none" else scope,
                   phase = " for one build phase of the site, not the site",
                   contract = " under one contract for part of the site, not the site",
                   "")
  out <- graded_claim_html(paste0(text, covers), f$investment_grade, f$investment_claimant,
                           f$investment_inference_note)
  if (nzchar(covers)) out <- paste(out, "It enters no investment total.")
  out
}

# ---- Whose figures a headline total adds up, worded by grade and badged with
# the weakest one. Stops on an ungraded figure rather than showing "Not graded". ----
total_basis_html <- function(rows, value, prefix) {
  rows <- rows[!is.na(rows[[value]]), ]
  if (nrow(rows) == 0) return("")
  grades <- rows[[paste0(prefix, "_grade")]]
  if (!all(grades %in% GRADE_ORDER)) stop("A figure in a total has no evidence grade: ", value)
  present <- intersect(GRADE_ORDER, grades)
  phrases <- vapply(present, function(grade) {
    if (grade == "filing") return("Figures from filings")
    if (grade == "official") return("Stated by government bodies")
    if (grade == "inferred") return("Figures inferred by this tracker")
    claimants <- unique(rows[[paste0(prefix, "_claimant")]][grades == grade])
    if (anyNA(claimants)) stop("A ", grade, " figure in a total has no claimant: ", value)
    verb <- if (grade == "operator") "made" else "reported"
    paste("Claims", verb, "by", paste(claimants, collapse = ", "))
  }, character(1))
  paste(paste(phrases, collapse = "; "), evidence_grade_badge_html(present[length(present)]))
}

# ---- Map circle radius from claimed compute. Scaled to the largest site that is
# not cancelled, so a cancelled announcement cannot shrink every built one.
# Cancelled sites get a fixed ring; an undisclosed figure the smallest circle.
# The three numbers come from config/map-geometry.yml, read below, which is also
# where the validator gets the 22 px ceiling it holds factory pairs to. ----
marker_radius <- function(flops, status) {
  base <- FACTORY_MARKER_RADIUS_PX[["base"]]
  scale <- FACTORY_MARKER_RADIUS_PX[["scale"]]
  live <- flops[status != "Cancelled" & !is.na(flops)]
  radius <- rep(base, length(flops))
  known <- status != "Cancelled" & !is.na(flops)
  if (length(live) > 0 && max(live) > 0) {
    radius[known] <- base + scale * sqrt(flops[known] / max(live))
  }
  radius[status == "Cancelled"] <- FACTORY_MARKER_RADIUS_PX[["cancelled"]]
  radius
}

# ---- What a map point is. A dot drawn over a city reads as the building, so every
# pin and every profile page says which kind of point it is. The phrase is
# deliberately short; the entry's precision_note carries the evidence. ----
# `city` says "the city" rather than "the prefecture-level city" because the labs layer
# uses this phrase for Beijing and Shanghai, which are municipalities under the central
# government and not prefecture-level cities. All three layers read the terms the same
# way; the phrase has to be true of either kind of city for that to hold.
#
# `partial` is not a precision. The first four run coarse to fine and answer how
# closely the point locates the thing; `partial` answers how much of the thing the
# point leaves out, which is the first caveat a reader of a 东数西算 cluster needs:
# an approval letter defines a starting area as several separate named places, and
# the dot sits on one of them. Only data/hubs.yml uses it today.
# Query: grep -c 'precision: "partial"' data/*.yml
LOCATION_POINT_TEXT <- c(
  city     = "the centroid of the city, not the site",
  district = "a district or park named in a source, not the site",
  street   = "a street named in a source, not the building",
  facility = "the site's own footprint",
  partial  = "one of several places a source names, not the whole area"
)

location_point_text <- function(precision) {
  if (is.null(precision) || is.na(precision) || !precision %in% names(LOCATION_POINT_TEXT)) {
    return(NA_character_)
  }
  unname(LOCATION_POINT_TEXT[[precision]])
}

# =============================================================================
# Maps: what four maps genuinely share
# =============================================================================
#
# factories.qmd, labs.qmd and hubs.qmd each draw a map, and their marks mean
# different things: a factory circle encodes claimed compute in its radius and
# reported status in its colour; a lab pin encodes neither, because nothing about a
# developer is a quantity this tracker has for all twelve; a cluster pin encodes its
# hub in its colour and nothing in its radius. energy.qmd draws no map at all: its
# entries are generation projects, and dispersed wind and solar has no honest point.
# Forcing one function
# would have to take the union of those arguments and would be read three ways.
#
# index.qmd now draws a fourth, which puts all three layers on one canvas, and it
# held that line rather than merging the marks: it draws its own, encoding one thing
# only — which layer a pin belongs to. Its marks are three separate calls in the page
# for the same reason the other three are.
#
# What is shared is the part that was wrong on the factories map until today and
# would have been wrong on the other three: the base map, and the sentence that says
# what a pin is. Both live here so that the next fix is made once.

# ---- The zoom ceiling, and the geometry that follows from it.
#
# These numbers are not written here. They are read from config/map-geometry.yml,
# which scripts/validate_data.py reads too, so the renderer and the validator cannot
# hold different ideas of how big a pin is or how far it can be zoomed. They used to
# be written twice, once in each language, with a test that grepped one file for the
# other's values: that proved they matched, it did not stop them diverging.
#
# There is no fallback. A missing or malformed file stops the build here, because a
# default would be the two-sources problem in its worst form — the validator quietly
# passing maps the renderer cannot draw clickably.

# The config file lives beside this one in the repo, not beside the caller's working
# directory: helpers.R is sourced from the repo root by the page generators and from
# tests/testthat by the test suite, and both must find the same file.
map_config_path <- function(name = "map-geometry.yml") {
  here <- NULL
  for (i in seq_len(sys.nframe())) {
    ofile <- sys.frame(i)$ofile
    if (!is.null(ofile)) here <- dirname(normalizePath(ofile))
  }
  if (is.null(here)) {
    stop("R/helpers.R cannot locate itself, so it cannot find config/", name,
         ". Load it with source(\"R/helpers.R\").")
  }
  # Deliberately no second candidate relative to the working directory: a fallback
  # would let a consumer run against a different file from the one beside it, which
  # is the divergence config/map-geometry.yml exists to end.
  path <- file.path(here, "..", "config", name)
  if (!file.exists(path)) {
    stop("Map geometry config not found at ", path,
         ". R/helpers.R will not guess the map's dimensions; restore config/", name, ".")
  }
  normalizePath(path)
}

# Read it, and refuse anything that is not the full set of numbers. A partial file
# is as dangerous as a missing one: it would leave one side of the geometry stale.
read_map_geometry <- function(path = map_config_path()) {
  cfg <- yaml::read_yaml(path)
  need <- list(c("zoom", "min"), c("zoom", "max"),
               c("web_mercator", "tile_size_px"), c("web_mercator", "earth_circumference_m"),
               c("marker_radius_px", "labs"), c("marker_radius_px", "hubs"),
               c("marker_radius_px", "landing"),
               c("factory_marker_radius_px", "base"),
               c("factory_marker_radius_px", "scale"),
               c("factory_marker_radius_px", "cancelled"))
  for (keys in need) {
    value <- tryCatch(cfg[[keys[1]]][[keys[2]]], error = function(e) NULL)
    if (!is.numeric(value) || length(value) != 1 || is.na(value) || value <= 0) {
      stop(path, " is malformed: ", paste(keys, collapse = "."),
           " must be a single positive number.")
    }
  }
  cfg
}

MAP_GEOMETRY <- read_map_geometry()
MAP_MIN_ZOOM <- MAP_GEOMETRY$zoom$min
MAP_MAX_ZOOM <- MAP_GEOMETRY$zoom$max
EARTH_CIRCUMFERENCE_M <- MAP_GEOMETRY$web_mercator$earth_circumference_m
TILE_SIZE_PX <- MAP_GEOMETRY$web_mercator$tile_size_px
FACTORY_MARKER_RADIUS_PX <- unlist(MAP_GEOMETRY$factory_marker_radius_px)

# The radius one map draws. The three map pages call this rather than writing a
# number into the leaflet call, so the figure the validator holds their coordinates
# to is the figure the page draws. `factories` is the largest circle its scale can
# reach, which is what a pair of factory pins has to clear.
map_radius_px <- function(layer) {
  if (identical(layer, "factories")) {
    return(unname(FACTORY_MARKER_RADIUS_PX[["base"]] + FACTORY_MARKER_RADIUS_PX[["scale"]]))
  }
  radius <- MAP_GEOMETRY$marker_radius_px[[layer]]
  if (is.null(radius)) {
    stop("No marker radius for map layer '", layer, "' in config/map-geometry.yml.")
  }
  radius
}

LANDING_MARKER_RADIUS_PX <- map_radius_px("landing")

# Ground distance one screen pixel covers at this latitude and zoom.
metres_per_pixel <- function(lat, zoom = MAP_MAX_ZOOM) {
  EARTH_CIRCUMFERENCE_M * cos(lat * pi / 180) / (TILE_SIZE_PX * 2^zoom)
}

# Two circles are separately clickable only where their centres are further apart
# than the sum of their radii. Anything closer is one pin drawn over another.
min_pin_separation_m <- function(lat, radius_px = LANDING_MARKER_RADIUS_PX) {
  2 * radius_px * metres_per_pixel(lat)
}

great_circle_m <- function(lat1, lon1, lat2, lon2) {
  r <- EARTH_CIRCUMFERENCE_M / (2 * pi)
  p1 <- lat1 * pi / 180
  p2 <- lat2 * pi / 180
  a <- sin((p2 - p1) / 2)^2 +
    cos(p1) * cos(p2) * sin((lon2 - lon1) * pi / 360)^2
  2 * r * asin(pmin(1, sqrt(a)))
}

# ---- The base map every page starts from.
# minZoom/maxZoom are the live defect this fixes. maxZoom was 10 on the factories
# map, about 130 m to the pixel, at which two correct coordinates 300 m apart render
# as one dot and the pin underneath cannot be clicked. 16 is roughly 2 m to the
# pixel. The bounds are mainland China; the boundary layer is the China polygon
# clipped of India's officially claimed territory (see add_boundary_layers). ----
tracker_map <- function(min_zoom = MAP_MIN_ZOOM, max_zoom = MAP_MAX_ZOOM) {
  leaflet::leaflet(options = leaflet::leafletOptions(minZoom = min_zoom, maxZoom = max_zoom)) %>%
    leaflet::addProviderTiles(leaflet::providers$Esri.WorldGrayCanvas) %>%
    leaflet::fitBounds(lng1 = 73, lat1 = 18, lng2 = 135, lat2 = 53) %>%
    add_boundary_layers() %>%
    # Attached to the base map, so every map on the site gets it and no page can
    # ship a stack of pins the reader cannot reach. The hook runs after the widget
    # has drawn its markers, which is why it can find them.
    htmlwidgets::onRender(SPIDERFY_JS)
}

# ---- Make a stack of overlapping pins reachable without zooming. ----
# At the opening view one pixel is about 8 km, so pins that are correctly a few
# hundred metres apart -- the four Beijing labs, Qingyang's three sites, Wuhan's
# three -- land on the same pixel and only the topmost can be clicked. 53 pairs on
# the landing map overlap at that zoom and none do by zoom 14.
#
# Moving the coordinates was considered and rejected: a random offset large enough
# to see at the opening zoom (about 2 km) is larger than the real distances it would
# be drawn over, so it would turn true spatial relationships into noise, and it is
# random rather than repulsive, so it separates nothing reliably at any zoom. This
# is a screen-space problem and takes a screen-space answer.
#
# Clicking a stack fans it out around the point it was clicked, with a leg to each
# pin, and the next click opens that pin's popup. Nothing moves in the data: the
# markers are returned to their own coordinates on zoom, on a click elsewhere, or
# when a layer is switched off. Written here rather than taken from a library
# because these are CircleMarkers, which OverlappingMarkerSpiderfier does not
# support, and because leaflet.markercluster replaces the pins with numbered count
# bubbles, which would break the rule that a mark encodes its layer and nothing else.
SPIDERFY_JS <- "function(el, x, data) {
  var map = this;

  // Leaflet opens a bound popup from its own click listener, which would fire at
  // the same time as a spiderfy. The popup is taken off the marker and reopened by
  // hand below, so one click never both fans the stack out and opens a popup.
  var pins = [];
  map.eachLayer(function (l) {
    if (!(l instanceof L.CircleMarker) || !l.getPopup()) return;
    var p = l.getPopup();
    l.__popupContent = p.getContent();
    l.__popupOptions = p.options;
    l.unbindPopup();
    pins.push(l);
  });
  if (!pins.length) return;

  var legs = L.layerGroup().addTo(map);
  var open = [];

  function shown(m) { return map.hasLayer(m); }
  function pointOf(m) { return map.latLngToLayerPoint(m.__home || m.getLatLng()); }

  // Two pins touch when their centres are closer than the sum of their radii. The
  // radius is read from the marker rather than from the config, because the
  // factories map sizes a pin by compute and they are not all the same.
  function touching(a, b) {
    var gap = pointOf(a).distanceTo(pointOf(b));
    return gap <= (a.getRadius() + b.getRadius() + 2);
  }

  // Everything that touches the clicked pin, and everything that touches those, so
  // a chain of four labs fans out as one group rather than as two overlapping pairs.
  function stackAround(start) {
    var group = [start], queue = [start], seen = [start];
    while (queue.length) {
      var cur = queue.pop();
      pins.forEach(function (m) {
        if (seen.indexOf(m) !== -1 || !shown(m)) return;
        if (!touching(cur, m)) return;
        seen.push(m); group.push(m); queue.push(m);
      });
    }
    return group;
  }

  // A ring, not a spiral: no stack here is large enough to need one, and a ring
  // keeps every fanned pin the same distance from where the reader clicked.
  function ringAt(anchor, n, radius, turn) {
    var pts = [];
    for (var i = 0; i < n; i++) {
      var angle = (2 * Math.PI * i) / n - Math.PI / 2 + (turn || 0);
      pts.push(L.point(anchor.x + radius * Math.cos(angle),
                       anchor.y + radius * Math.sin(angle)));
    }
    return pts;
  }

  // The ring is drawn some way out from the anchor, so it can land a fanned pin on
  // top of a neighbour that was never close enough to be in the stack: on the
  // landing map that left one cluster pin unreachable however often it was clicked.
  // Widening the ring clears the neighbour without dragging it into the group,
  // which is what grouping everything the ring could touch did -- each pin added
  // widened the ring, which reached more pins, and dense areas collapsed into one
  // unusable fan. The search is bounded and falls back to the widest ring tried.
  function clearRing(anchor, group) {
    var outsiders = pins.filter(function (m) {
      return group.indexOf(m) === -1 && shown(m);
    });
    // The legend and the layer switch sit above the map pane, so a pin fanned
    // under one is as unreachable as a pin fanned under another pin. Three of the
    // landing map's pins failed exactly this way before the controls were counted
    // as obstacles: they fanned, drew their legs, and landed beneath the legend.
    var box = map.getContainer().getBoundingClientRect();
    var blocked = [];
    map.getContainer().querySelectorAll('.leaflet-control').forEach(function (c) {
      var r = c.getBoundingClientRect();
      if (r.width > 0) blocked.push(r);
    });
    function underControl(pt) {
      var cp = map.layerPointToContainerPoint(pt);
      var x = box.left + cp.x, y = box.top + cp.y;
      return blocked.some(function (r) {
        return x > r.left - 10 && x < r.right + 10 && y > r.top - 10 && y < r.bottom + 10;
      });
    }
    var base = Math.max(34, (22 * group.length) / (2 * Math.PI));
    // Widen the ring, and turn it, before giving up: turning frees a pin that a
    // wider ring only pushes further along the edge it was already caught on.
    for (var step = 0; step < 8; step++) {
      for (var turn = 0; turn < 4; turn++) {
        var pts = ringAt(anchor, group.length, base + step * 14,
                         (turn * Math.PI) / (2 * group.length));
        var clash = pts.some(function (pt, i) {
          if (underControl(pt)) return true;
          return outsiders.some(function (o) {
            return pt.distanceTo(pointOf(o)) < (group[i].getRadius() + o.getRadius() + 2);
          });
        });
        if (!clash) return pts;
      }
    }
    return ringAt(anchor, group.length, base + 8 * 14, 0);
  }

  function popupFor(m) {
    L.popup(m.__popupOptions).setLatLng(m.getLatLng())
      .setContent(m.__popupContent).openOn(map);
  }

  function collapse() {
    if (!open.length) return;
    open.forEach(function (m) { if (m.__home) { m.setLatLng(m.__home); m.__home = null; } });
    legs.clearLayers();
    open = [];
  }

  function fan(group, start) {
    var anchor = pointOf(start);
    var pts = clearRing(anchor, group);
    var from = map.layerPointToLatLng(anchor);
    group.forEach(function (m, i) {
      m.__home = m.getLatLng();
      var to = map.layerPointToLatLng(pts[i]);
      m.setLatLng(to);
      L.polyline([from, to],
                 { color: '#6b6b6b', weight: 1.5, opacity: 0.8, interactive: false })
        .addTo(legs);
    });
    open = group;
  }

  pins.forEach(function (m) {
    m.on('click', function (e) {
      L.DomEvent.stopPropagation(e);
      if (open.indexOf(m) !== -1) { popupFor(m); return; }
      collapse();
      var group = stackAround(m);
      if (group.length > 1) fan(group, m); else popupFor(m);
    });
  });

  // The fanned positions are computed in pixels, so they are wrong the moment the
  // view changes or the layer they belong to is switched off.
  map.on('zoomstart movestart click', collapse);
  map.on('overlayremove overlayadd', collapse);
}"

# ---- The one sentence every map page uses to tell the reader what a click on a
# stack of pins does. It lives here, not on four pages, because a behaviour
# described in four places drifts in three of them: this repo has already shipped
# six sentences whose twin went stale. Change the behaviour and change this once. ----
FANNED_PINS_SENTENCE <- paste0(
  "Where pins overlap, clicking the stack fans it out; click one of them for its ",
  "popup, and click the map to put them back."
)

# ---- The popup options every map uses. maxHeight makes a long popup scroll inside
# itself rather than run off the viewport. ----
tracker_popup_options <- function() {
  leaflet::popupOptions(maxWidth = 340, minWidth = 220, maxHeight = 400)
}

# ---- The row that says what this pin is, inside the popup rather than in a caption
# above the map. A caption is above a map the reader has already scrolled past; the
# caveat has to travel with the pin that needs it. ----
popup_point_row <- function(precision) {
  text <- location_point_text(precision)
  if (is.na(text)) text <- "not recorded"
  paste0('<div class="popup-row popup-point"><span class="popup-label">Map point:</span> ',
         text, "</div>")
}

# ---- Join names as prose: "A", "A and B", "A, B and C". Used by the sentence each
# map page prints above its map, saying which of its points are not the thing. It
# sits here rather than in one page's setup chunk because two pages now need it; it
# is outside the block kept in step with china-semicon, which has no such sentence. ----
and_list <- function(x) {
  if (length(x) <= 1) return(paste(x, collapse = ""))
  if (length(x) == 2) return(paste(x, collapse = " and "))
  paste0(paste(x[-length(x)], collapse = ", "), " and ", x[length(x)])
}

# ---- The link out of the popup to the entry's own page ----
popup_profile_row <- function(href, label = "Full Profile →") {
  paste0('<div class="popup-row" style="margin-top:6px;"><a href="', href,
         '" class="btn-detail">', label, "</a></div>")
}

# ---- The layer a pin belongs to.
#
# On a single-layer map the heading answers this. On the combined landing map it is
# the only thing a mark encodes, so it has to be in the popup too: colour alone
# cannot be read by every reader, and a pin clicked on a phone is often the first
# thing seen on the page. These three names are the ones the page's own legend and
# its layer toggles use, so a reader matches the popup to the control. ----
MAP_LAYER_LABELS <- c(
  factories = "AI factory",
  labs      = "Model developer"
)

# ---- One colour per layer, for the landing map alone.
#
# Deliberately not status_color, lab_category_color or hub_color: on the combined map
# colour says which layer, and reusing a within-layer palette would make the same hue
# mean "Operational" on one page and "AI factory" on another. The three are taken
# used by no other palette in this file, so no hue carries two meanings across the
# four maps, and they are far apart in hue as well as lightness. The mark styles the
# landing page draws — solid, ring, dashed — repeat the same distinction, so colour is
# not the only thing a reader has to go on. ----
# Query, for the "used by no other palette" claim:
#   grep -nE '"#[0-9A-Fa-f]{6}"' R/helpers.R
MAP_LAYER_COLORS <- c(
  factories = "#1b5e8c",
  labs      = "#b3541e"
)

map_layer_color <- function(layer) {
  if (is.null(layer) || is.na(layer) || !layer %in% names(MAP_LAYER_COLORS)) return("#757575")
  unname(MAP_LAYER_COLORS[[layer]])
}

map_layer_label <- function(layer) {
  if (is.null(layer) || is.na(layer) || !layer %in% names(MAP_LAYER_LABELS)) {
    return(NA_character_)
  }
  unname(MAP_LAYER_LABELS[[layer]])
}

popup_layer_row <- function(layer) {
  label <- map_layer_label(layer)
  if (is.na(label)) label <- "not recorded"
  paste0('<div class="popup-row popup-layer"><span class="popup-label">Layer:</span> ',
         label, "</div>")
}

# ---- Points two layers put close enough together to render as one pin.
#
# Exact equality was the wrong test. The Gui'an data centre cluster and
# guian-guizhou-hub-centre carry different numbers 0.25 m apart, which is one pin at
# every zoom the map allows. Two pins collide when the map cannot separate them: a
# question about metres and pixels, not about decimal places.
#
# scripts/validate_data.py warns on these; this resolves them at render time, so the
# landing map never carries a pin nobody can click. It takes the frame the page has
# already assembled, so it cannot disagree with what was drawn.
#
# Which pin stays: the larger object's. A cluster contains the sites inside it and a
# site contains nothing else this tracker maps, so where two layers land on one point
# the enclosing object is the one whose footprint honestly covers that spot, and the
# object inside it is reachable from its own layer's map and table. That is an order
# over layers, not a judgement about any pair, so the next such pair resolves the same
# way without a hand edit.
# Query: .venv/bin/python scripts/validate_data.py --offline | grep 'sits .* m from'
# energy left this order in January 2027 with the cluster pins. Two layers remain,
# and no pair of them has yet collided: a lab is an office and a factory is a hall,
# and nothing in the data puts one inside the other.
LAYER_FOOTPRINT_ORDER <- c("factories", "labs")

# Every pair of pins too close to be separately clickable, whichever layer each is
# on. The landing page asserts this is empty over the pins it actually draws, so the
# caption's promise that every pin can be clicked is checked rather than asserted.
pin_collisions <- function(pins, radius_px = LANDING_MARKER_RADIUS_PX) {
  empty <- data.frame(a_layer = character(0), a_name = character(0), a_id = character(0),
                      b_layer = character(0), b_name = character(0), b_id = character(0),
                      gap_m = numeric(0), needed_m = numeric(0),
                      stringsAsFactors = FALSE)
  if (nrow(pins) < 2) return(empty)
  # A frame without ids is named by its entries' names; the landing page passes both
  ids <- if (is.null(pins$id)) pins$name_en else pins$id
  rows <- list()
  for (j in seq(2, nrow(pins))) {
    for (i in seq_len(j - 1)) {
      gap <- great_circle_m(pins$lat[i], pins$lon[i], pins$lat[j], pins$lon[j])
      needed <- min_pin_separation_m((pins$lat[i] + pins$lat[j]) / 2, radius_px)
      if (gap >= needed) next
      rows[[length(rows) + 1]] <- data.frame(
        a_layer = pins$layer[i], a_name = pins$name_en[i], a_id = ids[i],
        b_layer = pins$layer[j], b_name = pins$name_en[j], b_id = ids[j],
        gap_m = gap, needed_m = needed, stringsAsFactors = FALSE)
    }
  }
  if (length(rows) == 0) return(empty)
  do.call(rbind, rows)
}

cross_layer_collisions <- function(pins, radius_px = LANDING_MARKER_RADIUS_PX) {
  hits <- pin_collisions(pins, radius_px)
  # Two pins of one layer too close together is that layer's own error, which the
  # validator refuses to let into the data at all, so it is not resolved here.
  hits <- hits[hits$a_layer != hits$b_layer, , drop = FALSE]
  keep_a <- match(hits$a_layer, LAYER_FOOTPRINT_ORDER) <=
    match(hits$b_layer, LAYER_FOOTPRINT_ORDER)
  data.frame(
    kept_layer   = ifelse(keep_a, hits$a_layer, hits$b_layer),
    kept_name    = ifelse(keep_a, hits$a_name, hits$b_name),
    hidden_layer = ifelse(keep_a, hits$b_layer, hits$a_layer),
    hidden_name  = ifelse(keep_a, hits$b_name, hits$a_name),
    hidden_id    = ifelse(keep_a, hits$b_id, hits$a_id),
    gap_m = hits$gap_m, needed_m = hits$needed_m,
    stringsAsFactors = FALSE)
}

# The closest two pins the map draws: the gap in metres, and the separation two pins
# need at that pair's own latitude. Reported in the caption so the margin the
# clickability claim rests on is visible rather than taken on trust, and measured
# where it is tightest rather than at an average latitude no pair sits at.
nearest_pin_pair <- function(pins, radius_px = LANDING_MARKER_RADIUS_PX) {
  if (nrow(pins) < 2) return(list(gap_m = NA_real_, needed_m = NA_real_))
  best <- Inf
  best_lat <- NA_real_
  for (j in seq(2, nrow(pins))) {
    i <- seq_len(j - 1)
    gaps <- great_circle_m(pins$lat[i], pins$lon[i], pins$lat[j], pins$lon[j])
    k <- which.min(gaps)
    if (gaps[k] < best) {
      best <- gaps[k]
      best_lat <- (pins$lat[i][k] + pins$lat[j]) / 2
    }
  }
  list(gap_m = best, needed_m = min_pin_separation_m(best_lat, radius_px))
}

# ---- What the landing map calls a layer whose pin it has had to leave out ----
HIDDEN_LAYER_NOUN <- c(
  factories = "AI factory",
  labs      = "model developer"
)

# =============================================================================
# Accelerators: maker links, graded figures and the index table
# =============================================================================

# ---- Domestic makers link to their china-semicon page; foreign ones are plain text ----
maker_link <- function(maker_id, maker_external, maker_name_en) {
  if (is.na(maker_id)) {
    return(if (is.na(maker_name_en)) maker_external else maker_name_en)
  }
  paste0('<a href="https://fabs-china.pranaykotas.com/design-firms/', maker_id, '.html">',
         maker_name_en, "</a>")
}

# ---- One figure from the specs block. `a` is one row of load_accelerators(). ----
accelerator_spec_html <- function(a, text) {
  # A roadmap figure printed bare in a table reads as a datasheet figure, whatever
  # the note says further down the page: the keynote this tracker's Ascend 950DT
  # figures come from is written in the future tense throughout ("will deliver",
  # "will reach"), and the cell is where a skimming reader stops.
  if (isTRUE(a$specs_as_announced)) text <- paste0(text, ", as announced")
  graded_claim_html(text, a$specs_grade, a$specs_claimant, a$specs_inference_note)
}

# A sparsity figure says so in its own text, so it cannot travel without the label
accelerator_peak_html <- function(a) {
  if (is.na(a$peak_flops_p)) return("Not recorded")
  sparsity <- if (isTRUE(a$sparsity_enabled)) ", with structural sparsity enabled" else ""
  # The source's hedge is part of the claim: a ceiling printed bare reads as a measurement
  hedge <- if (is.na(a$specs_qualifier)) "" else paste0(a$specs_qualifier, " ")
  accelerator_spec_html(a, paste0(hedge, format_number(a$peak_flops_p), " PFLOPS (",
                                  a$precision, sparsity, ")"))
}

accelerator_memory_html <- function(a) {
  if (is.na(a$memory_gb)) return("Not recorded")
  type <- if (is.na(a$memory_type)) "memory" else a$memory_type
  # Memory takes a hedge for the same reason peak compute does: where a maker lists
  # more than one capacity for one part, the larger one printed bare overstates
  # every card that is not the top configuration.
  hedge <- if (is.na(a$memory_qualifier)) "" else paste0(a$memory_qualifier, " ")
  accelerator_spec_html(a, paste0(hedge, format_number(a$memory_gb), " GB of ", type))
}

# ---- Listing table. Dense and sparsity figures have separate columns and sort
# keys, so that sorting can never rank one against the other. ----
accelerator_index_table <- function(df) {
  rows <- lapply(seq_len(nrow(df)), function(i) {
    a <- df[i, ]
    sparse <- isTRUE(a$sparsity_enabled)
    peak <- accelerator_peak_html(a)
    zh <- if (is.na(a$name_zh) || a$name_zh == a$name_en) "" else paste0("<br/>", a$name_zh)
    data.frame(
      Name = paste0('<a href="accelerators/', a$id, '.html">', a$name_en, "</a>", zh),
      Maker = maker_link(a$maker_id, a$maker_external, a$maker_name_en),
      Origin = a$origin,
      Workload = a$workload,
      dense = if (sparse) "Not recorded" else peak,
      sparse = if (sparse) peak else "\u2014",
      Memory = accelerator_memory_html(a),
      Grade = evidence_grade_badge_html(a$entry_grade),
      # Hidden sort keys
      dense_flops = if (sparse) NA_real_ else a$peak_flops_p,
      sparse_flops = if (sparse) a$peak_flops_p else NA_real_,
      memory_gb = a$memory_gb,
      grade_rank = match(a$entry_grade, GRADE_ORDER)
    )
  })
  table <- do.call(rbind, rows)
  renamed <- c(dense = "Peak PFLOPS, dense", sparse = "Peak PFLOPS, with sparsity", Grade = "Entry grade")
  names(table)[match(names(renamed), names(table))] <- renamed
  table
}

# =============================================================================
# Labs and models: graded figures, the silicon join and the cadence chart
# =============================================================================

# ---- The shades of the cadence chart. "Not disclosed" is an explicit level and
# never a gap: `trained_on` is empty on most releases, and a chart that simply
# left those points out, or left them in an unlabelled default colour, would
# read as though the silicon were known (and, in this field, Nvidia). ----
SILICON_ORIGIN_LEVELS <- c("Domestic", "Foreign", "Domestic and foreign", "Not disclosed")
SILICON_ORIGIN_COLOURS <- c("Domestic" = "#620d3c", "Foreign" = "#1565C0",
                            "Domestic and foreign" = "#6A1B9A",
                            "Not disclosed" = "#8C8480")

# ---- The origin of the silicon a release was trained on, one value per model ----
# Reading the shade off `trained_on` alone understates a mixed disclosure, because
# that field holds only the halves that resolve to a SKU. DeepSeek said V4.1-Flash
# "was jointly trained on NVIDIA and Ascend 950DT GPUs": the 950DT resolves, the bare
# word "NVIDIA" names no SKU and so cannot be listed, and one resolved id would
# otherwise shade the point "Domestic" — the chart contradicting the developer on the
# strength of a gap in this tracker's own register. `unresolved_origins` on the
# trained_on block carries the origins the disclosure names that no id covers, and
# they count towards the shade exactly as a resolved id does.
model_silicon_origin <- function(models_df, accelerators_df) {
  origin_of <- setNames(accelerators_df$origin, accelerators_df$id)
  unresolved <- models_df$trained_on_unresolved_origins %||%
    vector("list", length(models_df$trained_on))
  origins <- vapply(seq_along(models_df$trained_on), function(i) {
    ids <- models_df$trained_on[[i]]
    ids <- ids[!is.na(ids) & nzchar(ids)]
    found <- unique(unname(origin_of[ids]))
    named <- unlist(unresolved[[i]] %||% character(0))
    found <- unique(c(found[!is.na(found)], named[!is.na(named) & nzchar(named)]))
    if (length(found) == 0) return("Not disclosed")
    if (length(found) > 1) return("Domestic and foreign")
    found
  }, character(1))
  factor(origins, levels = SILICON_ORIGIN_LEVELS)
}

# ---- Open-weight release cadence by lab, shaded by the silicon each was trained
# on. `labs_df` is optional and only relabels the y axis with lab names. ----
model_cadence_plot <- function(models_df, accelerators_df, labs_df = NULL) {
  plot_data <- models_df
  plot_data$origin <- model_silicon_origin(models_df, accelerators_df)
  label <- plot_data$developer_id
  if (!is.null(labs_df) && nrow(labs_df) > 0) {
    matched <- setNames(labs_df$name_en, labs_df$id)[plot_data$developer_id]
    label <- ifelse(is.na(matched), plot_data$developer_id, unname(matched))
  }
  plot_data$lab <- label
  plot_data <- plot_data[!is.na(plot_data$release_date), ]

  undisclosed <- sum(plot_data$origin == "Not disclosed")
  caption <- if (nrow(plot_data) == 0) "No dated releases are recorded yet." else {
    paste0(undisclosed, " of ", nrow(plot_data),
           " releases here disclose no training hardware at all. Grey is missing ",
           "evidence, not a finding about the chips used.")
  }
  # A saved or shared chart keeps the credit for the dates that are Epoch AI's
  from_epoch <- sum(plot_data$release_date_claimant %in% "Epoch AI")
  if (from_epoch > 0) {
    caption <- paste0(caption, "\n", from_epoch, " of ", nrow(plot_data),
                      " release dates are from Epoch AI, 'Data on AI models' (epoch.ai), CC BY 4.0.")
  }

  ggplot2::ggplot(plot_data, ggplot2::aes(x = release_date, y = lab, colour = origin)) +
    ggplot2::geom_point(size = 3.4, alpha = 0.9) +
    ggplot2::scale_colour_manual(values = SILICON_ORIGIN_COLOURS, name = "Silicon disclosed") +
    ggplot2::scale_x_date(date_labels = "%b %Y") +
    ggplot2::labs(x = NULL, y = NULL,
                  title = "Model releases by lab, shaded by the silicon disclosed",
                  caption = caption) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(panel.grid.minor = ggplot2::element_blank(),
                   plot.caption = ggplot2::element_text(hjust = 0, colour = "#555555"),
                   legend.position = "top")
}

# ---- Parameter counts are stored in billions, so they read the same way across
# an 8B dense model and a 1,000B MoE one ----
format_params <- function(billions) {
  if (is.na(billions)) return("Not disclosed")
  paste0(format(billions, big.mark = ",", trim = TRUE), "B")
}

# ---- data/model_stats.yml, generated by scripts/fetch_model_stats.py ----
load_model_stats <- function(path = "data/model_stats.yml") {
  raw <- if (file.exists(path)) yaml::read_yaml(path) else NULL
  list(as_of = as.Date(raw$as_of %||% NA), models = raw$models %||% list())
}

# ---- Whether the entered accelerator names and Epoch's comma-separated list
# differ. Names match whole words only, so "910" is not "910C". Mirrors
# hardware_differs() in scripts/fetch_model_stats.py; both suites read
# tests/fixtures/hardware_match_cases.yml. ----
hardware_differs <- function(names, hardware) {
  words <- function(x) {
    parts <- strsplit(tolower(x), "[^a-z0-9]+")[[1]]
    paste0(" ", paste(parts[nzchar(parts)], collapse = " "), " ")
  }
  items <- vapply(strsplit(hardware, ",")[[1]], words, character(1))
  found <- vapply(names, function(n) any(grepl(words(n), items, fixed = TRUE)), logical(1))
  length(items) != length(names) || !all(found)
}

# ---- Where a value entered in models.yml and Epoch AI's both exist and differ.
# The entered value stays the headline; Epoch's is printed in Epoch's voice. The
# rules mirror find_disagreements() in scripts/fetch_model_stats.py. ----
epoch_differences <- function(m, stat, accelerators_df) {
  lines <- character(0)
  add <- function(label, entered, theirs) {
    lines <<- c(lines, paste0("- <strong>", label, ":</strong> entered here as ", entered, ". ",
                              graded_claim_html(theirs, "press", "Epoch AI")))
  }
  # models.yml counts in billions, Epoch in single parameters
  counts <- function(label, entered, theirs) {
    if (is.na(entered) || is.null(theirs)) return(invisible())
    if (abs(entered - theirs / 1e9) > 1e-6) {
      add(label, format_params(entered), format_params(theirs / 1e9))
    }
  }
  counts("Total parameters", m$params_total, stat$parameters)
  counts("Activated parameters", m$params_active, stat$active_parameters)
  if (!is.na(m$weights) && !is.null(stat$open_weights) &&
      (m$weights == "Closed") == (stat$open_weights == "Yes")) {
    add("Weights", m$weights, paste("open weights:", stat$open_weights))
  }
  if (!is.na(m$release_date) && !is.null(stat$publication_date) &&
      format(m$release_date) != stat$publication_date) {
    add("Release date", format(m$release_date, "%d %B %Y"),
        format(as.Date(stat$publication_date), "%d %B %Y"))
  }
  ids <- m$trained_on[[1]]
  hardware <- stat$training_hardware
  if (length(ids) > 0 && !is.null(hardware)) {
    names_by_id <- setNames(accelerators_df$name_en, accelerators_df$id)
    shown <- vapply(ids, function(id) name_or(names_by_id, id), character(1))
    if (hardware_differs(shown, hardware)) {
      add("Trained on", paste(shown, collapse = ", "), hardware)
    }
  }
  lines
}

# ---- Hugging Face's own 30-day count for one repository, in its voice. The
# sentence says whose number it is, so the badge cannot read as an endorsement ----
hf_downloads_line <- function(stat) {
  if (isTRUE(stat$fetch_failed)) {
    return(paste0("The Hugging Face download count for the repository ", stat$repo,
                  " could not be fetched."))
  }
  if (is.null(stat$downloads)) return("")
  graded_claim_html(paste0("the platform's own download count for the repository ", stat$repo,
                           " alone was ", format_number(stat$downloads),
                           " in the 30 days to ", format(as.Date(stat$as_of), "%d %b %Y")),
                    stat$evidence_grade, stat$claimant)
}

# ---- The graded figures shown on a model page. `m` is one row of load_models(). ----
model_params_html <- function(m) {
  if (is.na(m$params_total)) return("Not disclosed")
  text <- paste(format_params(m$params_total), "parameters in total")
  if (!is.na(m$params_active)) {
    text <- paste0(text, ", ", format_params(m$params_active), " activated per token")
  }
  graded_claim_html(text, m$params_total_grade, m$params_total_claimant,
                    m$params_total_inference_note)
}

model_weights_html <- function(m) {
  if (is.na(m$weights)) return("Not disclosed")
  licence <- if (is.na(m$weights_licence)) "" else paste0(" (", m$weights_licence, ")")
  graded_claim_html(paste0(m$weights, licence), m$weights_grade, m$weights_claimant,
                    m$weights_inference_note)
}

# An absent release date is an absence of evidence, not a developer declining to
# give one, so it reads "Not recorded" here — the wording the accelerator cells use
# — and never "Not disclosed", which would put a refusal in a developer's mouth.
model_release_html <- function(m) {
  if (is.na(m$release_date)) return("Not recorded")
  graded_claim_html(format(m$release_date, "%d %B %Y"), m$release_date_grade,
                    m$release_date_claimant, m$release_date_inference_note)
}

# ---- The silicon join, in the voice of whoever disclosed it ----
# `prefix` is the path back to the site root from the page this cell lands on:
# "../" from a profile page under models/ or labs/, "" from a root-level index.
# The link is HTML, not markdown, because this value is also placed directly
# into a DT table, where markdown is printed literally rather than rendered.
model_trained_on_html <- function(m, accelerators_df, prefix = "../") {
  ids <- m$trained_on[[1]]
  ids <- ids[!is.na(ids) & nzchar(ids)]
  if (length(ids) == 0) return("Not disclosed")
  names_by_id <- setNames(accelerators_df$name_en, accelerators_df$id)
  links <- vapply(ids, function(id) {
    shown <- name_or(names_by_id, id)
    paste0('<a href="', prefix, 'accelerators/', id, '.html">', shown, "</a>")
  }, character(1))
  graded_claim_html(paste(links, collapse = ", "), m$trained_on_grade,
                    m$trained_on_claimant, m$trained_on_inference_note)
}

# ---- A claimed score is never this tracker's measurement. Every row is printed
# in its claimant's voice and badged, and the heading says so. ----
benchmark_claims_html <- function(claims) {
  if (length(claims) == 0) return("No benchmark score is recorded for this release.")
  rows <- vapply(claims, function(claim) {
    metric <- if (is.null(claim$metric)) "" else paste0(" (", claim$metric, ")")
    text <- paste0(claim$benchmark, metric, ": ", claim$score)
    line <- paste("-", graded_claim_html(text, claim$evidence_grade, claim$claimant %||% NA,
                                         claim$inference_note %||% NA))
    # The caveat on a score is this tracker's, so it sits outside the claimant's voice
    if (!is.null(claim$note) && nzchar(trimws(claim$note))) {
      line <- paste0(line, "\n    - <strong>Tracker's note:</strong> ", trimws(claim$note))
    }
    line
  }, character(1))
  paste(rows, collapse = "\n")
}

# ---- Listing tables ----
model_index_table <- function(df, accelerators_df, labs_df) {
  lab_names <- setNames(labs_df$name_en, labs_df$id)
  rows <- lapply(seq_len(nrow(df)), function(i) {
    m <- df[i, ]
    zh <- if (is.na(m$name_zh) || m$name_zh == m$name_en) "" else paste0("<br/>", m$name_zh)
    developer <- name_or(lab_names, m$developer_id)
    data.frame(
      Model = paste0('<a href="models/', m$id, '.html">', m$name_en, "</a>", zh),
      Developer = paste0('<a href="labs/', m$developer_id, '.html">', developer, "</a>"),
      Released = model_release_html(m),
      Weights = model_weights_html(m),
      Architecture = if (is.na(m$architecture)) "Not recorded" else m$architecture,
      Parameters = model_params_html(m),
      Silicon = model_trained_on_html(m, accelerators_df, prefix = ""),
      Grade = evidence_grade_badge_html(m$entry_grade),
      released_on = as.numeric(m$release_date),
      params = m$params_total,
      grade_rank = match(m$entry_grade, GRADE_ORDER)
    )
  })
  table <- do.call(rbind, rows)
  renamed <- c(Silicon = "Trained on", Grade = "Entry grade")
  names(table)[match(names(renamed), names(table))] <- renamed
  table
}

# ---- Marker colour for a lab's category. A lab's category is not a factory's
# ownership category, so category_color() is the wrong palette and is left alone. ----
lab_category_color <- function(category) {
  switch(category,
    "Independent Lab"      = "#620d3c",
    "Tech-Giant Programme" = "#1565C0",
    "Industry Incumbent"   = "#2f6b4a",
    "Academic/Institute"   = "#f1a222",
    "#757575"
  )
}

# ---- The models one lab has released, newest first, each a link to its page.
#
# This is the map's answer to "make the model points clickable". A model is not a
# place — it is released, not sited — so the only geography the data honestly has is
# the developer's, and the way to reach a model from a map is through the lab that
# shipped it.
#
# Counts are lopsided: one lab has ten releases and seven have one.
# Query: table(load_models("data/models.yml")$developer_id)
# Ten lines of about 20 px sit inside the 400 px popup the tracker uses, so ten are
# listed in full rather than trimmed to the newest few: a popup that lists three of
# ten and sends the reader elsewhere for the rest answers the request half way, and
# the lab page is one click away either side of that choice. `max_shown` is the guard
# for the lab that eventually ships forty: past it the popup leads with the newest
# and says how many it is not showing, so the profile link can never be pushed out of
# reach. No lab reaches it today.
lab_models_html <- function(models_df, lab_id, prefix = "", max_shown = 12) {
  rows <- models_df[!is.na(models_df$developer_id) & models_df$developer_id == lab_id, ]
  if (nrow(rows) == 0) {
    return('<div class="popup-row"><span class="popup-label">Models tracked:</span> none yet</div>')
  }
  # Newest first; a release with no dated row sorts last rather than first
  rows <- rows[order(rows$release_date, decreasing = TRUE, na.last = TRUE), ]
  shown <- head(rows, max_shown)
  dates <- ifelse(is.na(shown$release_date), "", paste0(" <span class=\"popup-muted\">",
                                                        format(shown$release_date, "%b %Y"), "</span>"))
  items <- paste0('<li><a href="', prefix, "models/", shown$id, '.html">',
                  htmltools::htmlEscape(shown$name_en), "</a>", dates, "</li>")
  label <- if (nrow(rows) == 1) "Model tracked (1)" else paste0("Models tracked (", nrow(rows), ")")
  more <- if (nrow(rows) > max_shown) {
    paste0('<div class="popup-row popup-muted">and ', nrow(rows) - max_shown,
           " more on the lab's page</div>")
  } else ""
  paste0('<div class="popup-row"><span class="popup-label">', label, "</span></div>",
         '<ul class="popup-models">', paste(items, collapse = ""), "</ul>", more)
}

lab_index_table <- function(df, models_df) {
  releases <- if (nrow(models_df) == 0) character(0) else models_df$developer_id
  rows <- lapply(seq_len(nrow(df)), function(i) {
    l <- df[i, ]
    zh <- if (is.na(l$name_zh) || l$name_zh == l$name_en) "" else paste0("<br/>", l$name_zh)
    data.frame(
      Lab = paste0('<a href="labs/', l$id, '.html">', l$name_en, "</a>", zh),
      Category = l$category,
      Parent = if (is.na(l$parent_org)) "None recorded" else l$parent_org,
      Listing = if (is.na(l$listing_status)) "Not recorded" else l$listing_status,
      Releases = sum(releases == l$id),
      Grade = evidence_grade_badge_html(l$entry_grade),
      grade_rank = match(l$entry_grade, GRADE_ORDER)
    )
  })
  table <- do.call(rbind, rows)
  names(table)[names(table) == "Grade"] <- "Entry grade"
  names(table)[names(table) == "Releases"] <- "Releases tracked"
  table
}

# =============================================================================
# Loaders: one row per entry. An absent or empty file gives zero rows with the
# same columns, because some datasets do not exist yet. The validator, not the
# loader, is what catches a file that should be there.
# =============================================================================

# ---- Read one dataset and flatten it with `row`, a function of one entry ----
load_dataset <- function(path, key, row) {
  raw <- if (file.exists(path)) yaml::read_yaml(path) else NULL
  # Content under a mistyped key must not pass for an empty dataset
  if (length(raw) > 0 && !key %in% names(raw)) {
    stop(path, " has no top-level '", key, "' key")
  }
  entries <- raw[[key]]
  if (length(entries) == 0) return(row(list())[0, ])
  stop_on_duplicate_ids(entries, path)
  bind_rows(lapply(entries, row))
}

# ---- A fact may be a bare value or a graded block {value, evidence_grade} ----
field_value <- function(x) {
  if (is.list(x) && !is.null(names(x))) x[["value"]] else x
}

# ---- One part of a graded block; NA when the fact is bare or absent ----
block_part <- function(x, part) {
  if (is.list(x) && !is.null(names(x))) x[[part]] %||% NA_character_ else NA_character_
}

# ---- <field>_grade, _claimant and _inference_note columns for bare-or-graded fields ----
graded_columns <- function(e, fields) {
  columns <- list()
  for (field in fields) {
    columns[[paste0(field, "_grade")]]          <- block_part(e[[field]], "evidence_grade")
    columns[[paste0(field, "_claimant")]]       <- block_part(e[[field]], "claimant")
    columns[[paste0(field, "_inference_note")]] <- block_part(e[[field]], "inference_note")
  }
  as_tibble(columns)
}

# ---- Columns every dataset shares ----
common_columns <- function(e, key_facts) {
  # Dated sources only: with none dated, max_source_date gives -Inf rather than NA
  latest <- max_source_date(Filter(function(s) !is.null(s$date), e$sources))
  tibble(
    id                 = e$id %||% NA_character_,
    name_en            = e$name_en %||% NA_character_,
    name_zh            = e$name_zh %||% NA_character_,
    name_pinyin        = e$name_pinyin %||% NA_character_,
    entry_grade        = entry_grade(e, key_facts),
    significance       = e$narrative$significance %||% "",
    sources            = list(e$sources %||% list()),
    latest_source_date = latest,
    last_verified      = as.Date(e$last_verified %||% NA)
  )
}

load_factories <- function(path = "data/factories.yml") {
  load_dataset(path, "factories", function(f) {
    bind_cols(common_columns(f, FACTORY_KEY_FACTS), tibble(
      operator_en            = f$operator_en %||% NA_character_,
      operator_zh            = f$operator_zh %||% NA_character_,
      partners               = list(unlist(f$partners) %||% character(0)),
      city                   = f$location$city %||% NA_character_,
      province               = f$location$province %||% NA_character_,
      lat                    = f$location$lat %||% NA_real_,
      lon                    = f$location$lon %||% NA_real_,
      location_precision     = f$location$precision %||% NA_character_,
      location_precision_note = f$location$precision_note %||% NA_character_,
      type                   = f$type %||% NA_character_,
      category               = f$category %||% NA_character_,
      hub                    = f$hub %||% NA_character_,
      status                 = f$status$value %||% NA_character_,
      status_grade           = f$status$evidence_grade %||% NA_character_,
      status_inference_note  = f$status$inference_note %||% NA_character_,
      status_claimant = f$status$claimant %||% NA_character_,
      claimed_flops_p        = as.numeric(f$compute$claimed_flops_p %||% NA),
      carrying_capacity_flops_p = as.numeric(f$compute$carrying_capacity_flops_p %||% NA),
      carrying_capacity_qualifier = f$compute$carrying_capacity_qualifier %||% NA_character_,
      precision              = f$compute$precision %||% NA_character_,
      compute_qualifier      = f$compute$qualifier %||% NA_character_,
      compute_no_figure_reason = f$compute$no_figure_reason %||% NA_character_,
      compute_grade          = f$compute$evidence_grade %||% NA_character_,
      compute_inference_note = f$compute$inference_note %||% NA_character_,
      compute_claimant = f$compute$claimant %||% NA_character_,
      accelerators           = list(f$accelerators %||% list()),
      capacity_mw            = as.numeric(f$power$capacity_mw %||% NA),
      pue                    = as.numeric(f$power$pue %||% NA),
      pue_qualifier          = f$power$pue_qualifier %||% NA_character_,
      power_grade            = f$power$evidence_grade %||% NA_character_,
      power_inference_note   = f$power$inference_note %||% NA_character_,
      power_claimant = f$power$claimant %||% NA_character_,
      investment_rmb_100m    = as.numeric(f$investment$total_rmb_100m %||% NA),
      investment_usd_million = as.numeric(f$investment$total_usd_million %||% NA),
      investment_source      = f$investment$source %||% "Not disclosed",
      investment_basis       = f$investment$basis %||% NA_character_,
      investment_scope       = f$investment$scope %||% NA_character_,
      investment_grade       = f$investment$evidence_grade %||% NA_character_,
      investment_inference_note = f$investment$inference_note %||% NA_character_,
      investment_claimant = f$investment$claimant %||% NA_character_,
      utilisation            = f$utilisation$state %||% "Unknown",
      utilisation_grade      = f$utilisation$evidence_grade %||% NA_character_,
      utilisation_inference_note = f$utilisation$inference_note %||% NA_character_,
      utilisation_claimant = f$utilisation$claimant %||% NA_character_,
      what_it_runs           = f$narrative$what_it_runs %||% ""
    ))
  })
}

load_accelerators <- function(path = "data/accelerators.yml") {
  load_dataset(path, "accelerators", function(a) {
    bind_cols(common_columns(a, ACCELERATOR_KEY_FACTS), tibble(
      maker_id                = a$maker_id %||% NA_character_,
      maker_external          = a$maker_external %||% NA_character_,
      maker_name_en           = a$maker_name_en %||% NA_character_,
      origin                  = a$origin %||% NA_character_,
      generation              = a$generation %||% NA_character_,
      announced_date          = as.Date(a$announced_date %||% NA),
      mass_production_date    = as.Date(a$mass_production_date$value %||% NA),
      mass_production_grade   = a$mass_production_date$evidence_grade %||% NA_character_,
      mass_production_note    = a$mass_production_date$note %||% NA_character_,
      mass_production_claimant = a$mass_production_date$claimant %||% NA_character_,
      mass_production_inference_note = a$mass_production_date$inference_note %||% NA_character_,
      peak_flops_p            = as.numeric(a$specs$peak_flops_p %||% NA),
      precision               = a$specs$precision %||% NA_character_,
      specs_qualifier         = a$specs$qualifier %||% NA_character_,
      memory_qualifier        = a$specs$memory_qualifier %||% NA_character_,
      # TRUE means every figure in the block is an announcement, not a datasheet
      specs_as_announced      = isTRUE(a$specs$as_announced),
      # TRUE means peak_flops_p is not comparable with a dense figure
      sparsity_enabled        = as.logical(a$specs$sparsity_enabled %||% NA),
      memory_gb               = as.numeric(a$specs$memory_gb %||% NA),
      memory_type             = a$specs$memory_type %||% NA_character_,
      interconnect            = a$specs$interconnect %||% NA_character_,
      power_w                 = as.numeric(a$specs$power_w %||% NA),
      specs_grade             = a$specs$evidence_grade %||% NA_character_,
      specs_note              = a$specs$note %||% NA_character_,
      specs_claimant          = a$specs$claimant %||% NA_character_,
      specs_inference_note    = a$specs$inference_note %||% NA_character_,
      foundry                 = a$fabrication$foundry %||% NA_character_,
      node                    = a$fabrication$node %||% NA_character_,
      fabrication_grade       = a$fabrication$evidence_grade %||% NA_character_,
      fabrication_note        = a$fabrication$note %||% NA_character_,
      fabrication_claimant    = a$fabrication$claimant %||% NA_character_,
      fabrication_inference_note = a$fabrication$inference_note %||% NA_character_,
      fabrication_gap_note    = a$narrative$fabrication_note %||% NA_character_,
      workload                = a$workload %||% NA_character_,
      export_control_status   = a$export_control_status$value %||% NA_character_,
      export_control_grade    = a$export_control_status$evidence_grade %||% NA_character_,
      export_control_claimant = a$export_control_status$claimant %||% NA_character_,
      export_control_note     = a$export_control_status$note %||% NA_character_,
      export_control_section_title = a$export_control_status$section_title %||% "Export Control",
      export_control_inference_note = a$export_control_status$inference_note %||% NA_character_,
      performance_claims      = a$narrative$performance_claims %||% ""
    ))
  })
}

# The two datasets below have no file yet; they carry only the columns the spec
# names clearly. Add columns when the YAML is written.

load_labs <- function(path = "data/labs.yml") {
  load_dataset(path, "labs", function(l) {
    bind_cols(common_columns(l, LAB_KEY_FACTS), tibble(
      category              = l$category %||% NA_character_,
      parent_org            = l$parent_org %||% NA_character_,
      listing_status        = l$listing_status %||% NA_character_,
      city                  = l$location$city %||% NA_character_,
      province              = l$location$province %||% NA_character_,
      # A lab is a pin on labs.qmd's map, on the same columns a factory carries
      lat                   = l$location$lat %||% NA_real_,
      lon                   = l$location$lon %||% NA_real_,
      location_precision    = l$location$precision %||% NA_character_,
      location_precision_note = l$location$precision_note %||% NA_character_,
      founded               = as.Date(l$founded %||% NA),
      funding               = field_value(l$funding) %||% NA_character_,
      funding_usd_million   = as.numeric(l$funding$usd_million %||% NA),
      funding_rmb_100m      = as.numeric(l$funding$rmb_100m %||% NA),
      funding_round         = l$funding$round %||% NA_character_,
      funding_as_of         = as.Date(l$funding$as_of %||% NA),
      valuation             = field_value(l$valuation) %||% NA_character_,
      valuation_usd_million = as.numeric(l$valuation$usd_million %||% NA),
      valuation_rmb_100m    = as.numeric(l$valuation$rmb_100m %||% NA),
      valuation_as_of       = as.Date(l$valuation$as_of %||% NA),
      compute_disclosed     = field_value(l$compute_disclosed) %||% NA_character_,
      compute_accelerators  = list(as.character(unlist(l$compute_disclosed$accelerators))),
      compute_factories     = list(as.character(unlist(l$compute_disclosed$factories))),
      headcount             = as.numeric(field_value(l$headcount) %||% NA),
      headcount_as_of       = as.Date(l$headcount$as_of %||% NA),
      what_it_builds        = l$narrative$what_it_builds %||% ""
    ), graded_columns(l, c("funding", "valuation", "compute_disclosed", "headcount")),
    tibble(funding_note = block_part(l$funding, "note"),
           valuation_note = block_part(l$valuation, "note"),
           compute_disclosed_note = block_part(l$compute_disclosed, "note"),
           headcount_note = block_part(l$headcount, "note")))
  })
}

load_models <- function(path = "data/models.yml") {
  load_dataset(path, "models", function(m) {
    bind_cols(common_columns(m, MODEL_KEY_FACTS), tibble(
      developer_id     = m$developer_id %||% NA_character_,
      release_date     = as.Date(field_value(m$release_date) %||% NA),
      weights          = field_value(m$weights) %||% NA_character_,
      params_total     = as.numeric(field_value(m$params_total) %||% NA),
      weights_licence  = m$weights$licence %||% NA_character_,
      weights_licence_url = m$weights$licence_url %||% NA_character_,
      params_active    = as.numeric(field_value(m$params_active) %||% NA),
      architecture     = m$architecture %||% NA_character_,
      modality         = m$modality %||% NA_character_,
      trained_on       = list(as.character(unlist(field_value(m$trained_on)))),
      # Origins the disclosure names but no id in trained_on covers. See
      # model_silicon_origin(): a chart may not drop half a mixed disclosure.
      trained_on_unresolved_origins =
        list(as.character(unlist(
          if (is.list(m$trained_on)) m$trained_on$unresolved_origins %||% character(0)
          else character(0)))),
      benchmark_claims = list(m$benchmark_claims %||% list()),
      channels         = list(as.character(unlist(m$distribution$channels))),
      downloads        = as.numeric(m$distribution$downloads %||% NA),
      downloads_as_of  = as.Date(m$distribution$as_of %||% NA),
      epoch_model_name = m$epoch_model_name %||% NA_character_,
      what_it_is       = m$narrative$what_it_is %||% ""
    ), graded_columns(m, c("release_date", "weights", "params_total", "params_active",
                           "trained_on")),
    tibble(release_date_note = block_part(m$release_date, "note"),
           weights_note      = block_part(m$weights, "note"),
           params_total_note = block_part(m$params_total, "note"),
           params_active_note = block_part(m$params_active, "note"),
           trained_on_note   = block_part(m$trained_on, "note")))
  })
}

# Spec section 6 names no key facts for hubs, so entry_grade is always NA. An entry
# is a national hub node, which spans provinces: it carries a list of them and a
# list of its data centre clusters, not one coordinate. Supporting data, not a
# layer — this was data/energy.yml until January 2027, and held no energy.
load_hubs <- function(path = "data/hubs.yml") {
  load_dataset(path, "hubs", function(e) {
    bind_cols(common_columns(e, character(0)), tibble(
      provinces   = list(as.character(unlist(e$provinces))),
      clusters    = list(e$clusters %||% list()),
      designation = field_value(e$designation) %||% NA_character_,
      role        = field_value(e$role) %||% NA_character_,
      pue_max     = as.numeric(e$targets$pue_max %||% NA),
      pue_qualifier = e$targets$pue_qualifier %||% NA_character_,
      rack_utilisation_min_pct = as.numeric(e$targets$rack_utilisation_min_pct %||% NA)
    ), graded_columns(e, c("designation", "role", "targets")),
    tibble(designation_note = block_part(e$designation, "note"),
           role_note        = block_part(e$role, "note"),
           targets_note     = block_part(e$targets, "note")))
  })
}

# ---- energy.yml: generation built to supply compute.
#
# The key facts are the ones a reader of this layer came for: how much generation,
# of what, and whether it is running. An entry carries no location, so none is read
# here and no energy row ever reaches a map.
ENERGY_KEY_FACTS <- c("generation", "supply_model", "investment")

load_energy <- function(path = "data/energy.yml") {
  load_dataset(path, "energy", function(e) {
    gen <- e$generation %||% list()
    sto <- e$storage %||% list()
    bind_cols(common_columns(e, ENERGY_KEY_FACTS), tibble(
      developer_en      = e$developer_en %||% NA_character_,
      developer_zh      = e$developer_zh %||% NA_character_,
      province          = e$province %||% NA_character_,
      status            = e$status %||% NA_character_,
      serves_hub        = e$serves_hub %||% NA_character_,
      serves_cluster_en = e$serves_cluster_en %||% NA_character_,
      serves_factories  = list(as.character(unlist(e$serves_factories %||% character(0)))),
      total_mw          = as.numeric(gen$total_mw %||% NA),
      wind_mw           = as.numeric(gen$wind_mw %||% NA),
      solar_mw          = as.numeric(gen$solar_mw %||% NA),
      generation_phase  = gen$phase %||% NA_character_,
      capacity_note     = gen$capacity_note %||% NA_character_,
      planned_total_mw  = as.numeric(e$planned_total_mw %||% NA),
      planned_total_note = e$planned_total_note %||% NA_character_,
      storage_power_mw  = as.numeric(sto$power_mw %||% NA),
      storage_energy_mwh = as.numeric(sto$energy_mwh %||% NA),
      storage_note      = sto$note %||% NA_character_,
      supply_model      = field_value(e$supply_model) %||% NA_character_,
      # Generation and demand are different quantities, and the sources mix them.
      # They are separate columns so that no caller can total one with the other.
      annual_generation_gwh = as.numeric(e$annual_generation_gwh %||% NA),
      demand_served_gwh     = as.numeric(e$demand_served_gwh %||% NA),
      share_of_park_demand_pct = as.numeric(e$share_of_park_demand_pct %||% NA),
      investment_rmb_100m = as.numeric(e$investment$total_rmb_100m %||% NA),
      investment_basis    = e$investment$basis %||% NA_character_,
      investment_scope    = e$investment$scope %||% NA_character_,
      milestones          = list(e$milestones %||% list()),
      caveats             = e$narrative$caveats %||% ""
    ), graded_columns(e, c("generation", "storage", "supply_model", "investment")))
  })
}

# What a status means on the page, and the order a reader should meet them in:
# what is running first, what is not yet built last.
ENERGY_STATUS_LABELS <- c(
  operating            = "Operating",
  partially_operating  = "Partly operating",
  under_construction   = "Under construction",
  approved             = "Approved",
  announced            = "Announced"
)

energy_status_label <- function(status) {
  if (is.null(status) || is.na(status) || !status %in% names(ENERGY_STATUS_LABELS)) {
    return(NA_character_)
  }
  unname(ENERGY_STATUS_LABELS[[status]])
}

# ---- The generation mix of one entry, as a sentence rather than a chart.
#
# Two or three numbers do not earn a chart, and a stacked bar over three entries
# would imply a comparison the data cannot carry: one project is operating, one is
# partly, and one has not generated a kilowatt-hour.
energy_mix_html <- function(e) {
  parts <- c()
  if (!is.na(e$wind_mw))  parts <- c(parts, paste0(format_mw(e$wind_mw), " wind"))
  if (!is.na(e$solar_mw)) parts <- c(parts, paste0(format_mw(e$solar_mw), " solar"))
  if (length(parts) == 0) return(NA_character_)
  paste(parts, collapse = " · ")
}

format_mw <- function(mw) {
  if (is.null(mw) || is.na(mw)) return(NA_character_)
  if (mw >= 1000) paste0(formatC(mw / 1000, format = "f", digits = 1), " GW")
  else paste0(formatC(mw, format = "d", big.mark = ","), " MW")
}

# ---- Totals for the energy layer's cards.
#
# Built capacity and planned capacity are returned separately and never added: the
# same discipline the investment totals use, for the same reason. `built_mw` is the
# generation figure of every entry whatever its status, because a project under
# construction has a stated phase-one capacity that is not yet generating, so the
# count of what is actually running is reported beside it rather than folded in.
energy_totals <- function(df) {
  if (nrow(df) == 0) {
    return(list(n = 0L, built_mw = 0, operating_mw = 0, planned_mw = 0,
                wind_mw = 0, solar_mw = 0, n_operating = 0L))
  }
  running <- df$status %in% c("operating", "partially_operating")
  list(
    n            = nrow(df),
    built_mw     = sum(df$total_mw, na.rm = TRUE),
    operating_mw = sum(df$total_mw[running], na.rm = TRUE),
    planned_mw   = sum(df$planned_total_mw, na.rm = TRUE),
    wind_mw      = sum(df$wind_mw, na.rm = TRUE),
    solar_mw     = sum(df$solar_mw, na.rm = TRUE),
    n_operating  = sum(running)
  )
}

# ---- Prints the energy layer's cards; call from a chunk with results="asis".
#
# Deliberately the same markup as factory_summary_cards rather than a shared
# function: that one's cards each carry a basis line built from a set of entries,
# and these carry a plain denominator, so folding them together would mean one
# function with two shapes and a flag.
energy_summary_cards <- function(tot) {
  card <- function(value, label, text) {
    cat(":::: {.g-col-12 .g-col-md-6}\n::: {.summary-card}\n",
        "[", value, "]{.card-value}\n",
        "[", label, "]{.card-label}\n\n",
        text, "\n:::\n::::\n\n", sep = "")
  }
  cat("::::: {.grid}\n")
  card(format_mw(tot$built_mw), "of generation built for compute",
       paste0("Across ", tot$n, " projects, at the capacity each states for its ",
              "current phase."))
  card(format_mw(tot$operating_mw), "of that, at projects generating",
       paste0(tot$n_operating, " of ", tot$n, " projects are operating or partly ",
              "operating. The rest is built capacity at a project that has not ",
              "yet generated."))
  card(format_mw(tot$wind_mw), "wind",
       "Current phase, every project in this layer.")
  card(format_mw(tot$solar_mw), "solar",
       "Current phase, every project in this layer.")
  cat(":::::\n\n")
}

or_dash <- function(x) if (is.null(x) || length(x) == 0 || is.na(x)) "—" else x

energy_index_table <- function(df, hubs_df) {
  if (nrow(df) == 0) {
    return(tibble(Project = character(0), Serves = character(0), Status = character(0),
                  Capacity = character(0), Mix = character(0),
                  `Entry grade` = character(0), total_mw = numeric(0),
                  grade_rank = integer(0)))
  }
  rows <- lapply(seq_len(nrow(df)), function(i) {
    e <- df[i, ]
    hub_name <- hubs_df$name_en[match(e$serves_hub, hubs_df$id)]
    serves <- if (!is.na(e$serves_cluster_en)) e$serves_cluster_en else hub_name
    serves <- if (is.na(serves)) "—" else serves
    tibble(
      Project    = paste0("<strong>", e$name_en, "</strong>",
                          if (is.na(e$developer_zh)) "" else
                            paste0("<br><span class=\"tk-meta\">", e$developer_en, "</span>")),
      Serves     = serves,
      # `%||%` catches NULL, and every one of these returns NA_character_ when it
      # has nothing, so the dash has to be chosen on is.na rather than on NULL.
      Status     = or_dash(energy_status_label(e$status)),
      Capacity   = or_dash(format_mw(e$total_mw)),
      Mix        = or_dash(energy_mix_html(e)),
      `Entry grade` = evidence_grade_badge_html(e$entry_grade),
      total_mw   = e$total_mw,
      grade_rank = match(e$entry_grade, GRADE_ORDER)
    )
  })
  bind_rows(rows)
}

load_applications <- function(path = "data/applications.yml") {
  load_dataset(path, "applications", function(x) {
    bind_cols(common_columns(x, APPLICATION_KEY_FACTS), tibble(
      sector              = x$sector %||% NA_character_,
      deployed_by_en      = x$deployed_by_en %||% NA_character_,
      deployed_by_zh      = x$deployed_by_zh %||% NA_character_,
      supplier_en         = x$supplier_en %||% NA_character_,
      supplier_zh         = x$supplier_zh %||% NA_character_,
      claimed_effect      = field_value(x$claimed_effect) %||% NA_character_,
      claimed_effect_as_of = as.Date(x$claimed_effect$as_of %||% NA),
      claimed_effect_checkable_by = x$claimed_effect$checkable_by %||% NA_character_,
      what_it_does        = x$narrative$what_it_does %||% ""
    ), graded_columns(x, "claimed_effect"),
    tibble(claimed_effect_note = block_part(x$claimed_effect, "note")))
  })
}

load_policy <- function(path = "data/policy.yml") {
  load_dataset(path, "policy", function(p) {
    bind_cols(common_columns(p, character(0)), tibble(
      instrument = p$instrument %||% NA_character_,
      issuer_en  = p$issuer_en %||% NA_character_,
      issuer_zh  = p$issuer_zh %||% NA_character_,
      issued     = as.Date(p$issued %||% NA),
      layers     = list(as.character(unlist(p$layers))),
      summary    = field_value(p$summary) %||% NA_character_,
      # What the instrument does not say, and what secondary sources say it says.
      # Read here rather than left in the YAML because the corrections are the
      # reason some of these entries exist at all.
      caveats    = p$narrative$caveats %||% ""
    ), graded_columns(p, "summary"),
    tibble(summary_note = block_part(p$summary, "note")))
  })
}

# ---- The register of MIIT-designated cases, carried alongside applications[] ----
# Returns a list rather than a row: it is one record, and a one-row data frame of it
# would invite being bound to the deployments, which it is not.
load_miit_register <- function(path = "data/applications.yml") {
  raw <- if (file.exists(path)) yaml::read_yaml(path) else NULL
  register <- raw$miit_register
  if (is.null(register)) return(NULL)
  list(
    id            = register$id %||% NA_character_,
    name_en       = register$name_en %||% NA_character_,
    name_zh       = register$name_zh %||% NA_character_,
    issuer_en     = register$issuer_en %||% NA_character_,
    issuer_zh     = register$issuer_zh %||% NA_character_,
    instrument    = register$instrument %||% NA_character_,
    issued        = as.Date(register$issued %||% NA),
    designated_total       = as.numeric(register$designated_total$value %||% NA),
    designated_total_grade = register$designated_total$evidence_grade %||% NA_character_,
    designated_total_claimant = register$designated_total$claimant %||% NA_character_,
    directions    = register$directions %||% list(),
    note          = register$note %||% "",
    last_verified = as.Date(register$last_verified %||% NA),
    sources       = register$sources %||% list()
  )
}

# =============================================================================
# Energy: hub nodes, their clusters and the sites this tracker places in them
# =============================================================================

# ---- A hub's data centre clusters, as its approval letter set them ----
hub_clusters_html <- function(e) {
  clusters <- e$clusters[[1]]
  if (length(clusters) == 0) return("No cluster is recorded for this hub.")
  lines <- vapply(clusters, function(c) {
    zh <- if (is.null(c$name_zh)) "" else paste0(" · ", c$name_zh)
    area <- if (is.null(c$starting_area_en)) "starting area not recorded" else {
      paste0("starting area: ", c$starting_area_en,
             if (is.null(c$starting_area_zh)) "" else paste0(" (", c$starting_area_zh, ")"))
    }
    # No cluster is drawn on any map: a cluster is a zone containing data centres,
    # so its point sits on top of the factory points inside it. What the recorded
    # coordinate locates is still worth saying, because the precision note is the
    # record of what could and could not be sourced.
    point <- location_point_text((c$location %||% list())$precision)
    point <- if (is.na(point)) {
      " <span class=\"map-point-note\">No opened source locates the starting area.</span>"
    } else {
      paste0(" <span class=\"map-point-note\">Recorded point: ", point, ".</span>")
    }
    paste0("- <strong>", c$name_en, "</strong>", zh, " — ", area, point)
  }, character(1))
  paste(lines, collapse = "\n")
}

# ---- One row per data centre cluster, with its hub beside it.
#
# A hub node is a designation over whole provinces — the Yangtze Delta node covers
# Shanghai, Jiangsu, Zhejiang and Anhui — so the hub carries no point and the
# cluster carries one. These rows draw the map on hubs.qmd, and no longer appear on
# the landing map: a cluster is a zone that contains data centres, so its point
# lands on the factories inside it, which is why the Gui'an cluster and
# guian-guizhou-hub-centre sat 0.25 m apart on a map that drew both.
#
# A cluster with no location is kept with NA coordinates, so a caller can count what
# is unlocated instead of inferring it from a row that is not there.
hub_cluster_points <- function(df) {
  empty <- tibble(hub_id = character(0), hub_name_en = character(0),
                  name_en = character(0), name_zh = character(0),
                  starting_area_en = character(0), starting_area_zh = character(0),
                  province = character(0), lat = numeric(0), lon = numeric(0),
                  location_precision = character(0), location_precision_note = character(0))
  if (nrow(df) == 0) return(empty)
  rows <- list()
  for (i in seq_len(nrow(df))) {
    e <- df[i, ]
    for (cluster in e$clusters[[1]]) {
      location <- cluster$location %||% list()
      rows[[length(rows) + 1]] <- tibble(
        hub_id           = e$id,
        hub_name_en      = e$name_en,
        name_en          = cluster$name_en %||% NA_character_,
        name_zh          = cluster$name_zh %||% NA_character_,
        starting_area_en = cluster$starting_area_en %||% NA_character_,
        starting_area_zh = cluster$starting_area_zh %||% NA_character_,
        province         = cluster$province %||% NA_character_,
        lat              = location$lat %||% NA_real_,
        lon              = location$lon %||% NA_real_,
        location_precision = location$precision %||% NA_character_,
        location_precision_note = location$precision_note %||% NA_character_
      )
    }
  }
  if (length(rows) == 0) return(empty)
  bind_rows(rows)
}

# ---- Marker colour for a cluster's hub. Eight hubs, eight colours, fixed by id so
# that adding a hub cannot silently recolour the other seven. ----
HUB_COLORS <- c(
  "jingjinji-hub"         = "#620d3c",
  "yangtze-delta-hub"     = "#1565C0",
  "greater-bay-area-hub"  = "#2f6b4a",
  "chengdu-chongqing-hub" = "#f1a222",
  "inner-mongolia-hub"    = "#6A1B9A",
  "guizhou-hub"           = "#2f6b6b",
  "gansu-hub"             = "#a3282d",
  "ningxia-hub"           = "#8C6D1F"
)

hub_color <- function(hub_id) {
  if (is.null(hub_id) || is.na(hub_id) || !hub_id %in% names(HUB_COLORS)) return("#757575")
  unname(HUB_COLORS[[hub_id]])
}

# ---- The start-up targets the approval letter set, badged with its grade ----
hub_targets_html <- function(e) {
  parts <- c()
  if (!is.na(e$pue_max)) {
    qualifier <- if (is.na(e$pue_qualifier)) "no more than" else e$pue_qualifier
    parts <- c(parts, paste("PUE", qualifier, format(e$pue_max, trim = TRUE)))
  }
  if (!is.na(e$rack_utilisation_min_pct)) {
    parts <- c(parts, paste0("average rack utilisation at least ",
                             e$rack_utilisation_min_pct, "%"))
  }
  if (length(parts) == 0) return("No start-up target is recorded.")
  graded_claim_html(paste(parts, collapse = "; "), e$targets_grade,
                    e$targets_claimant, e$targets_inference_note)
}

# ---- Listing table. "Sites tracked" counts this tracker's factories, so it is a
# count of what is recorded here, never of what the hub holds. ----
hub_index_table <- function(df, factories_df) {
  hubs <- if (nrow(factories_df) == 0) character(0) else factories_df$hub
  rows <- lapply(seq_len(nrow(df)), function(i) {
    e <- df[i, ]
    zh <- if (is.na(e$name_zh)) "" else paste0("<br/>", e$name_zh)
    clusters <- e$clusters[[1]]
    cluster_names <- vapply(clusters, function(c) c$name_en %||% "", character(1))
    data.frame(
      Hub = paste0(e$name_en, zh),
      Provinces = paste(e$provinces[[1]], collapse = ", "),
      Clusters = if (length(cluster_names) == 0) "None recorded" else
        paste(cluster_names, collapse = "<br/>"),
      Targets = hub_targets_html(e),
      Sites = sum(hubs == e$id, na.rm = TRUE),
      Approved = if (is.na(e$latest_source_date)) "Not recorded" else
        format(e$latest_source_date, "%b %Y")
    )
  })
  table <- do.call(rbind, rows)
  names(table)[names(table) == "Sites"] <- "Sites tracked"
  names(table)[names(table) == "Approved"] <- "Approval published"
  table
}

# =============================================================================
# Applications: the claimed effect, and the register of designated cases
# =============================================================================

# ---- The effect claimed for a deployment, in its claimant's voice, with the
# tracker's caveat kept outside that voice. ----
application_effect_html <- function(a) {
  if (is.na(a$claimed_effect)) {
    return("No effect is recorded for this deployment.")
  }
  claim <- graded_claim_html(a$claimed_effect, a$claimed_effect_grade,
                             a$claimed_effect_claimant, a$claimed_effect_inference_note)
  if (!is.na(a$claimed_effect_as_of)) {
    claim <- paste0(claim, " As of ", format(a$claimed_effect_as_of, "%d %B %Y"), ".")
  }
  # Who could settle the claim sits outside the claimant's voice, and the label says
  # whose reasoning it is. The content is this tracker's reading of which records
  # would settle the figure, not something the claimant said about its own number and
  # not a statement any named body has made about what it holds. The tracker's note
  # carries its author in its label; so must this, or a reader takes "the regulator
  # receives X" for a fact checked against the regulator.
  checkable <- if (is.na(a$claimed_effect_checkable_by)) "" else
    paste0("<strong>Tracker's reading — who could check it:</strong> ",
           trimws(a$claimed_effect_checkable_by))
  # html_paragraphs, not paragraphs: this value is rendered both by pandoc on the
  # profile page and by DataTables in the index table, and only one of those two
  # converts markdown.
  html_paragraphs(claim, tracker_note(a$claimed_effect_note), checkable)
}

application_index_table <- function(df) {
  rows <- lapply(seq_len(nrow(df)), function(i) {
    a <- df[i, ]
    zh <- if (is.na(a$name_zh) || a$name_zh == a$name_en) "" else paste0("<br/>", a$name_zh)
    deployer <- if (is.na(a$deployed_by_en)) "Not recorded" else a$deployed_by_en
    data.frame(
      Application = paste0(a$name_en, zh),
      Sector = if (is.na(a$sector)) "Not recorded" else a$sector,
      Deployer = deployer,
      Supplier = if (is.na(a$supplier_en)) "Not recorded" else a$supplier_en,
      Effect = application_effect_html(a),
      Grade = evidence_grade_badge_html(a$entry_grade),
      grade_rank = match(a$entry_grade, GRADE_ORDER)
    )
  })
  table <- do.call(rbind, rows)
  renamed <- c(Deployer = "Deployed by", Effect = "Claimed effect", Grade = "Entry grade")
  names(table)[match(names(renamed), names(table))] <- renamed
  table
}

# ---- The MIIT register, one row per heading of the published list. A heading with
# no established count reads "Not stated"; a heading that carries one shows it with
# the grade on it, because a count read off the notice and a count this tracker made
# by counting the attachment's rows are not the same kind of fact. A designation is
# not a deployment either way. ----
miit_scenario_table <- function(register) {
  if (is.null(register) || length(register$directions) == 0) {
    return(data.frame(Heading = character(0), `Cases designated` = character(0),
                      check.names = FALSE))
  }
  rows <- lapply(register$directions, function(d) {
    zh <- if (is.null(d$name_zh)) "" else paste0("<br/>", d$name_zh)
    count <- d$count
    cell <- if (is.null(count)) "Not stated" else
      paste0(format_number(count), " ", evidence_grade_badge_html(d$evidence_grade))
    data.frame(
      Heading = paste0(d$name_en, zh),
      `Cases designated` = cell,
      check.names = FALSE
    )
  })
  do.call(rbind, rows)
}

# =============================================================================
# Policy: instruments that act across layers
# =============================================================================

LAYER_NAMES <- c(energy = "Energy", accelerators = "Accelerators",
                 factories = "AI factories", models = "Models",
                 applications = "Applications")

policy_index_table <- function(df) {
  if (nrow(df) == 0) {
    return(data.frame(Instrument = character(0), Number = character(0),
                      Issuer = character(0), Issued = character(0),
                      Layers = character(0), `What it says` = character(0),
                      check.names = FALSE))
  }
  rows <- lapply(seq_len(nrow(df)), function(i) {
    p <- df[i, ]
    zh <- if (is.na(p$name_zh)) "" else paste0("<br/>", p$name_zh)
    layers <- p$layers[[1]]
    data.frame(
      Instrument = paste0(p$name_en, zh),
      Number = if (is.na(p$instrument)) "Not recorded" else p$instrument,
      Issuer = if (is.na(p$issuer_en)) "Not recorded" else p$issuer_en,
      Issued = if (is.na(p$issued)) "Not recorded" else format(p$issued, "%b %Y"),
      Layers = paste(vapply(layers, function(l) name_or(LAYER_NAMES, l), character(1)),
                     collapse = ", "),
      Summary = graded_claim_html(p$summary, p$summary_grade, p$summary_claimant,
                                  p$summary_inference_note)
    )
  })
  table <- do.call(rbind, rows)
  names(table)[names(table) == "Summary"] <- "What it says"
  table
}

# =============================================================================
# Downloads: flat records for the CSV and JSON exports
# =============================================================================

# ---- TRUE for a YAML mapping (a named list), FALSE for a sequence or a scalar ----
is_mapping <- function(x) is.list(x) && !is.null(names(x))

# ---- Nested mappings become prefixed columns (compute_claimed_flops_p), so each
# figure keeps its grade, claimant and note beside it. Sequences are left whole. ----
flatten_entry <- function(x, prefix = "") {
  out <- list()
  for (name in names(x)) {
    column <- paste0(prefix, name)
    value <- x[[name]]
    # list() around the value keeps a NULL as a NULL, not a deleted element
    out <- c(out, if (is_mapping(value)) flatten_entry(value, paste0(column, "_"))
                  else setNames(list(value), column))
  }
  out
}

# ---- A grade and a claimant beside an empty value would let a consumer write
# "<claimant> reported <value>" out of a CSV or JSON row and manufacture a claim
# nobody made. Where <fact>_value is empty, <fact>_evidence_grade and
# <fact>_claimant are emptied with it. The note stays: it is what the entry does
# say, and it names its own sources in prose. The validator rejects a claimant on
# such a block in the first place; this is the second lock, on all sixteen files
# R/export_data.R writes: a CSV and a JSON for each of the seven datasets, and two
# more for the MIIT register, which takes its own path and is blanked there. ----
blank_grades_on_null_value <- function(record) {
  # The block's own keys, flattened to <prefix>_<key>. A block states something when
  # any key that is not grade metadata and not an annotation of another key holds a
  # value. NULL is the only empty: 0, FALSE, "" and an empty list are all stated, and
  # the Python validator reads them the same way, so the two never disagree.
  described <- c(GRADE_METADATA, FIGURE_ANNOTATIONS)
  for (prefix in sub("_evidence_grade$", "", grep("_evidence_grade$", names(record),
                                                  value = TRUE))) {
    keys <- grep(paste0("^", prefix, "_"), names(record), value = TRUE)
    stating <- setdiff(keys, paste0(prefix, "_", described))
    if (!all(vapply(record[stating], is.null, logical(1)))) next
    for (suffix in c("_evidence_grade", "_claimant")) {
      key <- paste0(prefix, suffix)
      if (key %in% names(record)) record[key] <- list(NULL)
    }
  }
  record
}

# ---- The same rule on a record that is still nested, for the one export written
# straight from the YAML rather than from a flat record. ----
blank_nested_grades <- function(x) {
  if (!is.list(x)) return(x)
  # A sequence holds blocks too: a list of graded links or claimed scores is walked
  # like a mapping's values, so a block inside one is not skipped.
  if (!is_mapping(x)) return(lapply(x, blank_nested_grades))
  if (!is.null(x[["evidence_grade"]]) && states_nothing(x)) {
    for (key in intersect(c("evidence_grade", "claimant"), names(x))) x[[key]] <- NULL
  }
  for (name in names(x)) x[[name]] <- blank_nested_grades(x[[name]])
  x
}

# ---- The union of the records' names, keeping a column that only some entries
# have beside its neighbours and not at the far end ----
merged_columns <- function(records) {
  columns <- character(0)
  for (record in records) {
    after <- 0
    for (name in names(record)) {
      if (!name %in% columns) columns <- append(columns, name, after = after)
      after <- match(name, columns)
    }
  }
  columns
}

# ---- One record per entry, straight from the YAML so that no loader default
# stands in for a missing fact. The loader supplies only the entry grade. ----
export_records <- function(path, key, loader) {
  # Sequences stay lists, so a one-item list is not written as a bare string
  raw <- yaml::read_yaml(path, handlers = list(seq = function(x) x))[[key]]
  loaded <- loader(path)
  grades <- setNames(loaded$entry_grade, loaded$id)
  records <- lapply(raw, flatten_entry)
  columns <- unique(unlist(lapply(records, names)))

  # A fact written as a bare value in one entry and as a graded block in another
  # belongs in one column, <fact>_value
  blocks <- columns[paste0(columns, "_evidence_grade") %in% columns |
                      paste0(columns, "_value") %in% columns]
  records <- lapply(records, function(r) {
    for (column in intersect(blocks, names(r))) {
      if (!is.null(r[[column]])) r[paste0(column, "_value")] <- r[column]
      r[[column]] <- NULL
    }
    r
  })
  columns <- merged_columns(records)
  leading <- intersect(c("id", "name_en", "name_zh", "name_pinyin"), columns)
  columns <- c(leading, "entry_grade", setdiff(columns, c(leading, "entry_grade")))

  lapply(records, function(r) {
    grade <- unname(grades[r$id])
    r["entry_grade"] <- list(if (is.na(grade)) NULL else grade)
    r <- blank_grades_on_null_value(r)
    setNames(lapply(columns, function(column) r[[column]]), columns)
  })
}

# ---- One CSV cell: NA when nothing is recorded, lists of names joined, and
# lists of records (sources, claimed scores) as JSON so their claimants travel ----
export_cell <- function(value) {
  if (length(value) == 0 || identical(value, "")) return(NA)
  if (!is.list(value)) return(value)
  if (any(vapply(value, is.list, logical(1)))) {
    return(as.character(jsonlite::toJSON(value, auto_unbox = TRUE, null = "null",
                                         na = "null", digits = NA)))
  }
  paste(unlist(value), collapse = "; ")
}

export_table <- function(records) {
  if (length(records) == 0) return(data.frame())
  columns <- names(records[[1]])
  # unlist() keeps a column of numbers numeric, with NA where nothing is recorded
  cells <- lapply(columns, function(column) {
    unlist(lapply(records, function(r) export_cell(r[[column]])))
  })
  as.data.frame(setNames(cells, columns), check.names = FALSE, stringsAsFactors = FALSE)
}

# ---- TRUE when a record draws on Epoch AI: it names Epoch as a claimant or
# cites an epoch.ai source. A note saying Epoch has no row does not count. ----
uses_epoch <- function(record) {
  values <- unlist(record)
  claimants <- values[grepl("claimant$", names(values))]
  any(claimants == "Epoch AI") || any(grepl("https://epoch.ai/", values, fixed = TRUE))
}

# ---- The Epoch AI sources one record cites, with the guard that a record drawing
# on Epoch AI must cite one. uses_epoch() is also true of a record whose only tie is
# a claimant, and an uncited Epoch figure is the error this stop() exists to find. ----
epoch_sources <- function(record) {
  found <- Filter(function(s) grepl("https://epoch.ai/", s$url, fixed = TRUE),
                  record$sources %||% list())
  if (length(found) == 0) {
    stop("An entry draws on Epoch AI but has no epoch.ai source: ", record$id)
  }
  if (any(vapply(found, function(s) is.null(s$date), logical(1)))) {
    stop("An entry draws on Epoch AI but has an undated epoch.ai source: ", record$id)
  }
  found
}

# ---- One Epoch AI work, as Epoch itself cites it, plus the day this entry read
# it. Epoch publishes more than one kind of work and renders them differently: the
# notable-models dataset is cited as a work of the organisation, a report by its
# author, and Epoch's own Cite box for this report reads
#   Venkat Somala (2026), "Will Huawei catch up to Nvidia by 2030?". Published online
#   at epoch.ai. Retrieved from '<url>' [online resource]. Accessed <date>.
# Both strings below are Epoch's rendering, copied from its Cite boxes, not a format
# invented here. The access date for a dataset is the snapshot date the entry cites,
# which is the day it was read; for a report it is the entry's last_verified, because
# the source date is the day Epoch published, not the day this tracker opened it. ----
EPOCH_DATASET_WORK <- paste0(
  "Epoch AI, 'Data on AI models'. Published online at epoch.ai. Retrieved from ",
  "'https://epoch.ai/data/ai-models' [online resource].")

epoch_works <- function(record) {
  lapply(epoch_sources(record), function(s) {
    if (grepl("https://epoch.ai/data/", s$url, fixed = TRUE)) {
      # Owed: a declared work type per source, so a second Epoch dataset cannot be
      # credited as this one. Until then an unknown /data/ path stops the build
      # rather than being mis-credited under a licence whose condition is attribution.
      if (!grepl("ai[-_]models", s$url)) {
        stop("Unrecognised Epoch AI dataset URL, so it cannot be credited as a named ",
             "work: ", s$url)
      }
      return(list(work = EPOCH_DATASET_WORK, accessed = as.Date(s$date)))
    }
    if (is.null(s$author) || !nzchar(s$author)) {
      stop("An Epoch AI publication is cited by its author and this source names none: ",
           s$url)
    }
    list(work = paste0(s$author, " (", format(as.Date(s$date), "%Y"), "), \"", s$title,
                       "\". Published online at epoch.ai. Retrieved from '", s$url,
                       "' [online resource]."),
         accessed = as.Date(record$last_verified %||% s$date))
  })
}

# ---- Epoch AI's own citation wording, which travels with its figures. Takes the
# records that draw on Epoch AI. One citation per work, however many records cite it
# and however many days they were read on: a header repeating the same dataset once
# per access date credits nobody better and reads as two sources. ----
epoch_attribution <- function(records) {
  works <- unlist(lapply(records, epoch_works), recursive = FALSE)
  text <- vapply(works, function(w) w$work, character(1))
  read <- vapply(works, function(w) format(w$accessed), character(1))
  cites <- vapply(sort(unique(text)), function(w) {
    days <- format(sort(unique(as.Date(read[text == w]))), "%d %b %Y")
    paste0(w, " Accessed ", paste(days, collapse = ", "), ".")
  }, character(1), USE.NAMES = FALSE)
  paste0("Figures and statements attributed to Epoch AI are Epoch AI's, under CC BY 4.0 ",
         "(https://creativecommons.org/licenses/by/4.0/): ",
         paste(cites, collapse = " "),
         " Changes made: selected values are quoted in this tracker's entries.")
}

# ---- A line on a social card says who is making a claim; a card travels without
# the page's badges. Operator and press claims name the claimant, as
# claim_voice() does on the pages. ----
card_claim <- function(label, value, grade, claimant = NA_character_) {
  if (is.null(value) || is.na(value) || !nzchar(value)) return("")
  if (!is.na(grade) && grade %in% c("operator", "press")) {
    if (is.na(claimant) || !nzchar(claimant)) stop("A claim graded ", grade, " needs a claimant: ", value)
    verb <- if (grade == "operator") "says" else "reported"
    return(paste0(claimant, " ", verb, " ", tolower(label), ": ", value))
  }
  lead <- switch(if (is.na(grade)) "none" else grade,
                 inferred = "Inferred ", none = "Ungraded ", "")
  paste0(lead, if (nzchar(lead)) tolower(label) else label, ": ", value)
}

# =============================================================================
# Front page and AI factories page: the four headline totals
# =============================================================================

total_figure <- function(x, prefix = "", suffix = "") {
  if (is.na(x)) "Not disclosed" else paste0(prefix, format_number(x), suffix)
}

total_denominator <- function(n, of, what) paste0("Disclosed by ", n, " of ", of, " ", what)

# ---- What a compute total is made of. PFLOPS figures at different precisions do
# not order and do not add: FP16, BF16 and FP8 figures for the same machine differ
# by multiples. Chinese reporting states a precision almost never, so dropping
# every figure without one would empty these totals rather than improve them. The
# total is kept and its seam is shown instead: how many of its figures state a
# precision, and every figure that went into it, by site, with the precision its
# source stated or the fact that none did. ----
compute_composition_html <- function(rows) {
  rows <- rows[!is.na(rows$claimed_flops_p), ]
  if (nrow(rows) == 0) return("")
  stated <- !is.na(rows$precision) & rows$precision != "unspecified"
  parts <- paste0(rows$name_en, ", ", format_number(rows$claimed_flops_p), " PFLOPS (",
                  ifelse(stated, rows$precision, "precision unstated"), ")")
  one <- nrow(rows) == 1
  lead <- if (!any(stated)) {
    if (one) "This is one figure, not a sum, and its source states no precision for it."
    else paste0("No source behind any of these ", nrow(rows), " figures states a precision, ",
                "so this is a sum of figures that may not be like for like.")
  } else if (all(stated)) {
    if (one) "Its source states the precision below."
    else paste0("Every figure in this sum states its precision",
                if (length(unique(rows$precision[stated])) > 1)
                  ", but not all at the same one, so the sum is still not like for like."
                else ".")
  } else {
    paste0(sum(stated), " of ", nrow(rows), " figures state a precision and the rest do not, ",
           "so this is a sum of figures that may not be like for like.")
  }
  paste0('<span class="total-composition">', lead, if (one) " It is: " else " Made of: ",
         paste(parts, collapse = "; "), ".</span>")
}

# ---- The carrying ceilings behind the carrying total, by site. Ceilings for
# different sites add no better than compute figures do, so the parts are shown
# for the same reason: a sum of claims is never printed without them. ----
carrying_composition_html <- function(rows) {
  rows <- rows[!is.na(rows$carrying_capacity_flops_p), ]
  if (nrow(rows) == 0) return("")
  qualifier <- ifelse(is.na(rows$carrying_capacity_qualifier), "",
                      paste0(rows$carrying_capacity_qualifier, " "))
  stated <- !is.na(rows$precision) & rows$precision != "unspecified"
  parts <- paste0(rows$name_en, ", ", qualifier, format_number(rows$carrying_capacity_flops_p),
                  " PFLOPS (", ifelse(stated, rows$precision, "precision unstated"), ")")
  lead <- if (nrow(rows) == 1) "It is: " else "Made of: "
  paste0('<span class="total-composition">', lead, paste(parts, collapse = "; "), ".</span>")
}

# ---- Money figures held in the register that cover a phase or a contract rather
# than a site. They are in neither total, so each card says how many there are
# rather than leaving a reader to find them one page at a time. ----
partial_investment_note <- function(totals) {
  n <- totals$count_partial_investment %||% 0
  if (n == 0) return("")
  if (n == 1) {
    return(paste("One further money figure covers one phase or one contract rather than a",
                 "site. It is in neither total and is shown on its entry page."))
  }
  paste0(n, " further money figures cover one phase or one contract rather than a site. ",
         "They are in neither total and are shown on their entry pages.")
}

# ---- Prints the five cards; call from a chunk with results="asis" ----
factory_summary_cards <- function(totals, sets) {
  card <- function(value, label, text, basis) {
    cat(":::: {.g-col-12 .g-col-md-6}\n::: {.summary-card}\n",
        "[", value, "]{.card-value}\n",
        "[", label, "]{.card-label}\n\n",
        text, "\n\n", basis, "\n:::\n::::\n\n", sep = "")
  }
  cat("::::: {.grid}\n")
  card(total_figure(totals$claimed_flops_p),
       "PFLOPS claimed at operational sites",
       paste0(total_denominator(totals$n_claimed_flops_p, totals$count_operational,
                                "sites reported operational"), ". ",
              compute_composition_html(sets$claimed_flops_p)),
       total_basis_html(sets$claimed_flops_p, "claimed_flops_p", "compute"))
  card(total_figure(totals$target_flops_p),
       "PFLOPS announced or targeted, not yet operational",
       paste0(total_denominator(totals$n_target_flops_p, totals$count_not_operational,
                                "sites not yet operational"),
              ". A design or planned figure, not installed capacity. ",
              compute_composition_html(sets$target_flops_p)),
       total_basis_html(sets$target_flops_p, "claimed_flops_p", "compute"))
  card(total_figure(totals$carrying_capacity_flops_p),
       "PFLOPS of carrying capacity, a ceiling and not compute",
       paste0(total_denominator(totals$n_carrying_capacity_flops_p, totals$count,
                                "entries in scope"),
              ". What the halls are built to carry, not what is installed in them. ",
              "It is added to neither compute total above. ",
              carrying_composition_html(sets$carrying_capacity_flops_p)),
       total_basis_html(sets$carrying_capacity_flops_p, "carrying_capacity_flops_p", "compute"))
  card(total_figure(totals$investment_rmb_100m, "¥", "亿"),
       "Investment committed or spent, RMB",
       paste0(total_denominator(totals$n_investment_rmb_100m, totals$count,
                                "entries in scope as a whole-site figure"), ". ",
              partial_investment_note(totals)),
       total_basis_html(sets$investment_rmb_100m, "investment_rmb_100m", "investment"))
  card(total_figure(totals$planned_investment_rmb_100m, "¥", "亿"),
       "Investment planned, RMB",
       paste0(total_denominator(totals$n_planned_investment_rmb_100m, totals$count,
                                "entries in scope as a whole-site figure"),
              ". A project plan, not money shown to have been spent. ",
              partial_investment_note(totals)),
       total_basis_html(sets$planned_investment_rmb_100m, "investment_rmb_100m", "investment"))
  cat(":::::\n")
}

# ---- What an instrument does not say ----
# Several instruments in policy.yml are recorded because the secondary reading of
# them is wrong, not because the instrument itself is surprising. That correction
# is the entry's whole value, and it is useless sitting in the YAML: this renders
# it under the policy table so a reader who arrives at the instrument meets the
# correction at the same time as the summary.
policy_caveats_html <- function(df) {
  if (nrow(df) == 0) return(NULL)
  has <- nzchar(trimws(df$caveats %||% ""))
  if (!any(has)) return(NULL)
  df <- df[has, ]
  items <- vapply(seq_len(nrow(df)), function(i) {
    paste0("<li><strong>", htmltools::htmlEscape(df$name_en[i]), "</strong> ",
           "(", htmltools::htmlEscape(or_dash(df$instrument[i])), "): ",
           htmltools::htmlEscape(df$caveats[i]), "</li>")
  }, character(1))
  htmltools::HTML(paste0(
    "<div class=\"callout callout-note\"><div class=\"callout-body\">",
    "<p><strong>What these instruments do not say.</strong> Read against the ",
    "official text, not a paraphrase of it.</p><ul>",
    paste(items, collapse = ""), "</ul></div></div>"))
}

# ---- The national mix the entries sit inside ----
# Returns a list, not a row. It is one modelled record about the whole country,
# and binding it to the generation projects would invite summing the two.
load_national_supply <- function(path = "data/energy.yml") {
  raw <- if (file.exists(path)) yaml::read_yaml(path) else NULL
  n <- raw$national_supply
  if (is.null(n)) return(NULL)
  pct <- function(b) {
    if (is.null(b) || is.null(b$value)) return(NA_real_)
    as.numeric(b$value)
  }
  qual <- function(b) if (is.null(b) || is.null(b$qualifier)) "" else b$qualifier
  list(
    id          = n$id %||% NA_character_,
    claimant    = n$claimant %||% NA_character_,
    publisher   = n$publisher_en %||% NA_character_,
    baseline    = n$baseline %||% NA_character_,
    scenario    = n$scenario %||% NA_character_,
    coal        = pct(n$mix$coal_pct),
    coal_q      = qual(n$mix$coal_pct),
    renewables  = pct(n$mix$renewables_pct),
    renewables_q = qual(n$mix$renewables_pct),
    nuclear     = pct(n$mix$nuclear_pct),
    nuclear_q   = qual(n$mix$nuclear_pct),
    share_2024  = pct(n$share_of_global_consumption_pct),
    twh_2030    = n$growth_to_2030$consumption_2030_twh$value %||% NA_real_,
    coal_added  = n$growth_to_2030$coal_generation_added_twh$value %||% NA_real_,
    renew_added = n$growth_to_2030$renewables_generation_added_twh$value %||% NA_real_,
    low_2035    = pct(n$outlook_2035$renewables_and_nuclear_pct),
    siting_note = n$siting_note %||% "",
    sources     = n$sources
  )
}

# One sentence stating the mix in its claimant's voice, with each figure carrying
# the wording its source qualifies it by. Percentages are never rounded here: the
# qualifier is the source's hedge and dropping it would harden a modelled estimate
# into a measurement.
# `capitalise` raises the claimant's first letter for a sentence that opens a
# paragraph. The claimant is stored as "the IEA" because most uses put it
# mid-sentence, and "the IEA" starting a paragraph reads as a typesetting error.
national_supply_sentence <- function(n, capitalise = FALSE) {
  if (is.null(n)) return("")
  part <- function(v, q, label) {
    if (is.na(v)) return(NULL)
    paste0(if (nzchar(q)) paste0(q, " ") else "", v, "% ", label)
  }
  bits <- c(part(n$coal, n$coal_q, "coal"),
            part(n$renewables, n$renewables_q, "renewables"),
            part(n$nuclear, n$nuclear_q, "nuclear"))
  claimant <- if (capitalise) {
    paste0(toupper(substring(n$claimant, 1, 1)), substring(n$claimant, 2))
  } else n$claimant
  paste0(claimant, " puts the electricity supply of China's data centres at ",
         paste(bits, collapse = ", "), ", with natural gas the remainder.")
}

# The same national mix, rendered as a compact callout for a page whose subject is
# not energy. factories.qmd prints this; energy.qmd writes the figures out at
# length instead. Both read the one record in data/energy.yml, so a correction to
# the IEA figures cannot land on one page and miss the other.
national_supply_callout <- function(n, disclosure_sentence = "") {
  if (is.null(n)) return(htmltools::HTML(""))
  esc <- htmltools::htmlEscape
  twh <- if (!is.na(n$twh_2030)) paste0(
    " The agency's later East Asia report projects China's data centres to reach ",
    "around ", n$twh_2030, " TWh a year by 2030, almost 30 per cent of the world's ",
    "data centre electricity, with coal and renewables each adding about ",
    n$coal_added, " TWh of annual generation over that period.") else ""
  htmltools::HTML(paste0(
    "<div class=\"callout callout-note\"><div class=\"callout-body\">",
    # The sentence opens with its claimant in lower case by design, so the lead-in
    # ends in a colon rather than a full stop.
    "<p><strong>What runs these halls is mostly coal:</strong> ",
    esc(national_supply_sentence(n)),
    " That is a modelled figure for China's data centres as a whole, in the IEA's ",
    esc(n$scenario), " and for ", esc(n$baseline),
    ", and it is the supply physically consumed — onsite generation plus the local ",
    "grid mix — not the contractual mix of power purchase agreements or green ",
    "certificates.", twh, "</p>",
    "<p>", esc(n$siting_note), "</p>",
    "<p>Individual sites are another matter, and this tracker records what each ",
    "one publishes about its own supply on its entry. ",
    if (nzchar(disclosure_sentence)) paste0(esc(disclosure_sentence), " ") else "",
    "The generation built specifically for these sites, and what the policy does ",
    "and does not say about coal and nuclear, is on the ",
    "<a href=\"energy.html\">energy page</a>.</p>",
    "</div></div>"))
}

# ---- The domain vocabulary, and coverage against it ----
# Read from the `sectors` block of data/applications.yml, the same block
# scripts/validate_data.py checks entries against. Returns a data frame in the
# file's own order, which is the order the page renders.
load_sectors <- function(path = "data/applications.yml") {
  raw <- if (file.exists(path)) yaml::read_yaml(path) else NULL
  sectors <- raw$sectors
  if (is.null(sectors) || length(sectors) == 0) return(NULL)
  do.call(rbind, lapply(sectors, function(s) data.frame(
    name_en = s$name_en %||% NA_character_,
    name_zh = s$name_zh %||% NA_character_,
    note    = s$note %||% "",
    stringsAsFactors = FALSE
  )))
}

# How many deployments sit in each domain, and which suppliers they name. A domain
# with none keeps its row: the empty ones are the reason this table exists, and
# dropping them would hide exactly what the page is meant to show.
application_domain_coverage <- function(applications, sectors) {
  if (is.null(sectors)) return(NULL)
  sectors$n <- vapply(sectors$name_en, function(s) {
    sum(!is.na(applications$sector) & applications$sector == s)
  }, integer(1))
  # Supplier names come from the entries themselves, so every firm named on the
  # page is already carried by a cited entry. An empty domain names nobody, which
  # is correct: this tracker has no sourced supplier for it.
  sectors$suppliers <- vapply(sectors$name_en, function(s) {
    rows <- applications[!is.na(applications$sector) & applications$sector == s, ]
    names <- unique(rows$supplier_en[!is.na(rows$supplier_en)])
    if (length(names) == 0) "" else and_list(names)
  }, character(1))
  # Occupied domains first, each group keeping the file's editorial order.
  sectors[order(sectors$n == 0, seq_len(nrow(sectors))), ]
}

# The strip at the top of the page: every domain, its count, and who supplies it.
domain_coverage_html <- function(cov) {
  if (is.null(cov) || nrow(cov) == 0) return(htmltools::HTML(""))
  esc <- htmltools::htmlEscape
  cell <- function(i) {
    filled <- cov$n[i] > 0
    paste0(
      "<div class=\"domain-chip", if (filled) "" else " domain-chip-empty", "\">",
      "<div class=\"domain-chip-name\">",
      if (filled) paste0("<a href=\"#", domain_anchor(cov$name_en[i]), "\">",
                         esc(cov$name_en[i]), "</a>") else esc(cov$name_en[i]),
      "</div>",
      "<div class=\"domain-chip-count\">",
      if (filled) paste0(cov$n[i], if (cov$n[i] == 1) " deployment" else " deployments")
      else "none sourced",
      "</div></div>")
  }
  htmltools::HTML(paste0(
    "<div class=\"domain-grid\">",
    paste(vapply(seq_len(nrow(cov)), cell, character(1)), collapse = ""),
    "</div>"))
}

# The id a domain heading carries. Quarto slugs a heading from its full text, so
# "Healthcare · 医疗健康" becomes "healthcare-医疗健康" and a link to "#healthcare"
# goes nowhere. applications.qmd writes this id onto the heading explicitly and
# the coverage chips link to the same function, so the two cannot drift.
domain_anchor <- function(name) {
  slug <- tolower(name)
  slug <- gsub("[^a-z0-9]+", "-", slug)
  paste0("domain-", gsub("^-|-$", "", slug))
}
