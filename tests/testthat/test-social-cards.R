# ---- The card image every rendered page actually advertises ----
#
# This file exists because of a bug that was invisible in this checkout. The
# front page inherited its card from `website: image:` in _quarto.yml, which
# every other page overrides in its own front matter. Newer Quarto treats that
# site-level value as a fallback and prefers the page's first rendered figure,
# so the deployed front page advertised the release-cadence ggplot panel as its
# card while every layer and profile page was correct. CI installs the latest
# Quarto and this checkout is pinned at 1.5.57, so a local render disagreed
# with the deployed one and showed nothing wrong.
#
# These read the rendered site rather than the .qmd front matter on purpose: the
# front matter is the input to the bug, not the bug. What a scraper sees is the
# only thing that settles it.
#
# They therefore SKIP in CI, which runs the tests before `quarto render` so that
# they see the committed generated pages. That is the same limitation the
# rendered-payload test in test-index-map.R carries, and it matters more here:
# CI renders on a newer Quarto than this checkout, and pinning it is not
# available (see the comment in .github/workflows/deploy.yml). A local pass
# proves the local render is correct, not the deployed one. After a Quarto
# upgrade, check the deployed page itself.

source(testthat::test_path("../../R/helpers.R"))

rendered_pages <- function() {
  root <- testthat::test_path("../../_site")
  if (!dir.exists(root)) return(character(0))
  list.files(root, pattern = "[.]html$", recursive = TRUE, full.names = TRUE)
}

card_meta <- function(html, property) {
  m <- regmatches(html, gregexpr(
    paste0('<meta (?:property|name)="', property,
           '" content="([^"]*)"'), html, perl = TRUE))[[1]]
  sub('.*content="([^"]*)".*', "\\1", m)
}

test_that("every rendered page advertises a real card, not a figure from the page", {
  pages <- rendered_pages()
  skip_if(length(pages) == 0, "the site has not been rendered in this checkout")

  offenders <- list()
  for (page in pages) {
    html <- paste(readLines(page, warn = FALSE), collapse = "\n")
    images <- c(card_meta(html, "og:image"), card_meta(html, "twitter:image"))
    if (length(images) == 0) next
    # A card image is one this repo drew for the purpose. A path under
    # *_files/figure-html is a plot rendered into the body of the page: it has
    # no title, no framing and the wrong aspect ratio, and it is what Quarto
    # falls back to when a page states no image of its own.
    bad <- images[!grepl("/images/cards/", images, fixed = TRUE)]
    if (length(bad)) {
      offenders[[length(offenders) + 1]] <-
        paste0(sub(".*/_site/", "", page), " -> ", paste(unique(bad), collapse = ", "))
    }
  }
  expect_equal(unlist(offenders), NULL)
})

test_that("the card each page names was actually drawn", {
  pages <- rendered_pages()
  skip_if(length(pages) == 0, "the site has not been rendered in this checkout")
  cards <- testthat::test_path("../../images/cards")
  skip_if(!dir.exists(cards), "the cards have not been generated in this checkout")

  missing <- character(0)
  for (page in pages) {
    html <- paste(readLines(page, warn = FALSE), collapse = "\n")
    for (img in unique(c(card_meta(html, "og:image"), card_meta(html, "twitter:image")))) {
      if (!grepl("/images/cards/", img, fixed = TRUE)) next
      file <- file.path(cards, basename(img))
      # A tag pointing at a card that was never drawn is a 404 in every
      # scraper, and the page itself looks perfectly healthy.
      if (!file.exists(file)) {
        missing <- c(missing, paste0(sub(".*/_site/", "", page), " -> ", basename(img)))
      }
    }
  }
  expect_equal(missing, character(0))
})

test_that("the front page is covered by the check above", {
  pages <- rendered_pages()
  skip_if(length(pages) == 0, "the site has not been rendered in this checkout")
  # Named explicitly: the front page was the only page relying on the site-level
  # fallback, so a check that silently skipped it would have passed throughout
  # the period the bug was live.
  index <- grep("_site/index[.]html$", pages, value = TRUE)
  expect_equal(length(index), 1)
  html <- paste(readLines(index, warn = FALSE), collapse = "\n")
  expect_equal(card_meta(html, "og:image"),
               "https://ai-china.pranaykotas.com/images/cards/site.png")
  expect_equal(card_meta(html, "twitter:image"),
               "https://ai-china.pranaykotas.com/images/cards/site.png")
})
