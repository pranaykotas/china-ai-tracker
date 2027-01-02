# Tests for the hub, applications and policy datasets and the pages they feed
source(testthat::test_path("../../R/helpers.R"))

seed_hubs <- load_hubs(testthat::test_path("../../data/hubs.yml"))
seed_applications <- load_applications(testthat::test_path("../../data/applications.yml"))
seed_policy <- load_policy(testthat::test_path("../../data/policy.yml"))
seed_register <- load_miit_register(testthat::test_path("../../data/applications.yml"))
seed_factories <- load_factories(testthat::test_path("../../data/factories.yml"))

test_that("every hub node loads with its clusters and its graded blocks", {
  expect_equal(nrow(seed_hubs), 8)
  expect_true(all(c("designation_grade", "designation_claimant", "designation_inference_note",
                    "role_grade", "targets_grade") %in% names(seed_hubs)))
  # A hub spans provinces, so it carries a list of them rather than one point
  expect_true(all(lengths(seed_hubs$provinces) >= 1))
  expect_true(all(lengths(seed_hubs$clusters) >= 1))
  expect_equal(sum(lengths(seed_hubs$clusters)), 10)
  expect_true(all(seed_hubs$designation_grade == "official"))
})

test_that("a hub's clusters render with both names and the starting area", {
  mongolia <- seed_hubs[seed_hubs$id == "inner-mongolia-hub", ]
  html <- hub_clusters_html(mongolia)
  expect_true(grepl("和林格尔数据中心集群", html, fixed = TRUE))
  expect_true(grepl("Horinger New Area", html, fixed = TRUE))
})

test_that("the hub table counts the factories this tracker places in each hub", {
  table_data <- hub_index_table(seed_hubs, seed_factories)
  expect_equal(nrow(table_data), 8)
  rows <- setNames(table_data$`Sites tracked`, seed_hubs$id)
  # Derived from the same seed data the table is built from, so entering a site in a
  # hub updates both sides instead of failing the test.
  for (h in c("inner-mongolia-hub", "ningxia-hub")) {
    expect_equal(unname(rows[[h]]),
                 sum(seed_factories$hub == h, na.rm = TRUE))
  }
  expect_gte(unname(rows[["inner-mongolia-hub"]]), 2)
  # Two hubs still hold no site in this dataset: the Yangtze River Delta and
  # Chengdu-Chongqing. A zero here is a gap in this tracker, not an empty hub.
  expect_equal(unname(rows[["yangtze-delta-hub"]]), 0)
  expect_equal(unname(rows[["chengdu-chongqing-hub"]]), 0)
  # The targets column carries the official badge, never a bare number
  expect_true(all(grepl("evidence-official", table_data$Targets)))
})

test_that("every factory hub resolves to a hub entry", {
  named <- seed_factories$hub[!is.na(seed_factories$hub)]
  expect_true(length(named) > 0)
  expect_true(all(named %in% seed_hubs$id))
})

test_that("applications load with the claimed effect and its grade columns", {
  # A lower bound, not the exact count: this test is about the shape of what
  # loads, and pinning the number made every new entry fail a test that has
  # nothing to say about entry counts.
  expect_gte(nrow(seed_applications), 7)
  expect_true(all(c("claimed_effect_grade", "claimed_effect_claimant",
                    "claimed_effect_inference_note", "claimed_effect_note")
                  %in% names(seed_applications)))
  expect_true(all(!is.na(seed_applications$sector)))
  # An entry's grade is the grade on its one key fact, the claimed effect
  expect_equal(seed_applications$entry_grade, seed_applications$claimed_effect_grade)
})

test_that("an operator or press effect is printed in its claimant's voice", {
  mine <- seed_applications[seed_applications$id == "shandong-energy-pangu-mine", ]
  expect_true(grepl("^Huawei says:", application_effect_html(mine)))
  steel <- seed_applications[seed_applications$id == "baosteel-blast-furnace-model", ]
  expect_true(grepl("^新华社 reported:", application_effect_html(steel)))
  # A filing states the claim outright, and the tracker's caveat sits outside it
  filed <- seed_applications[seed_applications$id == "apollo-go-robotaxi", ]
  expect_false(grepl("says:|reported:", application_effect_html(filed)))
  expect_true(grepl("Tracker's note", application_effect_html(filed)))
})

