# Draw the site icons: a maroon square carrying the tracker's map pin.
# Static assets, drawn once — committed together with this script so they can
# be redrawn if the palette moves. Not social cards; those live in
# R/generate_social_cards.R.
#
# Each size is DRAWN, not downscaled. The pin is a few vector shapes, so
# redrawing at 32 px keeps the tail and the centre dot crisp where resampling
# a 512 px bitmap would smear them into a maroon blur.
#
# Run: Rscript scripts/make_favicon.R
#      then scripts/make_favicon_ico.py to wrap the 32 px file as favicon.ico
library(ragg)

# The card palette (R/generate_social_cards.R): maroon, ink, amber
PANEL <- "#620d3c"; INK <- "#F2EDE6"; ACCENT <- "#f1a222"

# ---- The mark: an ink circle with a tail whose top edge is a chord inside it,
# and an amber dot at the centre — the map marker the site draws everywhere.
# `pad` insets the mark for the Apple touch icon, which iOS renders edge to edge
# on a home screen where a full-bleed mark looks cramped against its neighbours.
draw_pin <- function(path, px, pad = 0) {
  agg_png(path, px, px, units = "px", res = 96)
  on.exit(invisible(dev.off()), add = TRUE)
  par(mar = c(0, 0, 0, 0))
  plot.new(); plot.window(xlim = c(0, 1), ylim = c(0, 1))
  rect(0, 0, 1, 1, col = PANEL, border = NA)
  s <- 1 - 2 * pad                      # scale the mark, keep it centred
  at <- function(v) pad + v * s
  symbols(at(0.5), at(0.585), circles = 0.19 * s, inches = FALSE,
          add = TRUE, bg = INK, fg = INK)
  polygon(c(at(0.5 - 0.115), at(0.5 + 0.115), at(0.5)),
          c(at(0.475), at(0.475), at(0.16)), col = INK, border = NA)
  symbols(at(0.5), at(0.585), circles = 0.075 * s, inches = FALSE,
          add = TRUE, bg = ACCENT, fg = ACCENT)
  cat("Wrote", path, paste0("(", px, "px)"), "\n")
}

# The <link rel="icon"> target: big enough for a browser tab on a retina
# display and for anything that reads the tag rather than guessing a path.
draw_pin("images/favicon.png", 512)

# Wrapped into favicon.ico by scripts/make_favicon_ico.py. Browsers and several
# link-preview scrapers request /favicon.ico at the document root before they
# read any markup, so the file has to exist at that exact path.
draw_pin("images/favicon-32.png", 32)

# iOS "Add to Home Screen", and the fallback some chat clients reach for when an
# og:image is slow. 180 px is Apple's current size; padded, because iOS applies
# its own rounded mask and crops nothing. At the project root, not images/,
# because iOS requests /apple-touch-icon.png before it reads any markup.
draw_pin("apple-touch-icon.png", 180, pad = 0.12)
