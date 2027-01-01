# R script to generate OpenGraph/Twitter link-preview cards (1200x630 PNG)
# for every factory, accelerator, lab and model. Applications have no page of
# their own to carry a card.
# Run: Rscript R/generate_social_cards.R
# Also writes images/card-hashes.tsv, one hash per card of what the card says,
# so that scripts/check_generated_pages.sh can tell when a card is out of date.
# `--hashes <path>` writes only that list to <path> and draws nothing.
#
# Names are shown in pinyin; a claimant is named as entered, which may be in
# Chinese. Cards are generated locally and COMMITTED, not built in CI.
# A card travels without the page's evidence badges, so it names the claimant
# and credits Epoch AI where the claim is Epoch's.
source("R/helpers.R")
library(sf)
library(rnaturalearth)
library(dplyr)
library(glue)
library(ragg)

W <- 1200; H <- 630
BG <- "#1B1B21"; PANEL <- "#620d3c"; INK <- "#F2EDE6"; MUTED <- "#A39B94"; DIM <- "#2C2C35"
ACCENT <- "#f1a222"

args <- commandArgs(trailingOnly = TRUE)
hashes_only <- length(args) == 2 && args[1] == "--hashes"
if (length(args) > 0 && !hashes_only) stop("Usage: generate_social_cards.R [--hashes <path>]")

boundaries <- if (hashes_only) NULL else load_boundaries()

# ---- Hash of the words (and map point) on one card. md5sum() reads only files,
# and the bytes are written as UTF-8 so that every machine gets the same hash ----
card_hashes <- character(0)
text_hash <- function(parts) {
  file <- tempfile()
  on.exit(unlink(file))
  parts <- ifelse(is.na(parts), "NA", parts)
  writeBin(charToRaw(enc2utf8(paste(parts, collapse = "\n"))), file)
  unname(tools::md5sum(file))
}

canvas_setup <- function() {
  par(mar = c(0, 0, 0, 0), bg = BG, fg = INK)
  layout(matrix(c(1, 2), 1, 2), widths = c(1.4, 1))
}

draw_map <- function(points = NULL, highlight = NULL, accent = ACCENT) {
  par(mar = c(0.2, 0, 0.2, 0.4))
  # st_geometry: plot a single map, not one subplot per attribute column.
  # India is not drawn — this is a China map; only the clipped China
  # silhouette (free of Indian claimed territory) appears.
  plot(sf::st_geometry(boundaries$china), col = DIM, border = "#4E3A45", axes = FALSE)
  if (!is.null(points) && nrow(points) > 0) {
    points(points$lon, points$lat, col = "#8C8480", pch = 16, cex = 0.9)
  }
  if (!is.null(highlight) && !anyNA(highlight)) {
    points(highlight$lon, highlight$lat, col = accent, pch = 16, cex = 2.2)
    points(highlight$lon, highlight$lat, col = accent, pch = 1, lwd = 2, cex = 4)
  }
}

# ---- The right-hand panel for entries with no place on a map: the five-layer
# stack with the entry's layer lit. Chips are drawn dashed because they live in
# the sibling tracker; accelerators sit on the join above them. ----
draw_stack <- function(layer) {
  par(mar = c(0.2, 0, 0.2, 0.4))
  plot.new(); plot.window(xlim = c(0, 1), ylim = c(0, 1))
  layers <- c("Applications", "Models", "Infrastructure", "Chips", "Energy")
  tops <- c(0.86, 0.72, 0.58, 0.40, 0.26)
  for (i in seq_along(layers)) {
    lit <- layers[i] == layer
    chips <- layers[i] == "Chips"
    rect(0.08, tops[i] - 0.11, 0.9, tops[i], col = if (lit) PANEL else if (chips) BG else DIM,
         border = if (lit) ACCENT else "#4E3A45", lty = if (chips) 2 else 1, lwd = if (lit) 2 else 1)
    label <- if (chips) "Chips (sibling tracker)" else layers[i]
    text(0.49, tops[i] - 0.055, label, col = if (lit) INK else MUTED, cex = 1.15,
         font = if (lit) 2 else 1)
  }
  if (layer == "Accelerators") {
    rect(0.08, 0.415, 0.9, 0.455, col = ACCENT, border = NA)
    text(0.49, 0.435, "Accelerators", col = BG, cex = 0.95, font = 2)
  }
}

# ---- Break `label` into at most `max_lines` lines and shrink it until the
# widest one fits the panel ----
fit_text <- function(label, cex, font = 1, max_width = 0.9, max_lines = 1) {
  for (size in seq(cex, cex * 0.4, by = -0.05)) {
    # strwrap breaks before `width` and counts a Chinese character as two
      for (width in seq(nchar(label, type = "width") + 1, 8)) {
      lines <- strwrap(label, width = width)
      if (length(lines) <= max_lines &&
          max(strwidth(lines, cex = size, font = font)) <= max_width) {
        return(list(text = paste(lines, collapse = "\n"), cex = size))
      }
    }
  }
  stop("Card text does not fit: ", label)
}