test_that("an effect with no recorded claim says so rather than printing nothing", {
  empty <- seed_applications[1, ]
  empty$claimed_effect <- NA_character_
  expect_match(application_effect_html(empty), "No effect")
})

test_that("the MIIT register is a count of designations, not of deployments", {
  expect_equal(seed_register$designated_total, 285)
  expect_equal(seed_register$designated_total_grade, "official")
  table_data <- miit_scenario_table(seed_register)
  expect_equal(nrow(table_data), 5)
  expect_true(all(c("Heading", "Cases designated") %in% names(table_data)))
  expect_true(grepl("Designation is not deployment", seed_register$note))
})

test_that("the register's per-heading counts are the tracker's, and add up", {
  counts <- vapply(seed_register$directions, function(d) d$count, numeric(1))
  expect_equal(counts, c(43, 144, 85, 3, 10))
  # The ministry publishes only the total, so every heading count is derived here
  expect_true(all(vapply(seed_register$directions,
                         function(d) d$evidence_grade, character(1)) == "inferred"))
  expect_true(all(nzchar(vapply(seed_register$directions,
                                function(d) d$inference_note, character(1)))))
  # The five headings must account for the 285 the notice states
  expect_equal(sum(counts), seed_register$designated_total)
})

test_that("a heading count is shown with the grade on it, never as a bare number", {
  table_data <- miit_scenario_table(seed_register)
  expect_true(all(grepl("evidence-inferred", table_data$`Cases designated`)))
  expect_match(table_data$`Cases designated`[2], "^144 ")
  # A heading with no established count still reads "Not stated" and carries no badge
  none <- seed_register
  none$directions <- list(list(name_en = "Untallied", count = NULL))
  expect_equal(miit_scenario_table(none)$`Cases designated`, "Not stated")
})

test_that("policy instruments load with the layers each one touches", {
  expect_equal(nrow(seed_policy), 8)
  expect_true(all(lengths(seed_policy$layers) >= 1))
  expect_true(all(unlist(seed_policy$layers) %in%
                    c("energy", "accelerators", "factories", "models", "applications")))
  expect_true(all(seed_policy$summary_grade %in% c("official", "filing")))
  table_data <- policy_index_table(seed_policy)
  expect_equal(nrow(table_data), 8)
  expect_true(any(grepl("Applications", table_data$Layers)))
})

test_that("the instruments the accelerator layer leans on are carried here", {
  # Both are US rules. The accelerator dataset cites them and policy.yml records them,
  # so a reader of either page reaches the same two documents.
  on_accelerators <- seed_policy[vapply(seed_policy$layers,
                                        function(l) "accelerators" %in% l,
                                        logical(1)), ]
  expect_true(nrow(on_accelerators) >= 2)
  expect_true(all(c("bis-2023-23055-advanced-computing-ifr",
                    "bis-2023-23048-entity-list-additions") %in% on_accelerators$id))
  # A Federal Register rule is a filing, not a government body stating its own fact
  expect_true(all(on_accelerators$summary_grade[
    grepl("^bis-", on_accelerators$id)] == "filing"))
})

test_that("the policy table survives a filter that matches nothing", {
  empty <- seed_policy[vapply(seed_policy$layers,
                              function(l) "accelerators" %in% l, logical(1)), ][0, ]
  table_data <- policy_index_table(empty)
  expect_equal(nrow(table_data), 0)
  expect_true(all(c("Instrument", "Issuer", "What it says") %in% names(table_data)))
})

test_that("a government body reporting on itself is voiced, not asserted", {
  longgang <- seed_applications[seed_applications$id == "longgang-government-ai", ]
  expect_equal(longgang$claimed_effect_grade, "operator")
  expect_match(application_effect_html(longgang),
               "^深圳市龙岗区政务服务和数据管理局 says:")
})

