# Applications layer: domains as the page's spine

**Date:** 2027-01-01
**Status:** agreed in conversation, approach A of three

## The problem

The applications layer holds seven deployments. The page renders them as one flat
table followed by one flat list of profiles. `sector` is a column and a line of
metadata, nothing more.

Two consequences:

1. A reader cannot see which parts of China's AI economy this tracker has covered
   and which it has not. The seven entries happen to sit in seven different
   sectors, one each, and the page never says so.
2. Robotics and embodied AI, which is among the most visible things in Chinese AI,
   has no entry and no mention anywhere in the repository. Its absence is
   invisible, so it reads as "not a thing" rather than "not yet sourced".

The layer is thin because seven is thin. Restructuring does not fix that. It does
fix the invisibility of what is missing, which is the part a reader can act on.

## What a reader should leave with

What has demonstrably been deployed, in each domain, with the names of a few firms
building in that domain. Not a directory of companies. Not a survey of the sector
written by this tracker.

## Goals

- Domain is the organising axis of the page, for both the table and the profiles.
- Domains with no sourced deployment appear by name and say so.
- Firm names appear, cited, without adding a supplier dataset.
- No change to what an entry is: a deployed use with an effect somebody claimed.

## Non-goals

- A suppliers or company dataset. Rejected: a list of firms with no effects
  attached is what this layer exists not to be.
- A standing prose brief per domain. Rejected: unsourced sector commentary by this
  tracker is the "laundering service for state-adjacent PR" failure the design
  spec names as this layer's chief risk.
- Changing the unit of an entry, or the `claimed_effect` shape.

## Anti-goal

A page that looks fuller than the evidence behind it. If making the gaps visible
makes the layer look worse, that is the correct outcome.

## Approaches considered

**A. Domain spine (chosen).** Fixed domain list; profiles grouped under domain
headings; a coverage strip counted from the data; empty domains named. Supplier
names per domain are generated from the entries' own `supplier_en` fields, so
every name on the page is already carried by a cited entry.

**B. Domain briefs.** Same grouping plus a standing paragraph per domain on who
builds there. Rejected: the paragraphs would be this tracker's own unsourced
survey.

**C. Separate suppliers table.** Deployments unchanged, plus a flat firms table.
Rejected: a company directory without effects.

## Decisions

**The domain vocabulary lives in `data/applications.yml`, not in code.** It exists
today as `APPLICATION_SECTOR`, a hardcoded Python set in
`scripts/validate_data.py`, and R does not know about it. Grouping needs the list
in R too, and a second copy would drift the way `FACTORY_STATUS` and
`location.precision` already have. It moves into a `sectors:` sibling block in
`data/applications.yml`, read by `read_sibling_block` in Python and a bespoke
`load_sectors` in R, following the pattern `miit_register` already uses.

**The list is this tracker's, and the page says so.** MIIT's own five headings
(技术底座, 行业赋能, 产品应用, 支撑保障, 专题) are directions rather than industries,
and the attachment is not organised by industry at all, so they cannot serve.

**The vocabulary, thirteen entries.** The seven in use plus six that are empty:
Healthcare, Transport, Manufacturing, Mining and heavy industry, Finance,
Telecoms, Public administration, Robotics and embodied AI, Education, Agriculture,
Retail and logistics, Energy, Content and media.

`Scientific Research` and `Retail` were in the Python set and are replaced:
`Retail` by `Retail and logistics`, `Scientific Research` dropped, since no entry
used either and a domain list should describe where AI is deployed in China rather
than where this tracker once imagined it might be.

**Order is editorial and stored.** Domains render in the order the YAML lists
them, occupied ones first, so the page does not open on six empty headings.

## What gets built

- `data/applications.yml`: new `sectors:` sibling block.
- `scripts/validate_data.py`: read the vocabulary from the block instead of the
  constant; reject an entry whose sector is not in it; reject a block entry with
  no `name_en`.
- `R/helpers.R`: `load_sectors()`, `application_domain_coverage()`,
  `domain_coverage_html()`, `domain_suppliers()`.
- `applications.qmd`: coverage strip, profiles grouped under domain headings,
  empty domains named with what would fill them.
- Tests in both suites.

## Left to the builder

Wording of the coverage strip and the empty-domain line. Whether the coverage
strip is a table or a run of chips.

## Follow-on, not in this change

Sourcing deployments to fill the empty domains, robotics first. The restructure
makes the holes visible; only entries close them.