draw_line <- function(label, y, cex, col, font = 1, max_lines = 1) {
  if (is.null(label) || is.na(label) || !nzchar(label)) return(invisible())
  fitted <- fit_text(label, cex, font, max_lines = max_lines)
  text(0.05, y, fitted$text, adj = c(0, 0.5), col = col, cex = fitted$cex, font = font)
}

draw_text_panel <- function(kicker, name, subline, place_line, status_line, grade_line,
                            credit_line = "") {
  plot.new(); plot.window(xlim = c(0, 1), ylim = c(0, 1))
  rect(0, 0.955, 1, 1, col = PANEL, border = NA)
  draw_line(toupper(kicker), 0.86, 0.95, MUTED, font = 2)
  draw_line(name, 0.66, 3.4, INK, font = 2, max_lines = 3)
  draw_line(subline, 0.40, 1.25, "#D8CFBE", max_lines = 2)
  draw_line(place_line, 0.31, 1.15, MUTED)
  draw_line(status_line, 0.22, 1.1, "#C89A2B", font = 3)
  draw_line(grade_line, 0.16, 0.95, MUTED)
  draw_line(credit_line, 0.11, 0.95, MUTED)
  draw_line("China AI Tracker · ai-china.pranaykotas.com", 0.06, 0.95, MUTED)
}

# ---- Join the parts of a line, dropping the unrecorded ones ----
join_parts <- function(...) {
  parts <- c(...)
  paste(parts[!is.na(parts) & nzchar(parts)], collapse = " · ")
}

make_entity_card <- function(out, kicker, name, subline, place_line, status_line, grade,
                             right_panel, credit_line = "", point = "") {
  card_hashes[[out]] <<- text_hash(as.character(c(kicker, name, subline, place_line,
                                                  status_line, grade, credit_line, point)))
  if (hashes_only) return(invisible())
  agg_png(out, W, H, units = "px", res = 96)
  canvas_setup()
  grade_line <- if (is.na(grade)) "Entry not graded" else
    paste0("Entry grade: ", grade, " (weakest among its key facts)")
  draw_text_panel(kicker, name, subline, place_line, status_line, grade_line, credit_line)
  right_panel()
  invisible(dev.off())
}

# ---- Assemble entities ---------------------------------------------------
factories <- load_factories("data/factories.yml")
accelerators <- load_accelerators("data/accelerators.yml")
labs <- load_labs("data/labs.yml")
models <- load_models("data/models.yml")

all_pts <- factories[!is.na(factories$lat) & !is.na(factories$lon), c("lat", "lon")]
lab_names <- setNames(labs$name_en, labs$id)

dir.create("images/cards", recursive = TRUE, showWarnings = FALSE)
written <- character(0)
card_path <- function(dataset, id) {
  path <- paste0("images/cards/", dataset, "-", id, ".png")
  written <<- c(written, path)
  path
}

# Factories
for (i in seq_len(nrow(factories))) {
  f <- factories[i, ]
  make_entity_card(
    out = card_path("factories", f$id),
    kicker = glue("AI factory · {f$type}"),
    name = f$name_en,
    subline = join_parts(f$name_pinyin),
    place_line = paste(na.omit(c(f$city, f$province)), collapse = ", "),
    status_line = card_claim("Status", f$status, f$status_grade, f$status_claimant),
    grade = f$entry_grade,
    right_panel = function() draw_map(all_pts, data.frame(lat = f$lat, lon = f$lon)),
    point = paste(f$lat, f$lon)
  )
}
cat("Factory cards:", nrow(factories), "\n")

# Accelerators
for (i in seq_len(nrow(accelerators))) {
  a <- accelerators[i, ]
  maker <- if (is.na(a$maker_name_en)) a$maker_external else a$maker_name_en
  make_entity_card(
    out = card_path("accelerators", a$id),
    kicker = glue("Accelerator · {a$origin}"),
    name = a$name_en,
    subline = join_parts(maker, a$name_pinyin),
    place_line = join_parts(if (!is.na(a$workload)) paste("Workload:", a$workload)),
    status_line = if (is.na(a$announced_date)) "" else
      paste("Announced", format(a$announced_date, "%B %Y")),
    grade = a$entry_grade,
    right_panel = function() draw_stack("Accelerators")
  )
}
cat("Accelerator cards:", nrow(accelerators), "\n")

# Labs
for (i in seq_len(nrow(labs))) {
  l <- labs[i, ]
  releases <- sum(models$developer_id == l$id)
  make_entity_card(
    out = card_path("labs", l$id),
    kicker = glue("Model developer · {l$category}"),
    name = l$name_en,
    subline = join_parts(l$name_pinyin),
    place_line = join_parts(l$city, if (!is.na(l$parent_org)) paste("Parent:", l$parent_org)),
    status_line = paste(releases, if (releases == 1) "release" else "releases", "tracked here"),
    grade = l$entry_grade,
    right_panel = function() draw_stack("Models")
  )
}
cat("Lab cards:", nrow(labs), "\n")