test_that("a PUE target renders with the decimals its letter carries", {
  mongolia <- seed_hubs[seed_hubs$id == "inner-mongolia-hub", ]
  expect_match(hub_targets_html(mongolia), "PUE below 1.2[^0-9]")
  delta <- seed_hubs[seed_hubs$id == "yangtze-delta-hub", ]
  expect_match(hub_targets_html(delta), "PUE up to 1.25")
})

test_that("a claimed effect says who could check it, outside the claimant's voice", {
  expect_true("claimed_effect_checkable_by" %in% names(seed_applications))
  expect_true(all(!is.na(seed_applications$claimed_effect_checkable_by)))
  steel <- seed_applications[seed_applications$id == "baosteel-blast-furnace-model", ]
  html <- application_effect_html(steel)
  expect_match(html, "<strong>Tracker's reading — who could check it:</strong>",
               fixed = TRUE)
  # The claimant's voice opens the claim and does not extend over the tracker's reading
  expect_match(html, "^新华社 reported:")
  # An entry with nothing recorded prints the claim without an empty heading
  bare <- steel
  bare$claimed_effect_checkable_by <- NA_character_
  expect_false(grepl("Who could check it", application_effect_html(bare)))
})

test_that("the two deployments added for sector coverage load with filings behind them", {
  added <- seed_applications[seed_applications$id %in%
                               c("pingan-ai-service-representatives",
                                 "chinatelecom-digital-employees"), ]
  expect_equal(nrow(added), 2)
  expect_true(all(added$entry_grade == "filing"))
  expect_setequal(added$sector, c("Finance", "Telecoms"))
  # China Telecom's effect carries the figure the filing states. The value once stopped
  # one clause short of it and four sentences were built on the absence, so the figure is
  # pinned here: an entry asserting a source says nothing is the costliest error this
  # dataset can make, and the only cheap guard is a test that reads the value.
  telecom <- added[added$id == "chinatelecom-digital-employees", ]
  expect_match(telecom$claimed_effect, "over ¥1.4 billion")
  expect_false(grepl("no figure", telecom$claimed_effect_note))
  expect_match(telecom$claimed_effect_checkable_by, "employee benefit")
})

test_that("Ping An's field does not claim an audit the report disclaims", {
  pa <- seed_applications[seed_applications$id == "pingan-ai-service-representatives", ]
  # The interim report states that the company's interim financial reports are
  # unaudited, and every figure recorded sits in the management discussion.
  expect_match(pa$claimed_effect_checkable_by, "[Nn]othing here has been audited")
  expect_false(grepl("auditors do sign", pa$claimed_effect_checkable_by))
  expect_false(grepl("audited to Hong Kong listing standards", pa$significance))
})

test_that("the register note counts the recommending units it describes", {
  # The note once said a provincial department or central enterprise recommended every
  # row. Shenzhen, Qingdao and Ningbo are separately-planned city bureaus, not
  # provincial bodies, and they recommend 18 rows between them.
  expect_match(seed_register$note, "separately-planned city")
  expect_false(grepl("in every row", seed_register$note))
})

# ---- The energy map: the cluster is the unit, never the hub ----

test_that("no hub carries a coordinate and every cluster does", {
  # A hub node is a designation over whole provinces. A single dot for one would be
  # a worse lie than no map, so load_energy has no lat/lon column at all.
  expect_false(any(c("lat", "lon") %in% names(seed_hubs)))

  points <- hub_cluster_points(seed_hubs)
  expect_equal(nrow(points), 10)
  expect_equal(sum(!is.na(points$lat) & !is.na(points$lon)), 10)
  expect_setequal(unique(points$hub_id), seed_hubs$id)
})

test_that("every cluster point says what it is and no two share a coordinate", {
  points <- hub_cluster_points(seed_hubs)
  expect_true(all(points$location_precision %in% names(LOCATION_POINT_TEXT)))
  expect_true(all(nzchar(trimws(points$location_precision_note))))
  expect_equal(anyDuplicated(paste(points$lat, points$lon)), 0L)
})

