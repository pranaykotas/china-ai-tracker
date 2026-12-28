# Tests for the energy, applications and policy datasets and the two pages they feed
source(testthat::test_path("../../R/helpers.R"))

seed_energy <- load_energy(testthat::test_path("../../data/energy.yml"))
seed_applications <- load_applications(testthat::test_path("../../data/applications.yml"))
seed_policy <- load_policy(testthat::test_path("../../data/policy.yml"))
seed_register <- load_miit_register(testthat::test_path("../../data/applications.yml"))
seed_factories <- load_factories(testthat::test_path("../../data/factories.yml"))

test_that("every hub node loads with its clusters and its graded blocks", {
  expect_equal(nrow(seed_energy), 8)
  expect_true(all(c("designation_grade", "designation_claimant", "designation_inference_note",
                    "role_grade", "targets_grade") %in% names(seed_energy)))
  # A hub spans provinces, so it carries a list of them rather than one point
  expect_true(all(lengths(seed_energy$provinces) >= 1))
  expect_true(all(lengths(seed_energy$clusters) >= 1))
  expect_equal(sum(lengths(seed_energy$clusters)), 10)
  expect_true(all(seed_energy$designation_grade == "official"))
})

test_that("a hub's clusters render with both names and the starting area", {
  mongolia <- seed_energy[seed_energy$id == "inner-mongolia-hub", ]
  html <- energy_clusters_html(mongolia)
  expect_true(grepl("和林格尔数据中心集群", html, fixed = TRUE))
  expect_true(grepl("Horinger New Area", html, fixed = TRUE))
})

test_that("the hub table counts the factories this tracker places in each hub", {
  table_data <- energy_index_table(seed_energy, seed_factories)
  expect_equal(nrow(table_data), 8)
  rows <- setNames(table_data$`Sites tracked`, seed_energy$id)
  expect_equal(unname(rows[["inner-mongolia-hub"]]), 1)
  expect_equal(unname(rows[["ningxia-hub"]]), 0)
  # The targets column carries the official badge, never a bare number
  expect_true(all(grepl("evidence-official", table_data$Targets)))
})

test_that("every factory hub resolves to an energy entry", {
  named <- seed_factories$hub[!is.na(seed_factories$hub)]
  expect_true(length(named) > 0)
  expect_true(all(named %in% seed_energy$id))
})

test_that("applications load with the claimed effect and its grade columns", {
  expect_equal(nrow(seed_applications), 5)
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
  # The notice states no count under any heading, so none is invented
  expect_true(all(table_data$`Cases designated` == "Not stated"))
  expect_true(grepl("Designation is not deployment", seed_register$note))
})

test_that("policy instruments load with the layers each one touches", {
  expect_equal(nrow(seed_policy), 4)
  expect_true(all(lengths(seed_policy$layers) >= 1))
  expect_true(all(unlist(seed_policy$layers) %in%
                    c("energy", "accelerators", "factories", "models", "applications")))
  expect_true(all(seed_policy$summary_grade == "official"))
  table_data <- policy_index_table(seed_policy)
  expect_equal(nrow(table_data), 4)
  expect_true(any(grepl("Applications", table_data$Layers)))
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
  mongolia <- seed_energy[seed_energy$id == "inner-mongolia-hub", ]
  expect_match(energy_targets_html(mongolia), "PUE below 1.2[^0-9]")
  delta <- seed_energy[seed_energy$id == "yangtze-delta-hub", ]
  expect_match(energy_targets_html(delta), "PUE up to 1.25")
})
