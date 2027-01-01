# Draw the site favicon: a maroon square carrying the tracker's map pin.
# One static asset, drawn once — committed together with this script so it
# can be redrawn if the palette moves. Not a social card; the cards live in
# R/generate_social_cards.R.
# Run: Rscript scripts/make_favicon.R
library(ragg)

# The card palette (R/generate_social_cards.R): maroon, ink, amber
PANEL <- "#620d3c"; INK <- "#F2EDE6"; ACCENT <- "#f1a222"

agg_png("images/favicon.png", 512, 512, units = "px", res = 96)
par(mar = c(0, 0, 0, 0))
plot.new(); plot.window(xlim = c(0, 1), ylim = c(0, 1))
rect(0, 0, 1, 1, col = PANEL, border = NA)
# The pin: an ink circle with a tail whose top edge is a chord inside it,
# and an amber dot at the centre — the map marker the site draws everywhere
symbols(0.5, 0.585, circles = 0.19, inches = FALSE, add = TRUE, bg = INK, fg = INK)
polygon(c(0.5 - 0.115, 0.5 + 0.115, 0.5), c(0.475, 0.475, 0.16), col = INK, border = NA)
symbols(0.5, 0.585, circles = 0.075, inches = FALSE, add = TRUE, bg = ACCENT, fg = ACCENT)
invisible(dev.off())
cat("Wrote images/favicon.png\n")