test_that("a starting area of several places is marked partial, not district", {
  # Query: table(hub_cluster_points(load_energy("data/energy.yml"))$location_precision)
  points <- hub_cluster_points(seed_hubs)
  multi <- grepl("、", points$starting_area_zh)
  expect_equal(points$location_precision[multi],
               rep("partial", sum(multi)))
  expect_match(location_point_text("partial"), "not the whole area")
})

test_that("a cluster with no location keeps its row with NA coordinates", {
  bare <- seed_hubs[1, ]
  bare$clusters <- list(list(list(name_en = "Unlocatable cluster")))
  points <- hub_cluster_points(bare)
  expect_equal(nrow(points), 1)
  expect_true(is.na(points$lat))
  expect_true(is.na(points$location_precision))
})

test_that("each hub gets its own marker colour and an unknown id a grey", {
  colours <- vapply(seed_hubs$id, hub_color, character(1))
  expect_equal(length(unique(colours)), nrow(seed_hubs))
  expect_equal(hub_color("mars-hub"), "#757575")
  expect_equal(hub_color(NA_character_), "#757575")
})

test_that("energy_cluster_points returns the same columns for an empty dataset", {
  full <- hub_cluster_points(seed_hubs)
  empty <- hub_cluster_points(seed_hubs[0, ])
  expect_equal(nrow(empty), 0)
  expect_equal(names(empty), names(full))
})

test_that("the two green direct-connection notices are recorded, with the coal paraphrase corrected", {
  # Both are the instruments the energy layer's projects are built under, and both
  # are cited from the energy page's "What powers everything else" section.
  direct <- seed_policy[seed_policy$id %in%
                          c("ndrc-2025-650-green-direct-connection",
                            "ndrc-2026-688-multi-user-green-direct-connection"), ]
  expect_equal(nrow(direct), 2)
  expect_true(all(direct$summary_grade == "official"))
  expect_true(all(vapply(direct$layers, function(l) "energy" %in% l, logical(1))))

  # The 30 per cent floor is the reason a green direct connection does not make a
  # data centre green, and the page rests an argument on it.
  notice <- seed_policy[seed_policy$id == "ndrc-2025-650-green-direct-connection", ]
  expect_match(notice$summary, "30 per cent of the user's total consumption", fixed = TRUE)

  # Secondary sources paraphrase 650号 as banning coal captive units. The official
  # text contains no 严禁 at all and instead permits a direct connection where those
  # plants have paid the renewables fund. The correction is recorded so that the
  # next person to meet the paraphrase finds it checked rather than repeated.
  expect_match(notice$caveats, "严禁借直连变相新增燃煤自备机组", fixed = TRUE)
  expect_match(notice$caveats, "not in the official text", fixed = TRUE)
  expect_match(notice$caveats, "压减自备电厂出力", fixed = TRUE)
})

test_that("the energy page states what it does not cover", {
  # Every entry in the layer is wind and solar, which is a fact about what gets
  # published rather than about what runs Chinese AI. The page has to say so, or
  # its silence reads as a finding it has not earned.
  body <- paste(readLines("../../energy.qmd", warn = FALSE), collapse = "\n")
  expect_match(body, "## The rest of the supply: coal, nuclear and the grid", fixed = TRUE)
  expect_match(body, "84.57", fixed = TRUE)
  expect_match(body, "nuclear_mw", fixed = TRUE)
  # Coal and nuclear each carry a heading of their own. Buried in a collapsed
  # callout, as nuclear once was, they read as footnotes to three renewables
  # entries rather than as the bulk of what runs the halls.
  expect_match(body, "\n### Coal\n", fixed = TRUE)
  expect_match(body, "\n### Nuclear\n", fixed = TRUE)
  # The national mix is stated above the entry list, not only below it.
  lede <- regexpr("national_supply_sentence", body, fixed = TRUE)
  entries <- regexpr("## The projects", body, fixed = TRUE)
  expect_true(lede > 0 && lede < entries)
  # Any complement of the 84.57 per cent figure is this tracker's subtraction,
  # not a published quantity, and the page must keep saying so.
  expect_match(body, "this tracker's subtraction rather than a published quantity",
               fixed = TRUE)
})