# Models
for (i in seq_len(nrow(models))) {
  m <- models[i, ]
  released <- if (is.na(m$release_date)) NA_character_ else format(m$release_date, "%B %Y")
  make_entity_card(
    out = card_path("models", m$id),
    kicker = "Model release",
    name = m$name_en,
    subline = join_parts(name_or(lab_names, m$developer_id)),
    place_line = card_claim("Weights", m$weights, m$weights_grade, m$weights_claimant),
    status_line = card_claim("Release date", released, m$release_date_grade,
                             m$release_date_claimant),
    grade = m$entry_grade,
    right_panel = function() draw_stack("Models"),
    credit_line = if ("Epoch AI" %in% c(m$weights_claimant, m$release_date_claimant))
      "Epoch AI, CC BY 4.0" else ""
  )
}
cat("Model cards:", nrow(models), "\n")

# ---- One card for the site itself. The front page is the URL that actually
# gets shared, and it has no entry to draw a card from. Counted from the data,
# so the card cannot claim more entries than the site holds. No entry grade:
# the site is not an entry. ----
site_out <- "images/cards/site.png"
written <- c(written, site_out)
site_counts <- glue("{nrow(factories)} AI factories · {nrow(accelerators)} accelerators · ",
                    "{nrow(labs)} labs · {nrow(models)} model releases")
card_hashes[[site_out]] <- text_hash(c("Reference map", "China AI Tracker",
                                       "China's AI sector above the silicon layer",
                                       site_counts))
if (!hashes_only) {
  agg_png(site_out, W, H, units = "px", res = 96)
  canvas_setup()
  draw_text_panel("Reference map", "China AI Tracker",
                  "China's AI sector above the silicon layer",
                  site_counts, "", "")
  draw_map(all_pts)
  invisible(dev.off())
  cat("Site card: 1 \n")
}

# ---- One card per layer page. The layer pages are the URL a reader shares
# when they share a dataset, and until now they all showed the site's card.
# Counts come from the data, so a card cannot claim more entries than the
# site holds. No entry grade, because a layer is not an entry. ----
layer_card <- function(out, kicker, name, subline, counts, right_panel) {
  written <<- c(written, out)
  card_hashes[[out]] <<- text_hash(c(kicker, name, subline, counts))
  if (hashes_only) return(invisible())
  agg_png(out, W, H, units = "px", res = 96)
  canvas_setup()
  draw_text_panel(kicker, name, subline, counts, "", "")
  right_panel()
  invisible(dev.off())
}

energy <- load_energy("data/energy.yml")
hubs <- load_hubs("data/hubs.yml")
applications <- load_applications("data/applications.yml")
newest_release <- format(max(models$release_date, na.rm = TRUE), "%B %Y")
operational <- sum(factories$status == "Operational", na.rm = TRUE)

layer_card("images/cards/factories.png", "Layer 3 · Infrastructure", "AI factories",
           "Intelligent computing centres and AI data centres",
           glue("{nrow(factories)} sites · {operational} operational"),
           function() draw_map(all_pts))
layer_card("images/cards/accelerators.png", "Between chips and models", "Accelerators",
           "Domestic and foreign AI accelerator products",
           glue("{nrow(accelerators)} SKUs tracked"),
           function() draw_stack("Accelerators"))
layer_card("images/cards/models.png", "Layer 4 · Models", "Model releases",
           "Weights, parameters and release dates, each graded",
           glue("{nrow(models)} releases · newest {newest_release}"),
           function() draw_stack("Models"))
layer_card("images/cards/labs.png", "Layer 4 · Models", "Labs",
           "The developers behind the releases",
           glue("{nrow(labs)} developers · {nrow(models)} releases"),
           function() draw_stack("Models"))
layer_card("images/cards/energy.png", "Layer 1 · Energy", "Energy",
           "Generation built to run AI compute",
           glue("{nrow(energy)} projects · {format_mw(energy_totals(energy)$built_mw)}"),
           function() draw_stack("Energy"))
layer_card("images/cards/hubs.png", "Supporting data", "Hub nodes",
           "The 东数西算 hub nodes and the clusters inside them",
           glue("{nrow(hubs)} hubs · {nrow(hub_cluster_points(hubs))} clusters"),
           function() draw_stack("Energy"))
layer_card("images/cards/applications.png", "Layer 5 · Applications", "Applications",
           "Deployed uses and the MIIT scenario register",
           glue("{nrow(applications)} deployments"),
           function() draw_stack("Applications"))
cat("Layer cards: 7 \n")

# ---- The hash list, sorted the same way on every machine ----
paths <- sort(names(card_hashes), method = "radix")
writeLines(paste(paths, unname(card_hashes[paths]), sep = "\t"),
           if (hashes_only) args[2] else "images/card-hashes.tsv")

# Delete cards whose entry has gone (a renamed id would otherwise stay published)
orphans <- setdiff(list.files("images/cards", "\\.png$", full.names = TRUE), written)
if (!hashes_only && length(orphans) > 0) {
  file.remove(orphans)
  cat("Removed orphaned cards:", paste(basename(orphans), collapse = ", "), "\n")
}