test_that("an instrument's caveats reach a page rather than sitting in the YAML", {
  # The correction to the coal paraphrase is the reason the 650号 entry exists.
  # Recording it where no reader meets it would repeat the error this layer was
  # rebuilt to fix: data that is true, present, and invisible.
  on_energy <- seed_policy[vapply(seed_policy$layers,
                                  function(l) "energy" %in% l, logical(1)), ]
  html <- as.character(policy_caveats_html(on_energy))
  expect_match(html, "What these instruments do not say", fixed = TRUE)
  expect_match(html, "not in the official text", fixed = TRUE)
  expect_match(html, "发改能源〔2025〕650号", fixed = TRUE)

  # An instrument with no caveats contributes no list item, and a set with none
  # renders nothing at all rather than an empty callout.
  expect_null(policy_caveats_html(seed_policy[0, ]))
  bare <- seed_policy[seed_policy$id == "miit-2024-scenarios", ]
  if (nrow(bare) == 1) expect_null(policy_caveats_html(bare))
})

test_that("the national mix loads and is stated in the IEA's voice", {
  n <- load_national_supply("../../data/energy.yml")
  expect_false(is.null(n))
  expect_equal(n$coal, 70)
  expect_equal(n$claimant, "the IEA")

  s <- national_supply_sentence(n)
  # The claimant leads: a modelled projection is never printed as the tracker's
  # own finding, which is the same rule the operator and press grades follow.
  expect_match(s, "^the IEA puts", fixed = FALSE)
  # Each figure keeps the hedge its source gave it. Dropping "about" would turn
  # a modelled estimate into a measurement.
  expect_match(s, "about 70% coal", fixed = TRUE)
  expect_match(s, "nearly 20% renewables", fixed = TRUE)
  expect_match(s, "close to 10% nuclear", fixed = TRUE)
  # Gas has no figure in the report, so the sentence names it without one.
  expect_match(s, "natural gas the remainder", fixed = TRUE)
  expect_false(grepl("NA", s, fixed = TRUE))

  # The stored claimant is "the IEA" because most uses are mid-sentence. Where
  # the sentence opens a paragraph the page asks for the capital, and nothing
  # else about the sentence changes.
  up <- national_supply_sentence(n, capitalise = TRUE)
  expect_match(up, "^The IEA puts")
  expect_equal(substring(up, 2), substring(s, 2))
})

test_that("the energy page sets the national mix against its own entries", {
  # Every entry in the layer is wind and solar. Without the IEA figure beside
  # them the page reads as a claim that Chinese AI runs on renewables, which is
  # the opposite of what the evidence says.
  body <- paste(readLines("../../energy.qmd", warn = FALSE), collapse = "\n")
  expect_match(body, "national_supply_sentence", fixed = TRUE)
  expect_match(body, "280 TWh by 2030", fixed = TRUE)
  # Coal's share falls while coal burn rises; stating either alone misleads.
  expect_match(body, "while coal \\*\\*burn\\*\\* rises")
  # The 84.57 per cent cluster figure must be labelled an outlier, not left to
  # stand as the national picture.
  expect_match(body, "showcase numbers, not the norm", fixed = TRUE)
  # The IEA counts electricity consumed, not certificates bought, and the page
  # has to say so: without it an operator's green PPA claim looks like a
  # contradiction of the national figure rather than a different measurement.
  expect_match(body, "A dedicated line changes what a hall actually draws", fixed = TRUE)
  expect_match(body, "changes the paperwork", fixed = TRUE)
})

test_that("the factories page carries the national mix from the same record", {
  # The map shows where the halls are, and eastern siting is the IEA's own
  # explanation for the coal-dominated mix. A reader who sees the geography
  # without the supply draws the wrong conclusion from the right picture.
  body <- paste(readLines("../../factories.qmd", warn = FALSE), collapse = "\n")
  expect_match(body, "national_supply_callout", fixed = TRUE)
  expect_match(body, "## What powers these sites", fixed = TRUE)
  # The figures are read from data/energy.yml, never retyped here: a correction
  # to the IEA block must reach both pages or neither.
  expect_match(body, "load_national_supply()", fixed = TRUE)
  expect_false(grepl("70 per cent coal", body, fixed = TRUE))
})

test_that("the national mix callout states the physical-contractual distinction", {
  n <- load_national_supply("../../data/energy.yml")
  html <- as.character(national_supply_callout(n, "3 of the 14 entries here publish a power capacity."))
  expect_match(html, "about 70% coal", fixed = TRUE)
  expect_match(html, "close to 10% nuclear", fixed = TRUE)
  # The IEA's mix is electricity consumed, not electricity contracted. Without
  # that line an operator's green PPA claim looks like a contradiction of it.
  expect_match(html, "not the contractual mix", fixed = TRUE)
  # The siting attribution is the reason this belongs on a page about where
  # sites are, so it travels with the figures.
  expect_match(html, "mostly in the east", fixed = TRUE)
  expect_match(html, "3 of the 14 entries", fixed = TRUE)
  expect_match(html, "energy.html", fixed = TRUE)
  expect_false(grepl("NA", html, fixed = TRUE))

  # No record, no callout: the page prints nothing rather than an empty box.
  expect_equal(as.character(national_supply_callout(NULL)), "")
})

test_that("the domain vocabulary loads and is the one the validator checks", {
  # One list, two readers. scripts/validate_data.py checks entries against this
  # block and applications.qmd groups the page by it; a second copy in R is the
  # drift this block exists to prevent.
  s <- load_sectors("../../data/applications.yml")
  expect_false(is.null(s))
  expect_true(nrow(s) >= 10)
  expect_true("Robotics and embodied AI" %in% s$name_en)
  # Order is editorial and is the page's render order, so it must survive loading.
  expect_equal(s$name_en[1], "Healthcare")
  expect_true(all(nzchar(s$name_en)))

  expect_null(load_sectors("../../data/does-not-exist.yml"))
})

test_that("domain coverage counts the empty domains rather than dropping them", {
  apps <- load_applications("../../data/applications.yml")
  s <- load_sectors("../../data/applications.yml")
  cov <- application_domain_coverage(apps, s)

  # Every domain keeps a row, whether or not anything was sourced for it.
  expect_equal(nrow(cov), nrow(s))
  expect_equal(sum(cov$n), nrow(apps))

  # Occupied domains sort first, so the page does not open on empty headings.
  # This must hold when no domain is empty and the sort is a no-op.
  expect_false(is.unsorted(cov$n == 0))

  # Supplier names come from the entries, so an empty domain names nobody and
  # no firm appears on the page without a cited entry behind it. Written as
  # two implications rather than as "some domain is empty": every domain
  # carrying a deployment is currently filled, and that is a fact about the
  # data on a given day, not something the function should require. The empty
  # path is exercised against a synthetic sector list below, so closing the
  # last gap cannot quietly stop testing it.
  expect_true(all(cov$suppliers[cov$n == 0] == ""))
  expect_true(all(nzchar(cov$suppliers[cov$n > 0])))

  # Robotics was the domain the vocabulary was extended for and it now carries
  # the Zhaofeng line. Its note still states the bar, because the next robotics
  # lead will be a shipment total and has to fail against something.
  robotics <- cov[cov$name_en == "Robotics and embodied AI", ]
  expect_true(robotics$n >= 1)
  expect_match(robotics$note, "not a deployment", fixed = TRUE)
  expect_match(robotics$suppliers, "Leju", fixed = TRUE)
})

test_that("the coverage strip links to headings that exist", {
  apps <- load_applications("../../data/applications.yml")
  cov <- application_domain_coverage(apps, load_sectors("../../data/applications.yml"))
  html <- as.character(domain_coverage_html(cov))

  expect_match(html, "domain-grid", fixed = TRUE)
  # An occupied domain links to the heading applications.qmd writes with the same
  # function. Every domain is occupied at present, so the unlinked case is
  # checked against a synthetic sector list in its own test below.
  expect_match(html, paste0("href=\"#", domain_anchor("Healthcare"), "\""), fixed = TRUE)
  expect_true(all(cov$n > 0))

  # Quarto slugs a heading from its whole text, so "Healthcare · 医疗健康" becomes
  # "healthcare-医疗健康". The prefix keeps this id off that collision course.
  expect_equal(domain_anchor("Mining and heavy industry"), "domain-mining-and-heavy-industry")

  expect_equal(as.character(domain_coverage_html(NULL)), "")
})

test_that("the applications page is grouped by domain and names its gaps", {
  body <- paste(readLines("../../applications.qmd", warn = FALSE), collapse = "\n")
  expect_match(body, "## Coverage by domain", fixed = TRUE)
  expect_match(body, "## Deployments, by domain", fixed = TRUE)
  expect_match(body, "domain_coverage_html", fixed = TRUE)
  # The heading carries the same id the chips link to, written by one function.
  expect_match(body, "domain_anchor(domain)", fixed = TRUE)
  # The test for what earns an entry has to be on the page, or "thin" reads as
  # an admission rather than as a standard.
  expect_match(body, "a figure that would change if the system were switched off",
               fixed = TRUE)
})

test_that("a jointly claimed effect is voiced in the plural", {
  # Two companies announced the Zhaofeng line together, and "Zhaofeng and Leju
  # says" is the kind of wart that makes a sourced page read as assembled by
  # machine. Only the present tense needs the agreement.
  expect_match(claim_voice("x", "operator", "Zhaofeng and Leju"),
               "^Zhaofeng and Leju say: ")
  expect_match(claim_voice("x", "operator", "Huawei"), "^Huawei says: ")
  expect_match(claim_voice("x", "press", "Reuters and Caixin"),
               "^Reuters and Caixin reported: ")
})

test_that("robotics carries a sourced deployment, not a shipment total", {
  apps <- load_applications("../../data/applications.yml")
  r <- apps[apps$sector == "Robotics and embodied AI", ]
  expect_equal(nrow(r), 1)
  # The operator is the factory, not the robot maker: a supplier's own sales
  # figure is the thing this domain's note rules out.
  expect_match(r$deployed_by_en, "Zhaofeng", fixed = TRUE)
  expect_match(r$supplier_en, "Leju", fixed = TRUE)
  expect_equal(r$claimed_effect_grade, "operator")
  # The counter-figure has to survive: the robots are slower than the worker
  # beside them, and an entry that dropped that would be a press release.
  expect_match(r$claimed_effect_note, "about 15 seconds", fixed = TRUE)
  expect_match(r$significance, "921", fixed = TRUE)
  expect_true(length(r$sources[[1]]) >= 2)
})

test_that("an unsourced domain keeps its row, names nobody and gets no link", {
  # Every real domain now carries a deployment, so this path is exercised
  # against a synthetic sector list. It is the behaviour the coverage strip
  # exists for: a gap has to stay visible and must not become a dead link to
  # a heading applications.qmd never wrote.
  apps <- load_applications("../../data/applications.yml")
  s <- rbind(
    load_sectors("../../data/applications.yml")[0, ],
    data.frame(name_en = "Healthcare", name_zh = "医疗健康",
               note = NA_character_, stringsAsFactors = FALSE),
    data.frame(name_en = "Deep sea mining", name_zh = "深海采矿",
               note = NA_character_, stringsAsFactors = FALSE)
  )
  cov <- application_domain_coverage(apps, s)

  gap <- cov[cov$name_en == "Deep sea mining", ]
  expect_equal(gap$n, 0L)
  expect_equal(gap$suppliers, "")

  # Occupied domains still sort ahead of the gap.
  expect_equal(cov$name_en[1], "Healthcare")

  html <- as.character(domain_coverage_html(cov))
  expect_match(html, "none sourced", fixed = TRUE)
  expect_match(html, paste0("href=\"#", domain_anchor("Healthcare"), "\""), fixed = TRUE)
  # The gap is named but not linked.
  expect_match(html, "Deep sea mining", fixed = TRUE)
  expect_false(grepl(paste0("href=\"#", domain_anchor("Deep sea mining"), "\""),
                     html, fixed = TRUE))
})
