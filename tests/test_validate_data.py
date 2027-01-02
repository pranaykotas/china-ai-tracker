import glob
"""Tests for the data validator.

The validator keeps its errors and warnings in two module-level lists, so each
helper below clears them first and returns whatever the call under test added.
"""

import sys
from pathlib import Path

import pytest
import requests
import yaml

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))

import validate_data as vd  # noqa: E402
from validate_data import FACTORY_KEY_FACTS, entry_grade  # noqa: E402


def _reset():
    vd.errors.clear()
    vd.warnings.clear()


def run_check(fields: dict) -> list[str]:
    """Run check_evidence_grade over a {field: block} mapping; return the errors."""
    _reset()
    for field, block in fields.items():
        vd.check_evidence_grade("test", field, block)
    return list(vd.errors)


def validate_one(entry: dict) -> list[str]:
    """Validate a single factory entry as given; return the errors."""
    _reset()
    vd.validate_factory_entry(entry)
    return list(vd.errors)


def warnings_for(entry: dict) -> list[str]:
    """Validate a single factory entry as given; return the warnings."""
    _reset()
    vd.validate_factory_entry(entry)
    return list(vd.warnings)


# ---- evidence_grade ----

def test_evidence_grade_rejects_unknown_value():
    errs = run_check({"compute": {"claimed_flops_p": 100, "evidence_grade": "rumour"}})
    assert any("evidence_grade" in e for e in errs)


def test_inferred_requires_inference_note():
    errs = run_check({"power": {"capacity_mw": 50, "evidence_grade": "inferred"}})
    assert any("inference_note" in e for e in errs)


def test_inferred_with_note_passes():
    errs = run_check({"power": {"capacity_mw": 50, "evidence_grade": "inferred",
                                "inference_note": "derived from 2,000 racks at 25kW"}})
    assert errs == []


def test_block_without_any_grade_is_rejected():
    errs = run_check({"compute": {"claimed_flops_p": 100}})
    assert any("evidence_grade" in e for e in errs)


# ---- entry_grade ----

def test_entry_grade_is_weakest_key_fact():
    e = {"status": {"value": 1, "evidence_grade": "official"}, "compute": {"value": 1, "evidence_grade": "press"},
         "accelerators": [{"value": 1, "evidence_grade": "filing"}], "investment": {"value": 1, "evidence_grade": "filing"}}
    assert entry_grade(e, FACTORY_KEY_FACTS) == "press"


def test_entry_grade_ignores_power_and_utilisation():
    e = {"status": {"value": 1, "evidence_grade": "official"}, "compute": {"value": 1, "evidence_grade": "official"},
         "accelerators": [{"value": 1, "evidence_grade": "official"}], "investment": {"value": 1, "evidence_grade": "official"},
         "power": {"value": 1, "evidence_grade": "inferred", "inference_note": "x"},
         "utilisation": {"state": "Unknown", "evidence_grade": "press"}}
    assert entry_grade(e, FACTORY_KEY_FACTS) == "official"


def test_missing_key_fact_is_not_graded_as_filing():
    e = {"status": {"value": 1, "evidence_grade": "official"}}          # no compute, accelerators, investment
    assert entry_grade(e, FACTORY_KEY_FACTS) == "official"
    assert any("missing key fact" in w for w in warnings_for(e))


def test_entry_grade_is_none_when_no_key_fact_is_graded():
    assert entry_grade({"id": "x"}, FACTORY_KEY_FACTS) is None


def test_entry_grade_takes_weakest_within_an_accelerator_list():
    e = {"accelerators": [{"value": 1, "evidence_grade": "official"}, {"value": 1, "evidence_grade": "inferred",
                                                           "inference_note": "x"}]}
    assert entry_grade(e, FACTORY_KEY_FACTS) == "inferred"


# ---- per-entry checks ----

def test_coords_outside_mainland_china_rejected():
    errs = validate_one({"location": {"lat": 25.03, "lon": 121.56}})   # Taipei
    assert any("coordinates" in e for e in errs)


def test_pingtan_fujian_is_not_mistaken_for_taiwan():
    """Pingtan county (25.50 N, 119.79 E) is mainland and sits just west of the box."""
    errs = validate_one({"location": {"lat": 25.50, "lon": 119.79}})
    assert not any("coordinates" in e for e in errs)


# A marker is not a polygon: every map clips China of India's official boundary,
# and the validator tests each coordinate against the same file. Both directions
# are pinned, because a bounding box failed in both: it let southern Aksai Chin
# through and rejected places China administers east of the Arunachal line.

@pytest.mark.parametrize("lat,lon,place", [
    (35.2, 79.3, "Aksai Chin"),               # the point the R polygon test uses
    (33.7, 78.9, "southern Aksai Chin"),      # below any box starting at 34.0 N
    (32.7, 79.45, "Demchok"),
    (33.9, 78.9, "Pangong"),
    (36.3, 76.3, "Shaksgam valley"),
    (35.92, 74.3, "Gilgit"),
    (28.0, 94.0, "Arunachal Pradesh"),
])
def test_coordinates_inside_indias_official_boundary_are_rejected(lat, lon, place):
    errs = validate_one({"location": {"lat": lat, "lon": lon}})
    assert any("India's official boundary" in e for e in errs), place


@pytest.mark.parametrize("lat,lon,place", [
    (29.24, 91.77, "Zedang, seat of Shannan city"),
    (27.99, 91.95, "Cona, Tibet"),
    (29.22, 94.21, "Mainling, Tibet"),
    (29.33, 95.33, "Medog, Tibet"),
    (29.65, 94.36, "Nyingchi, Tibet"),
    (37.11, 79.93, "Hotan, Xinjiang"),
    (33.38, 79.71, "Rutog, Tibet"),
])
def test_places_china_administers_outside_that_boundary_pass(lat, lon, place):
    errs = validate_one({"location": {"lat": lat, "lon": lon}})
    assert not any("coordinates" in e for e in errs), place


def test_every_coordinate_in_the_data_clears_the_boundary_test():
    """Read from factories.yml, so a new entry is covered without editing this test."""
    import yaml
    repo = Path(__file__).resolve().parents[1]
    with open(repo / "data" / "factories.yml", encoding="utf-8") as f:
        entries = yaml.safe_load(f)["factories"]
    assert entries
    for e in entries:
        errs = validate_one({"location": e["location"]})
        assert not any("coordinates" in err for err in errs), e["id"]


def test_a_block_holding_only_an_annotation_states_nothing():
    """`precision` describes a figure; with no figure the block is an empty claim."""
    block = {"claimed_flops_p": None, "precision": "unspecified",
             "evidence_grade": "press", "claimant": "新华社"}
    assert vd.states_nothing(block)
    assert entry_grade({"compute": block}, FACTORY_KEY_FACTS) is None


def test_a_reason_for_a_missing_figure_is_not_a_figure():
    """`no_figure_reason` says why the field is empty. It must not fill the field,
    must not grade the entry, and must not be an unknown key."""
    block = {"claimed_flops_p": None, "precision": "unspecified",
             "no_figure_reason": "中国能源报 states a carrying ceiling, not installed compute.",
             "evidence_grade": "press", "claimant": "中国能源报"}
    assert vd.states_nothing(block)
    assert entry_grade({"compute": block}, FACTORY_KEY_FACTS) is None
    assert not any("unknown key" in e for e in validate_one({"compute": block}))


def test_the_two_qingyang_entries_give_a_reason_instead_of_a_figure():
    """Read from factories.yml, so the rule is checked against the real data."""
    import yaml
    repo = Path(__file__).resolve().parents[1]
    with open(repo / "data" / "factories.yml", encoding="utf-8") as f:
        entries = yaml.safe_load(f)["factories"]
    by_id = {e["id"]: e for e in entries}
    for site in ("qingyang-ceec-park", "qingyang-cmcc-dc"):
        compute = by_id[site]["compute"]
        assert compute["claimed_flops_p"] is None, site
        assert compute["no_figure_reason"].strip(), site


def test_explicit_null_precision_falls_back_to_unspecified():
    errs = validate_one({"compute": {"claimed_flops_p": 100, "precision": None,
                                     "evidence_grade": "press"}})
    assert not any("precision" in e for e in errs)


def test_future_dated_entry_rejected():
    errs = validate_one({"last_verified": "2099-01-01"})
    assert any("future" in e for e in errs)


def test_bad_status_rejected():
    errs = validate_one({"status": {"value": "Under construction", "evidence_grade": "press"}})
    assert any("status.value" in e for e in errs)


def test_idle_status_accepted():
    errs = validate_one({"status": {"value": "Idle", "evidence_grade": "press", "claimant": "量子位"}})
    assert not any("status" in e for e in errs)


def test_scalar_status_rejected():
    """An ungraded bare string would carry no grade, skip the missing-key-fact
    warning, and so report as the strongest grade on no evidence at all."""
    errs = validate_one({"status": "Operational"})
    assert any("graded block" in e for e in errs)


def test_non_unknown_utilisation_needs_a_source_note():
    errs = validate_one({"utilisation": {"state": "Reported idle", "evidence_grade": "press"},
                         "sources": []})
    assert any("utilisation" in e for e in errs)


# ---- the shipped dataset ----

def test_seed_factories_validate_clean():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    vd.validate_factories(str(repo / "data" / "factories.yml"))
    assert vd.errors == []


def test_main_skips_datasets_that_do_not_exist_yet(tmp_path, monkeypatch, capsys):
    monkeypatch.chdir(tmp_path)
    _reset()
    with pytest.raises(SystemExit) as exc:
        vd.main([])
    assert exc.value.code == 0
    out = capsys.readouterr().out
    assert "No data files found yet" in out
    assert "No errors." in out


# ---- accelerators: the maker join ----

def validate_accelerators_data(entries: list, firm_ids: set | None) -> list[str]:
    """Run the maker checks over a list of accelerator entries; return the errors."""
    _reset()
    for a in entries:
        vd.check_maker(f"accelerators/{a.get('id')}", a, firm_ids)
    return list(vd.errors)


def test_unresolvable_maker_id_is_an_error():
    errs = validate_accelerators_data([{"id": "x", "maker_id": "nonexistent"}], {"hisilicon"})
    assert any("maker_id" in e and "nonexistent" in e for e in errs)


def test_both_maker_fields_set_is_an_error():
    errs = validate_accelerators_data([{"id": "x", "maker_id": "hisilicon",
                                        "maker_external": "Nvidia"}], {"hisilicon"})
    assert any("exactly one" in e for e in errs)


def test_neither_maker_field_set_is_an_error():
    errs = validate_accelerators_data([{"id": "x"}], {"hisilicon"})
    assert any("exactly one" in e for e in errs)


def test_foreign_sku_needs_no_firm_id():
    errs = validate_accelerators_data([{"id": "h20", "maker_external": "Nvidia",
                                        "origin": "Foreign"}], {"hisilicon"})
    assert errs == []


def test_offline_run_does_not_check_maker_ids():
    """With firm_ids None the maker_id is left unresolved; the other rules still bite."""
    errs = validate_accelerators_data([{"id": "x", "maker_id": "nonexistent",
                                        "origin": "Domestic"}], None)
    assert errs == []


def test_origin_must_match_the_maker_field_that_is_set():
    errs = validate_accelerators_data([{"id": "x", "maker_external": "Nvidia",
                                        "origin": "Domestic"}], {"hisilicon"})
    assert any("origin" in e for e in errs)


# ---- accelerators: fetching the cross-repo firm ids ----

class _FakeResponse:
    def __init__(self, payload):
        self._payload = payload

    def raise_for_status(self):
        return None

    def json(self):
        return self._payload


def raise_connection_error(*args, **kwargs):
    raise requests.exceptions.ConnectionError("no route to host")


def returns_empty_list(*args, **kwargs):
    return _FakeResponse({"design_firms": []})


def returns_two_firms(*args, **kwargs):
    return _FakeResponse({"design_firms": [{"id": "hisilicon"}, {"id": "cambricon"}]})


def test_unreachable_design_json_exits_rather_than_skipping(monkeypatch):
    monkeypatch.setattr(requests, "get", raise_connection_error)
    with pytest.raises(SystemExit) as exc:
        vd.fetch_design_firm_ids(offline=False)
    assert "design-firms.json" in str(exc.value)


def test_empty_design_json_exits_rather_than_passing_everything(monkeypatch):
    monkeypatch.setattr(requests, "get", returns_empty_list)
    with pytest.raises(SystemExit):
        vd.fetch_design_firm_ids(offline=False)


def test_offline_flag_returns_none_and_skips_check():
    assert vd.fetch_design_firm_ids(offline=True) is None


def test_fetch_returns_the_published_firm_ids(monkeypatch):
    monkeypatch.setattr(requests, "get", returns_two_firms)
    assert vd.fetch_design_firm_ids(offline=False) == {"hisilicon", "cambricon"}


# ---- internal references ----

def validate_internal_refs(data: dict) -> list[str]:
    """Run the internal reference checks over a loaded-datasets mapping; return errors."""
    _reset()
    vd.validate_internal_refs(data)
    return list(vd.errors)


def test_dead_internal_sku_reference_is_an_error():
    errs = validate_internal_refs({"accelerators": [{"id": "ascend-910c"}],
                                   "models": [{"id": "m", "trained_on": ["ghost-sku"]}]})
    assert any("ghost-sku" in e for e in errs)


def test_dead_developer_and_hub_references_are_errors():
    errs = validate_internal_refs({"labs": [{"id": "deepseek"}], "hubs": [{"id": "gansu"}],
                                   "models": [{"id": "m", "developer_id": "ghost-lab"}],
                                   "factories": [{"id": "f", "hub": "ghost-hub"}]})
    assert any("ghost-lab" in e for e in errs) and any("ghost-hub" in e for e in errs)


def test_dead_factory_sku_reference_is_an_error():
    errs = validate_internal_refs({"accelerators": [{"id": "ascend-910c"}],
                                   "factories": [{"id": "f",
                                                  "accelerators": [{"sku_id": "ghost-sku"}]}]})
    assert any("ghost-sku" in e for e in errs)


def test_live_references_resolve_cleanly():
    errs = validate_internal_refs({"accelerators": [{"id": "ascend-910c"}],
                                   "labs": [{"id": "deepseek"}], "hubs": [{"id": "gansu"}],
                                   "models": [{"id": "m", "developer_id": "deepseek",
                                               "trained_on": ["ascend-910c"]}],
                                   "factories": [{"id": "f", "hub": "gansu",
                                                  "accelerators": [{"sku_id": "ascend-910c"}]}]})
    assert errs == []


def test_references_into_a_dataset_that_does_not_exist_yet_are_skipped():
    """labs.yml, models.yml and energy.yml arrive in later work; a missing file is
    not a dead link, so only the datasets actually loaded are checked."""
    errs = validate_internal_refs({"factories": [{"id": "f", "hub": "gansu"}]})
    assert errs == []


@pytest.mark.parametrize("extra, expected", [
    ({}, None),
    ({"section_title": "Foundry History"}, None),
    ({"section_title": 7}, "section_title"),
    ({"section_title": " "}, "section_title"),
    ({"section_titel": "Foundry History"}, "section_titel"),
])
def test_export_control_status_keys_are_checked(extra, expected):
    _reset()
    vd.validate_accelerator_entry({"id": "x", "export_control_status": {
        "value": "v", "evidence_grade": "press", "claimant": "c", **extra}}, None)
    found = [e for e in vd.errors if "export_control_status" in e]
    assert (found == []) if expected is None else any(expected in e for e in found)


def test_scalar_export_control_status_rejected():
    """It carries a claim, so it carries a grade — a bare string carries none."""
    _reset()
    vd.validate_accelerator_entry({"id": "x", "maker_external": "Nvidia", "origin": "Foreign",
                                   "export_control_status": "banned"}, None)
    assert any("graded block" in e for e in vd.errors)


# ---- accelerators: sparsity-enabled vs dense FLOPS ----

def _specs_entry(specs: dict) -> dict:
    return {"id": "x", "maker_external": "Nvidia", "origin": "Foreign", "specs": specs}


def test_peak_flops_without_a_sparsity_flag_is_an_error():
    """1,513 TFLOPS with sparsity and 800 TFLOPS dense cannot share a field unmarked."""
    _reset()
    vd.validate_accelerator_entry(_specs_entry({"peak_flops_p": 1.513, "precision": "FP16",
                                                "evidence_grade": "operator"}), None)
    assert any("sparsity_enabled" in e for e in vd.errors)


def test_peak_flops_with_a_sparsity_flag_passes():
    _reset()
    vd.validate_accelerator_entry(_specs_entry({"peak_flops_p": 1.513, "precision": "FP16",
                                                "sparsity_enabled": True,
                                                "evidence_grade": "operator"}), None)
    assert not any("sparsity" in e for e in vd.errors)


def test_specs_without_any_flops_figure_needs_no_sparsity_flag():
    """Moore Threads publishes no FLOPS figure at all, so there is nothing to mark."""
    _reset()
    vd.validate_accelerator_entry(_specs_entry({"peak_flops_p": None, "precision": "unspecified",
                                                "memory_gb": 48,
                                                "evidence_grade": "operator"}), None)
    assert not any("sparsity" in e for e in vd.errors)


def test_every_shipped_flops_figure_declares_its_sparsity():
    """The rule has to hold across the dataset, not only on a constructed entry."""
    repo = Path(__file__).resolve().parents[1]
    for a in vd.load_dataset(str(repo / "data" / "accelerators.yml"), "accelerators"):
        specs = a.get("specs") or {}
        if specs.get("peak_flops_p") is not None:
            assert isinstance(specs.get("sparsity_enabled"), bool), a.get("id")


# ---- accelerators: the entry grade ----

def test_accelerator_entry_grade_is_weakest_key_fact():
    e = {"specs": {"value": 1, "evidence_grade": "operator"},
         "fabrication": {"value": 1, "evidence_grade": "filing"},
         "mass_production_date": {"value": "2024-01-01", "evidence_grade": "press"}}
    assert entry_grade(e, vd.ACCELERATOR_KEY_FACTS) == "press"


@pytest.mark.parametrize("empty", [{"value": None, "evidence_grade": "press", "note": "n"},
                                   {"evidence_grade": "press", "note": "n"}])
def test_a_block_that_states_no_value_does_not_count_towards_the_grade(empty):
    specs = {"peak_flops_p": 1, "evidence_grade": "operator"}
    e = {"specs": specs, "mass_production_date": empty}
    assert entry_grade(e, vd.ACCELERATOR_KEY_FACTS) == "operator"
    assert entry_grade({"mass_production_date": empty}, vd.ACCELERATOR_KEY_FACTS) is None


def test_accelerator_entry_grade_ignores_an_absent_fabrication_block():
    """Several entries name no foundry; an absent block must not be read as well
    evidenced, and must not drag the badge down either."""
    e = {"specs": {"value": 1, "evidence_grade": "operator"},
         "mass_production_date": {"value": None, "evidence_grade": "operator"}}
    assert entry_grade(e, vd.ACCELERATOR_KEY_FACTS) == "operator"
    _reset()
    vd.validate_accelerator_entry(dict(e, id="x", maker_external="Nvidia", origin="Foreign"), None)
    assert any("missing key fact 'fabrication'" in w for w in vd.warnings)


def test_seed_accelerator_entry_grades_are_known_values():
    repo = Path(__file__).resolve().parents[1]
    entries = vd.load_dataset(str(repo / "data" / "accelerators.yml"), "accelerators")
    grades = {a["id"]: entry_grade(a, vd.ACCELERATOR_KEY_FACTS) for a in entries}
    # A subset check, not an equality one. This test is named for what it asserts
    # below — that every entry's grade is a known value, and that the 950DT is graded
    # by its weakest key fact. The full id list was incidental scaffolding that failed
    # on every chip entered, which is a fact about the data rather than about grading.
    assert {"ascend-910", "ascend-910b", "ascend-910c", "ascend-950dt",
            "mtt-s4000",
            "siyuan-590", "kunlunxin-p800", "biren-br100", "biren-br104",
            "metax-c500", "metax-c600", "hanguang-800",
            "nvidia-h800", "nvidia-h20"} <= set(grades)
    assert all(g in vd.EVIDENCE_GRADES for g in grades.values())
    # The 950DT's specs are Huawei's own and its foundry is Epoch AI's. Its
    # mass_production_date states nothing and is skipped, so two key facts contribute
    # and the weaker of the two sets the badge. No part of an entry may be graded
    # upward because the rest is stronger.
    assert grades["ascend-950dt"] == "press"


# ---- the CLI ----

def test_a_mistyped_flag_is_rejected_rather_than_ignored():
    """--ofline must not quietly become a networked run that CI reads as an offline pass."""
    _reset()
    with pytest.raises(SystemExit) as exc:
        vd.main(["--ofline"])
    assert "--ofline" in str(exc.value)


# ---- the shipped accelerator dataset ----

def test_seed_accelerators_validate_clean():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    vd.validate_accelerators(str(repo / "data" / "accelerators.yml"),
                             vd.fetch_design_firm_ids(offline=True))
    assert vd.errors == []


def test_seed_factory_sku_links_resolve():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    loaded = {name: vd.load_dataset(str(repo / "data" / f"{name}.yml"), name)
              for name in ("factories", "accelerators")}
    vd.validate_internal_refs(loaded)
    assert vd.errors == []


# ---- a present but malformed file ----

@pytest.mark.parametrize("text", ["factory:\n  - id: a\n", "- id: a\n"])
def test_missing_top_level_key_is_an_error(tmp_path, text):
    path = tmp_path / "factories.yml"
    path.write_text(text, encoding="utf-8")
    _reset()
    assert vd.load_dataset(str(path), "factories") == []
    vd.load_dataset(str(path), "factories")          # main() reads each file twice
    assert len(vd.errors) == 1
    assert "top-level 'factories'" in vd.errors[0]


@pytest.mark.parametrize("text", ["", "# only a comment\n", "factories:\n", "factories: []\n"])
def test_empty_dataset_is_not_an_error(tmp_path, text):
    path = tmp_path / "factories.yml"
    path.write_text(text, encoding="utf-8")
    _reset()
    assert vd.load_dataset(str(path), "factories") == []
    assert vd.errors == []


# ---- claimant, investment basis and qualifiers ----

@pytest.mark.parametrize("grade", ["operator", "press"])
def test_operator_and_press_blocks_need_a_claimant(grade):
    errs = run_check({"status": {"value": "Operational", "evidence_grade": grade}})
    assert any("claimant" in e for e in errs)
    assert run_check({"status": {"value": "Operational", "evidence_grade": grade,
                                 "claimant": "新华社"}}) == []


def test_a_block_that_states_no_value_needs_no_claimant():
    assert run_check({"mass_production_date": {"value": None, "evidence_grade": "press"}}) == []


# ---- a block that states no value credits nobody with one ----
# A claimant was briefly added to accelerators/ascend-950dt's mass_production_date
# block, whose value is null, crediting TMTPOST with a date it had explicitly not
# given. The rule lives in check_evidence_grade, so it covers every dataset.

@pytest.mark.parametrize("field,block", [
    ("mass_production_date", {"value": None, "evidence_grade": "press",
                              "claimant": "TMTPOST", "note": "n"}),
    ("trained_on", {"value": None, "evidence_grade": "operator", "claimant": "Z.ai"}),
    ("params_total", {"value": None, "evidence_grade": "operator", "claimant": "Z.ai"}),
    ("status", {"value": None, "evidence_grade": "official", "claimant": "NDRC"}),
])
def test_a_claimant_beside_a_null_value_is_rejected(field, block):
    errs = run_check({field: block})
    assert any("credits nobody" in e for e in errs), errs


def test_a_null_value_may_keep_its_grade_and_note():
    """The grade grades the evidence on the question, which the note sets out."""
    assert run_check({"mass_production_date": {
        "value": None, "evidence_grade": "operator",
        "note": "MetaX's milestones page records no mass-production milestone."}}) == []


@pytest.mark.parametrize("field,block", [
    # The Siyuan 590 shape: every figure null, so the block states nothing, and the
    # `value` idiom never matches it
    ("specs", {"peak_flops_p": None, "memory_gb": None, "precision": "unspecified",
               "evidence_grade": "press", "claimant": "TrendForce", "note": "n"}),
    ("compute", {"claimed_flops_p": None, "carrying_capacity_flops_p": None,
                 "evidence_grade": "press", "claimant": "新华社"}),
    ("fabrication", {"foundry": None, "node": None, "evidence_grade": "press",
                     "claimant": "TechInsights"}),
])
def test_a_claimant_on_a_named_key_block_that_states_nothing_is_rejected(field, block):
    errs = run_check({field: block})
    assert any("credits nobody" in e for e in errs), errs


@pytest.mark.parametrize("field,block", [
    ("specs", {"peak_flops_p": None, "precision": "unspecified", "evidence_grade": "press",
               "note": "Cambricon publishes none."}),
    ("fabrication", {"foundry": None, "node": None, "evidence_grade": "operator"}),
])
def test_a_named_key_block_that_states_nothing_needs_no_claimant(field, block):
    """The enforced rule matches the documented one in both block shapes: what may
    not name a claimant is exactly what is not required to."""
    assert run_check({field: block}) == []


@pytest.mark.parametrize("block", [
    {"peak_flops_p": 0.8, "memory_gb": None, "evidence_grade": "press"},
    {"peak_flops_p": None, "memory_gb": 64, "evidence_grade": "press"},
])
def test_one_figure_present_still_requires_a_claimant(block):
    """A block with some figures present and some null is unaffected by the change."""
    errs = run_check({"specs": block})
    assert any("there is no claimant" in e for e in errs), errs
    assert run_check({"specs": {**block, "claimant": "Tom's Hardware"}}) == []


def test_a_block_with_no_value_key_may_name_a_claimant_for_its_other_facts():
    """compute states a carrying ceiling and no installed figure: the claimant is real."""
    assert run_check({"compute": {"claimed_flops_p": None, "carrying_capacity_flops_p": 60000,
                                  "evidence_grade": "press", "claimant": "中国能源报"}}) == []


def test_other_grades_need_no_claimant():
    assert run_check({"status": {"value": "Operational", "evidence_grade": "official"}}) == []


def seed_factory(factory_id: str) -> dict:
    data = vd.yaml.safe_load(open(Path(__file__).resolve().parents[1] / "data" / "factories.yml",
                                  encoding="utf-8"))
    return next(f for f in data["factories"] if f["id"] == factory_id)


def test_claimant_is_required_on_an_accelerator_link():
    entry = seed_factory("wuhan-aicc")
    entry["accelerators"][0] = {"sku_id": "ascend-910", "evidence_grade": "press"}
    assert any("claimant" in e for e in validate_one(entry))


# ---- investment scope: what a money figure covers ----

def test_a_money_figure_without_a_scope_is_rejected():
    entry = seed_factory("yangquan-baidu-aicc")
    del entry["investment"]["scope"]
    assert any("no scope" in e for e in validate_one(entry)), validate_one(entry)


def test_misspelt_investment_scope_is_an_error():
    entry = seed_factory("yangquan-baidu-aicc")
    entry["investment"]["scope"] = "buidling"
    assert any("investment.scope" in e for e in validate_one(entry))


def test_an_entry_with_no_investment_block_needs_no_scope():
    entry = seed_factory("qingyang-cmcc-dc")
    assert not any("scope" in e for e in validate_one(entry))


# ---- carrying capacity: a ceiling, graded like any other figure ----

def test_a_negative_carrying_capacity_is_rejected():
    entry = seed_factory("qingyang-ceec-park")
    entry["compute"]["carrying_capacity_flops_p"] = -5
    assert any("carrying_capacity_flops_p" in e for e in validate_one(entry))


def test_a_carrying_qualifier_without_its_figure_is_rejected():
    entry = seed_factory("qingyang-ceec-park")
    del entry["compute"]["carrying_capacity_flops_p"]
    errs = validate_one(entry)
    assert any("carrying_capacity_qualifier is set" in e for e in errs), errs


def test_a_mistyped_carrying_capacity_key_is_rejected():
    errs = run_check({"compute": {"carrying_capacity_flops": 1, "evidence_grade": "official"}})
    assert any("unknown key" in e for e in errs), errs


def test_misspelt_investment_basis_is_an_error():
    entry = seed_factory("yangquan-baidu-aicc")
    entry["investment"]["basis"] = "commited"
    assert any("investment.basis" in e for e in validate_one(entry))


@pytest.mark.parametrize("block,field", [("compute", "qualifier"), ("power", "pue_qualifier")])
def test_unknown_qualifier_is_an_error(block, field):
    entry = seed_factory("yangquan-baidu-aicc")
    entry[block][field] = "roughly-ish"
    assert any(f"{block}.{field}" in e for e in validate_one(entry))


@pytest.mark.parametrize("block,field,figure", [("compute", "qualifier", "claimed_flops_p"),
                                                ("power", "pue_qualifier", "pue")])
def test_qualifier_without_its_figure_is_an_error(block, field, figure):
    entry = seed_factory("yangquan-baidu-aicc")
    entry[block][field] = "about"
    entry[block][figure] = None
    assert any(f"{block}.{field}" in e for e in validate_one(entry))


def _accelerator_errors(entry: dict) -> list[str]:
    """Validate one accelerator entry offline; return the errors."""
    _reset()
    vd.validate_accelerator_entry(entry, None)
    return list(vd.errors)


def _bare_accelerator(**extra) -> dict:
    base = {"id": "x", "name_en": "X", "maker_external": "Nvidia", "origin": "Foreign",
            "maker_name_en": "Nvidia", "workload": "Both",
            "sources": [{"url": "https://example.org", "title": "T", "date": "2026-01-01"}]}
    base.update(extra)
    return base


def test_a_memory_capacity_takes_a_qualifier_the_way_peak_compute_does():
    """Where a maker lists more than one capacity for one part, the larger printed
    bare overstates every card that is not the top configuration."""
    specs = {"memory_gb": 144, "memory_qualifier": "up to", "evidence_grade": "operator",
             "claimant": "Huawei"}
    assert _accelerator_errors(_bare_accelerator(specs=specs)) == []
    bad = dict(specs, memory_qualifier="roughly-ish")
    assert any("specs.memory_qualifier" in e for e in _accelerator_errors(
        _bare_accelerator(specs=bad)))
    orphan = {"memory_gb": None, "memory_qualifier": "up to",
              "evidence_grade": "operator", "claimant": "Huawei"}
    assert any("specs.memory_qualifier" in e for e in _accelerator_errors(
        _bare_accelerator(specs=orphan)))


def test_as_announced_must_be_a_boolean():
    """It puts ", as announced" in every specs cell. A renderer reading isTRUE()
    would silently drop the hedge if a string were allowed through."""
    specs = {"memory_gb": 144, "as_announced": True, "evidence_grade": "operator",
             "claimant": "Huawei"}
    assert _accelerator_errors(_bare_accelerator(specs=specs)) == []
    assert any("as_announced" in e for e in _accelerator_errors(
        _bare_accelerator(specs=dict(specs, as_announced="yes"))))


def _model_errors(entry: dict) -> list[str]:
    _reset()
    vd.validate_model_entry(entry)
    return list(vd.errors)


def test_unresolved_origins_names_an_origin_and_needs_a_note():
    """The chart shades a release by the origins its disclosure names, not by the ids
    that happen to resolve, so this field is what keeps a half-resolving disclosure
    from being repainted as a single-origin one."""
    block = {"value": ["ascend-950dt"], "unresolved_origins": ["Foreign"],
             "evidence_grade": "operator", "claimant": "DeepSeek",
             "note": "NVIDIA was named without a SKU."}
    entry = {"id": "m", "name_en": "M", "developer_id": "d", "trained_on": block,
             "sources": [{"url": "https://example.org", "title": "T", "date": "2026-01-01"}]}
    assert _model_errors(entry) == []
    assert any("unresolved_origins" in e for e in _model_errors(
        dict(entry, trained_on=dict(block, unresolved_origins=["Overseas"]))))
    assert any("unresolved_origins" in e for e in _model_errors(
        dict(entry, trained_on=dict(block, unresolved_origins=[]))))
    no_note = {k: v for k, v in block.items() if k != "note"}
    assert any("no note" in e for e in _model_errors(dict(entry, trained_on=no_note)))


def test_an_origin_a_resolved_id_already_carries_is_not_also_unresolved():
    """Saying a resolved origin is unresolved tells the chart the register lacks a
    part it carries."""
    accelerators = [{"id": "ascend-950dt", "origin": "Domestic"}]
    model = {"id": "m", "developer_id": "d",
             "trained_on": {"value": ["ascend-950dt"], "unresolved_origins": ["Domestic"],
                            "evidence_grade": "operator", "claimant": "DeepSeek",
                            "note": "n"}}
    _reset()
    vd.validate_internal_refs({"accelerators": accelerators, "models": [model]})
    assert any("already resolves to" in e for e in vd.errors)
    _reset()
    model["trained_on"]["unresolved_origins"] = ["Foreign"]
    vd.validate_internal_refs({"accelerators": accelerators, "models": [model]})
    assert vd.errors == []


def test_a_nested_value_where_a_scalar_belongs_is_reported_not_raised():
    """A validator that dies on malformed input reports nothing about the rest of the
    file. check_enum hashes its operand against a set, so a list or mapping used to
    raise TypeError and take the whole run down with it."""
    _reset()
    vd.check_enum("test", "f", ["Foreign"], vd.ACCELERATOR_ORIGIN)
    vd.check_enum("test", "g", {"origin": "Foreign"}, vd.ACCELERATOR_ORIGIN)
    assert len(vd.errors) == 2
    assert all("must be a single value" in e for e in vd.errors)
    # And through the real path a model entry takes
    block = {"value": [], "unresolved_origins": [["Foreign"]],
             "evidence_grade": "operator", "claimant": "D", "note": "n"}
    errors = _model_errors({"id": "m", "name_en": "M", "developer_id": "d",
                            "trained_on": block,
                            "sources": [{"url": "https://example.org", "title": "T",
                                         "date": "2026-01-01"}]})
    assert any("must be a single value" in e for e in errors)


def test_an_epoch_publication_source_names_its_author():
    """Epoch cites a report by its author and the dataset as a work of the
    organisation. Attribution is CC BY's one condition, so a missing author is an
    error here rather than a surprise at export time."""
    entry = {"id": "x", "name_en": "X", "maker_external": "Nvidia", "origin": "Foreign",
             "maker_name_en": "Nvidia", "workload": "Both",
             "sources": [{"url": "https://epoch.ai/publications/huaweis-roadmap-to-2031",
                          "title": "Will Huawei catch up to Nvidia by 2030?",
                          "date": "2026-09-04"}]}
    assert any("names no author" in e for e in _accelerator_errors(entry))
    entry["sources"][0]["author"] = "Venkat Somala"
    assert _accelerator_errors(entry) == []
    entry["sources"][0]["author"] = "  "
    assert any("author is present but empty" in e for e in _accelerator_errors(entry))


def test_attributed_export_control_values_hold_no_tracker_prose():
    """A value printed as "<claimant> reported: ..." cannot speak for this tracker."""
    data = vd.yaml.safe_load(open(Path(__file__).resolve().parents[1] / "data" / "accelerators.yml",
                                  encoding="utf-8"))
    for a in data["accelerators"]:
        control = a.get("export_control_status") or {}
        if control.get("claimant"):
            text = control["value"].lower()
            for phrase in ("this entry", "this dataset", "this tracker", "listed here", "neither source"):
                assert phrase not in text, f"{a['id']}: '{phrase}'"


# ---- labs.yml and models.yml ----

def validate_models_data(entries: list[dict]) -> list[str]:
    """Validate a list of model entries as given; return the errors."""
    _reset()
    for m in entries:
        vd.validate_model_entry(m)
    return list(vd.errors)


def validate_labs_data(entries: list[dict]) -> list[str]:
    """Validate a list of lab entries as given; return the errors."""
    _reset()
    for lab in entries:
        vd.validate_lab_entry(lab)
    return list(vd.errors)


def test_benchmark_claims_require_a_claimant():
    errs = validate_models_data([{"id": "m", "benchmark_claims": [{"benchmark": "MMLU", "score": 88.1}]}])
    assert any("claimant" in e for e in errs)


def test_model_released_in_the_future_rejected():
    errs = validate_models_data([{"id": "m", "release_date": "2099-01-01"}])
    assert any("future" in e for e in errs)


# ---- unknown keys in graded blocks, across every dataset ----
# Three times a new schema field reached the renderer without the validator
# knowing it (claimant, investment.basis, export_control_status.section_title).
# A typo in any of them would have failed silently or crashed the render.

@pytest.mark.parametrize("field,block", [
    ("compute", {"claimed_flops_p": 1, "evidence_grade": "official", "clamant": "NDRC"}),
    ("investment", {"total_rmb_100m": 1, "evidence_grade": "official", "bassis": "spent"}),
    ("specs", {"peak_flops_p": 1, "evidence_grade": "official", "memroy_gb": 80}),
    ("trained_on", {"value": ["x"], "evidence_grade": "official", "clamant": "DeepSeek"}),
    ("valuation", {"usd_million": 1, "evidence_grade": "official", "as_off": "2026-01-01"}),
])
def test_a_mistyped_key_in_a_graded_block_is_rejected(field, block):
    errs = run_check({field: block})
    assert any("unknown key" in e for e in errs), errs


def test_every_graded_block_field_has_a_declared_key_list():
    """A graded block whose keys nobody declared cannot be checked, so it is an error."""
    errs = run_check({"newly_invented_block": {"value": 1, "evidence_grade": "official"}})
    assert any("no declared key list" in e for e in errs), errs


def test_legitimate_optional_keys_still_pass():
    assert run_check({"power": {"capacity_mw": 50, "pue": 1.2, "pue_qualifier": "as low as",
                                "evidence_grade": "press", "claimant": "Caixin",
                                "note": "n"}}) == []


# ---- references between datasets, now that trained_on is a graded block ----

def refs_for(data: dict) -> list[str]:
    _reset()
    vd.validate_internal_refs(data)
    return list(vd.errors)


@pytest.mark.parametrize("trained_on", [
    ["nvidia-h800"],                                             # bare list
    {"value": ["nvidia-h800"], "evidence_grade": "operator", "claimant": "DeepSeek"},
])
def test_trained_on_resolves_in_either_form(trained_on):
    data = {"accelerators": [{"id": "nvidia-h800"}], "labs": [{"id": "deepseek"}],
            "models": [{"id": "m", "developer_id": "deepseek", "trained_on": trained_on}]}
    assert refs_for(data) == []


def test_a_dangling_sku_in_a_graded_trained_on_block_is_caught():
    """The block's `value` holds the ids; reading the block itself reported its keys."""
    data = {"accelerators": [{"id": "nvidia-h800"}],
            "models": [{"id": "m", "trained_on": {"value": ["ascend-910z"],
                                                  "evidence_grade": "operator",
                                                  "claimant": "X"}}]}
    errs = refs_for(data)
    assert errs == ["models/m: trained_on 'ascend-910z' is not an id in accelerators.yml"]


def test_a_null_valued_trained_on_block_resolves_nothing_and_errors_on_nothing():
    data = {"accelerators": [{"id": "nvidia-h800"}],
            "models": [{"id": "m", "trained_on": {"value": None, "evidence_grade": "press",
                                                  "claimant": "Global Times"}}]}
    assert refs_for(data) == []


def test_lab_compute_disclosed_links_resolve_both_ways():
    data = {"accelerators": [{"id": "ascend-910c"}], "factories": [{"id": "wuhan-aicc"}],
            "labs": [{"id": "good", "compute_disclosed": {"accelerators": ["ascend-910c"],
                                                          "factories": ["wuhan-aicc"]}},
                     {"id": "bad", "compute_disclosed": {"accelerators": ["ascend-910z"],
                                                         "factories": ["atlantis-aicc"]}}]}
    errs = refs_for(data)
    assert any("labs/bad: compute_disclosed.accelerators 'ascend-910z'" in e for e in errs)
    assert any("labs/bad: compute_disclosed.factories 'atlantis-aicc'" in e for e in errs)
    assert not any("labs/good" in e for e in errs)


def test_the_shipped_lab_and_model_links_resolve():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    loaded = {name: vd.load_dataset(str(repo / "data" / f"{name}.yml"), name)
              for name in ("factories", "accelerators", "labs", "models")}
    assert vd.validate_internal_refs(loaded) > 0
    assert vd.errors == []


# ---- ungraded blocks the renderers read ----

@pytest.mark.parametrize("entry,fragment", [
    ({"id": "m", "distribution": {"channels": ["Hugging Face"], "download": 10}},
     "distribution has an unknown key 'download'"),
    ({"id": "m", "distribution": {"downloads": -1, "as_of": "2026-01-01"}},
     "distribution.downloads"),
    ({"id": "m", "distribution": {"downloads": 10}},
     "distribution.as_of is empty"),
])
def test_a_mistyped_or_undated_distribution_field_is_rejected(entry, fragment):
    assert any(fragment in e for e in validate_models_data([entry]))


@pytest.mark.parametrize("entry,fragment", [
    ({"id": "l", "location": {"citty": "Beijing"}}, "location has an unknown key 'citty'"),
    ({"id": "l", "founded": "not-a-date"}, "founded"),
])
def test_a_mistyped_lab_location_key_or_founded_date_is_rejected(entry, fragment):
    assert any(fragment in e for e in validate_labs_data([entry]))


# ---- the shipped lab and model datasets ----

def test_seed_labs_and_models_validate_clean():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    vd.validate_labs(str(repo / "data" / "labs.yml"))
    vd.validate_models(str(repo / "data" / "models.yml"))
    assert vd.errors == []


def test_every_shipped_benchmark_score_is_a_claim_with_a_claimant():
    repo = Path(__file__).resolve().parents[1]
    claims = [c for m in vd.load_dataset(str(repo / "data" / "models.yml"), "models")
              for c in (m.get("benchmark_claims") or [])]
    assert claims
    for c in claims:
        assert c["evidence_grade"] in vd.CLAIMANT_GRADES, c["benchmark"]
        assert str(c.get("claimant") or "").strip(), c["benchmark"]


@pytest.mark.parametrize("value", ["Hugging Face", ["Hugging Face"]])
def test_a_distribution_that_is_not_a_mapping_reports_rather_than_crashes(value):
    errs = validate_models_data([{"id": "m", "distribution": value}])
    assert any("must be a mapping" in e for e in errs)


# ---- energy.yml, applications.yml and policy.yml ----

# The domain vocabulary lives in data/applications.yml and is loaded into the
# module global by validate_applications(). A test that calls the entry validator
# directly has to supply it, or every sector reads as unknown.
TEST_SECTORS = {"Healthcare", "Mining and heavy industry", "Finance",
                "Robotics and embodied AI"}


def validate_applications_data(entries: list[dict],
                               sectors: set | None = None) -> list[str]:
    """Validate a list of application entries as given; return the errors."""
    _reset()
    vd.APPLICATION_SECTOR = TEST_SECTORS if sectors is None else sectors
    for a in entries:
        vd.validate_application_entry(a)
    return list(vd.errors)


def validate_hub_data(entries: list[dict]) -> list[str]:
    """Validate a list of energy entries as given; return the errors."""
    _reset()
    for e in entries:
        vd.validate_hub_entry(e)
    return list(vd.errors)


def validate_policy_data(entries: list[dict]) -> list[str]:
    """Validate a list of policy entries as given; return the errors."""
    _reset()
    for p in entries:
        vd.validate_policy_entry(p)
    return list(vd.errors)


def test_application_claim_must_carry_a_claimant_and_grade():
    errs = validate_applications_data([{"id": "a", "claimed_effect": {"text": "90% accuracy"}}])
    assert any("claimant" in e or "evidence_grade" in e for e in errs)


def test_application_sector_must_be_a_known_value():
    errs = validate_applications_data([{"id": "a", "sector": "Vibes"}])
    assert any("sector" in e for e in errs)


def test_application_effect_dated_in_the_future_is_rejected():
    errs = validate_applications_data([{"id": "a", "claimed_effect": {
        "value": "x", "evidence_grade": "press", "claimant": "Caixin", "as_of": "2099-01-01"}}])
    assert any("as_of" in e for e in errs)


def test_an_application_with_no_effect_recorded_warns_rather_than_errors():
    _reset()
    vd.APPLICATION_SECTOR = TEST_SECTORS
    vd.validate_application_entry({"id": "a", "sector": "Mining and heavy industry",
                                   "name_en": "x",
                                   "sources": [{"url": "https://e.x/a", "title": "t"}]})
    assert vd.errors == []
    assert any("claimed_effect" in w for w in vd.warnings)


def test_sectors_block_is_required_and_its_names_must_be_unique():
    # The block is the vocabulary both this validator and applications.qmd read.
    _reset()
    assert vd.validate_sectors(None) == set()
    assert any("sectors" in e for e in vd.errors)

    _reset()
    assert vd.validate_sectors([{"name_en": "Finance"}, {"name_en": "Finance"}])
    assert any("listed twice" in e for e in vd.errors)

    _reset()
    assert vd.validate_sectors([{"name_zh": "金融"}]) == set()
    assert any("no name_en" in e for e in vd.errors)

    _reset()
    got = vd.validate_sectors([{"name_en": "Finance"}, {"name_en": "Healthcare"}])
    assert got == {"Finance", "Healthcare"}
    assert vd.errors == []


def test_a_missing_sectors_block_reports_once_not_once_per_entry():
    # With no vocabulary every entry would otherwise fail with "not one of: ",
    # burying the single error that actually says what is wrong.
    errs = validate_applications_data(
        [{"id": "a", "sector": "Finance"}, {"id": "b", "sector": "Healthcare"}],
        sectors=set())
    assert not any("not one of" in e for e in errs)


def test_the_shipped_vocabulary_covers_every_sector_in_use():
    # The rename from "Mining" to "Mining and heavy industry" had to reach the
    # entry that used it; this catches the next rename that does not.
    import yaml
    with open("data/applications.yml", encoding="utf-8") as fh:
        doc = yaml.safe_load(fh)
    allowed = {s["name_en"] for s in doc["sectors"]}
    used = {a["sector"] for a in doc["applications"] if a.get("sector")}
    assert used <= allowed, sorted(used - allowed)
    assert "Robotics and embodied AI" in allowed


def test_hub_cluster_keys_are_checked():
    errs = validate_hub_data([{"id": "h", "clusters": [{"name_en": "C", "stating_area_en": "x"}]}])
    assert any("unknown key 'stating_area_en'" in e for e in errs), errs


def test_hub_blocks_carry_grades():
    errs = validate_hub_data([{"id": "h", "role": {"value": "takes eastern demand"}}])
    assert any("role.evidence_grade" in e for e in errs), errs


def test_hub_pue_target_outside_the_plausible_range_is_rejected():
    errs = validate_hub_data([{"id": "h", "targets": {"pue_max": 4.0,
                                                         "evidence_grade": "official"}}])
    assert any("pue_max" in e for e in errs), errs


def test_hub_entry_needs_at_least_one_province():
    errs = validate_hub_data([{"id": "h", "name_en": "Hub",
                                  "sources": [{"url": "https://e.x/a", "title": "t"}]}])
    assert any("provinces" in e for e in errs), errs


def test_policy_layer_must_be_one_of_the_five():
    errs = validate_policy_data([{"id": "p", "layers": ["energy", "vibes"]}])
    assert any("layers" in e for e in errs), errs


def test_policy_entry_needs_an_instrument_number_and_a_layer():
    errs = validate_policy_data([{"id": "p", "name_en": "Plan",
                                  "sources": [{"url": "https://e.x/a", "title": "t"}]}])
    assert any("instrument" in e for e in errs), errs
    assert any("layers" in e for e in errs), errs


def test_the_miit_register_total_is_a_counted_official_figure():
    _reset()
    vd.validate_miit_register({"id": "r", "designated_total": {"value": -3,
                                                               "evidence_grade": "official"}})
    assert any("designated_total" in e for e in vd.errors), vd.errors


def test_a_register_direction_with_no_name_is_an_error():
    _reset()
    vd.validate_miit_register({"id": "r", "directions": [{"count": None}]})
    assert any("directions[0]" in e for e in vd.errors), vd.errors


def test_factory_hub_must_resolve_to_a_hub_entry():
    data = {"hubs": [{"id": "gansu-hub"}],
            "factories": [{"id": "f", "hub": "gansu-hub"},
                          {"id": "g", "hub": "mars-hub"}]}
    errs = refs_for(data)
    assert len(errs) == 1 and "mars-hub" in errs[0], errs


def test_seed_energy_applications_and_policy_validate_clean():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    vd.validate_energy(str(repo / "data" / "energy.yml"))
    vd.validate_hubs(str(repo / "data" / "hubs.yml"))
    vd.validate_applications(str(repo / "data" / "applications.yml"))
    vd.validate_policy(str(repo / "data" / "policy.yml"))
    assert vd.errors == []


def test_every_shipped_factory_hub_resolves():
    _reset()
    repo = Path(__file__).resolve().parents[1]
    data = {name: vd.load_dataset(str(repo / "data" / f"{name}.yml"), name)
            for name in ("factories", "hubs")}
    assert any(f.get("hub") for f in data["factories"])
    vd.validate_internal_refs(data)
    assert vd.errors == []


def test_register_direction_keys_are_checked():
    _reset()
    vd.validate_miit_register({"id": "r", "directions": [{"name_en": "Base", "cuont": 3}]})
    assert any("unknown key 'cuont'" in e for e in vd.errors), vd.errors


def test_a_direction_that_states_no_count_attributes_nothing():
    """The no-claimant-without-a-value rule, applied to the register's headings.

    A heading with a null count had nothing established under it, so grading that
    absence would say the tracker derived a figure it did not derive.
    """
    _reset()
    vd.validate_miit_register({"id": "r", "directions": [
        {"name_en": "Technology base", "count": None, "evidence_grade": "inferred",
         "inference_note": "counted the rows"}]})
    assert any("states no count but carries an evidence_grade" in e
               for e in vd.errors), vd.errors


def test_a_counted_direction_must_carry_a_grade_and_its_derivation():
    """A count under a heading is a claim. Where the notice publishes only a total, the
    per-heading count is the tracker's arithmetic and has to say so."""
    _reset()
    vd.validate_miit_register({"id": "r", "directions": [
        {"name_en": "Technology base", "count": 43}]})
    assert any("directions[0].evidence_grade" in e for e in vd.errors), vd.errors

    _reset()
    vd.validate_miit_register({"id": "r", "directions": [
        {"name_en": "Technology base", "count": 43, "evidence_grade": "inferred"}]})
    assert any("inference_note" in e for e in vd.errors), vd.errors


def test_direction_counts_must_account_for_the_published_total():
    """The guard that caught a real miscount: counting a page-break continuation row in
    the attachment as a case gives 145 under 行业赋能方向 and 286 cases in all, one above
    the 285 the ministry states."""
    def directions(industry_enablement):
        return [{"name_en": n, "count": c, "evidence_grade": "inferred",
                 "inference_note": "counted from the attachment's rows"}
                for n, c in (("Technology base", 43),
                             ("Industry enablement", industry_enablement),
                             ("Product applications", 85),
                             ("Support and assurance", 3),
                             ("Special topics", 10))]

    _reset()
    vd.validate_miit_register({"id": "r", "designated_total":
                               {"value": 285, "evidence_grade": "official"},
                               "directions": directions(145)})
    assert any("sum to 286 but designated_total states 285" in e
               for e in vd.errors), vd.errors

    _reset()
    vd.validate_miit_register({"id": "r", "designated_total":
                               {"value": 285, "evidence_grade": "official"},
                               "directions": directions(144)})
    assert not any("must account for the total" in e for e in vd.errors), vd.errors


def test_a_partly_counted_register_is_not_checked_against_the_total():
    """With one heading still uncounted the remainder is unknown, so the sum says
    nothing and the guard must not fire on it."""
    _reset()
    vd.validate_miit_register({"id": "r", "designated_total":
                               {"value": 285, "evidence_grade": "official"},
                               "directions": [
        {"name_en": "Technology base", "count": 43, "evidence_grade": "inferred",
         "inference_note": "counted"},
        {"name_en": "Special topics", "count": None}]})
    assert not any("must account for the total" in e for e in vd.errors), vd.errors


def test_an_effect_with_a_blank_checkable_by_is_an_error():
    errs = validate_applications_data([{"id": "a", "name_en": "A",
                                        "deployed_by_en": "X", "claimed_effect": {
        "value": "Saved money", "evidence_grade": "filing", "checkable_by": "   "}}])
    assert any("checkable_by" in e for e in errs), errs


def test_an_effect_with_no_checkable_by_warns():
    """An effect with no stated way to check it reads as a measurement, which on this
    layer it almost never is."""
    _reset()
    validate_applications_data([{"id": "a", "name_en": "A", "deployed_by_en": "X",
                                 "claimed_effect": {"value": "Cut costs by 30 per cent",
                                                    "evidence_grade": "filing"}}])
    assert any("checkable_by" in w for w in vd.warnings), vd.warnings


def test_an_applications_file_with_no_register_is_not_an_error(tmp_path):
    """The page generator treats the register as optional, so the validator must too."""
    path = tmp_path / "applications.yml"
    path.write_text("applications:\n  - id: a\n", encoding="utf-8")
    _reset()
    vd.validate_applications(str(path))
    assert not any("miit_register" in e for e in vd.errors), vd.errors


# ---- models: hf_repo, the Hugging Face join key for scripts/fetch_model_stats.py ----

@pytest.mark.parametrize("repo,ok", [
    (None, True), ("deepseek-ai/DeepSeek-V3", True),
    ("https://huggingface.co/deepseek-ai/DeepSeek-V3", False), ("DeepSeek-V3", False), ("", False),
])
def test_hf_repo_must_be_owner_slash_name_or_null(repo, ok):
    _reset()
    vd.validate_model_entry({"id": "m", "hf_repo": repo})
    assert any("hf_repo" in e for e in vd.errors) is not ok


# ---- Map points: what a pin is, and that no two pins stack ----

def test_location_precision_must_be_declared_and_explained():
    _reset()
    vd.check_location_precision("factories/x", {"lat": 35.0, "lon": 107.0})
    assert any("location.precision is missing" in e for e in vd.errors)
    assert any("location.precision_note is missing" in e for e in vd.errors)


def test_location_precision_rejects_a_value_outside_the_enum():
    _reset()
    vd.check_location_precision(
        "factories/x", {"precision": "approximate", "precision_note": "from the source"}
    )
    assert any("location.precision" in e for e in vd.errors)


def test_location_precision_accepts_a_declared_point_with_a_note():
    _reset()
    vd.check_location_precision(
        "factories/x", {"precision": "city", "precision_note": "No source gives an address."}
    )
    assert vd.errors == []


def test_a_blank_precision_note_is_not_a_note():
    _reset()
    vd.check_location_precision("factories/x", {"precision": "city", "precision_note": "   "})
    assert any("location.precision_note is missing" in e for e in vd.errors)


def test_two_entries_may_not_share_a_coordinate():
    _reset()
    vd.check_distinct_coords(
        [
            {"id": "a", "location": {"lat": 35.7092, "lon": 107.6383}},
            {"id": "b", "location": {"lat": 35.7092, "lon": 107.6383}},
        ],
        "factories",
    )
    assert len(vd.errors) == 1
    assert "sits 0.00 m from 'a'" in vd.errors[0]
    assert "unclickable" in vd.errors[0]


def test_distinct_coordinates_pass_and_missing_ones_are_left_to_check_coords():
    _reset()
    vd.check_distinct_coords(
        [
            {"id": "a", "location": {"lat": 35.7092, "lon": 107.6383}},
            {"id": "b", "location": {"lat": 35.7228, "lon": 107.6954}},
            {"id": "c", "location": {}},
            {"id": "d", "location": {}},
        ],
        "factories",
    )
    assert vd.errors == []


def test_the_shipped_factories_file_has_no_two_pins_on_one_point():
    _reset()
    entries = vd.load_dataset("data/factories.yml", "factories")
    vd.check_distinct_coords(entries, "factories")
    assert vd.errors == []
    # A lower bound: this test is named for the no-two-pins-on-one-point property
    # below, not for how many sites the file happens to carry.
    assert len(entries) >= 14


# ---- energy.yml: the cluster, not the hub, is the point on the map ----
#
# The four location guards were wired into factories.yml and labs.yml only. They are
# wired into energy.yml's clusters now, and each test below is the CLI behaviour
# proved by hand on a tampered copy of the shipped file before it was written here.

def _cluster(**location) -> dict:
    """One hub carrying one cluster with the given location keys."""
    return {"id": "h", "name_en": "Hub", "provinces": ["Gansu"],
            "clusters": [{"name_en": "C", "location": location or None}],
            "sources": [{"url": "https://e.x/a", "title": "t"}]}


def test_a_cluster_coordinate_must_be_numeric_and_inside_the_mainland():
    errs = validate_hub_data([_cluster(lon=115.64, precision="partial",
                                          precision_note="n")])
    assert any("lat/lon missing or not numeric" in e for e in errs), errs
    errs = validate_hub_data([_cluster(lat=2.48, lon=113.81, precision="city",
                                          precision_note="n")])
    assert any("outside mainland China" in e for e in errs), errs


def test_a_cluster_coordinate_inside_india_is_rejected():
    errs = validate_hub_data([_cluster(lat=27.5, lon=92.0, precision="district",
                                          precision_note="n")])
    assert any("India's official boundary" in e for e in errs), errs


def test_a_cluster_point_must_say_what_it_is_and_where_it_came_from():
    errs = validate_hub_data([_cluster(lat=35.66, lon=107.67)])
    assert any("location.precision is missing" in e for e in errs), errs
    assert any("location.precision_note is missing" in e for e in errs), errs
    errs = validate_hub_data([_cluster(lat=35.66, lon=107.67, precision="county",
                                          precision_note="n")])
    assert any("'county' not one of" in e for e in errs), errs


def test_partial_is_in_the_shared_precision_enum():
    # A starting area spanning three counties is none of city, district, street or
    # facility: the dot is one of several places the letter names, and the enum has
    # to be able to say so rather than have an entry pick the nearest wrong term.
    assert "partial" in vd.LOCATION_PRECISION
    errs = validate_hub_data([_cluster(lat=40.3446260, lon=115.6400780,
                                          precision="partial", precision_note="n")])
    assert errs == []


def test_a_cluster_with_no_location_is_allowed_and_goes_unmapped():
    hub = {"id": "h", "name_en": "Hub", "provinces": ["Gansu"],
           "clusters": [{"name_en": "C", "starting_area_en": "somewhere"}],
           "sources": [{"url": "https://e.x/a", "title": "t"}]}
    errs = validate_hub_data([hub])
    assert errs == []


def test_an_undeclared_key_in_a_cluster_location_is_rejected():
    errs = validate_hub_data([_cluster(lat=35.66, lon=107.67, precision="city",
                                          precision_note="n", nudge=0.01)])
    assert any("unknown key 'nudge'" in e for e in errs), errs


def test_two_clusters_of_different_hubs_may_not_share_a_point():
    _reset()
    vd.check_distinct_points(
        [("a-hub:North", {"lat": 31.3718147, "lon": 118.3860456}),
         ("b-hub:South", {"lat": 31.3718147, "lon": 118.3860456})],
        "hubs",
    )
    assert len(vd.errors) == 1
    assert "sits 0.00 m from 'a-hub:North'" in vd.errors[0]
    assert "unclickable" in vd.errors[0]


def test_the_shipped_hubs_file_puts_every_cluster_on_its_own_point():
    _reset()
    entries = vd.load_dataset("data/hubs.yml", "hubs")
    clusters = [c for e in entries for c in e["clusters"]]
    vd.check_distinct_points(
        [(f"{e['id']}:{c['name_en']}", c.get("location"))
         for e in entries for c in e["clusters"]], "hubs")
    assert vd.errors == []
    assert len(entries) == 8
    assert len(clusters) == 10
    assert all(c.get("location") for c in clusters)


def test_no_hub_entry_carries_a_coordinate_of_its_own():
    # A hub node is a designation over whole provinces. One dot for it would place
    # an instrument on a point no instrument names, so the hub has no location and
    # the map is drawn from its clusters.
    entries = vd.load_dataset("data/hubs.yml", "hubs")
    assert all(e.get("location") is None for e in entries)


# ---- points shared across layers ----
#
# Each layer validates its own file and no guard spanned them. On the landing map,
# which draws all three on one canvas, a point used by two files hides one pin as
# surely as two points inside one file do.

def _two_layers(factory_point=None, lab_point=None):
    """The smallest shape cross_layer_points reads: one entry per mapped layer.

    There were three until January 2027. The hub clusters left the landing map with
    the energy layer's rebuild: a cluster is a zone containing data centres, so its
    point lands on the factories inside it, which is the collision this whole
    section was written for.
    """
    return {
        "factories": [{"id": "f", "location": factory_point}],
        "labs": [{"id": "l", "location": lab_point}],
    }


def test_cross_layer_points_reads_entry_locations():
    data = _two_layers({"lat": 1.0, "lon": 2.0}, {"lat": 3.0, "lon": 4.0})
    assert vd.cross_layer_points(data) == [
        ("factories", "f", 1.0, 2.0),
        ("labs", "l", 3.0, 4.0),
    ]


def test_an_energy_entry_never_reaches_the_landing_map():
    # Generation is dispersed and carries no coordinate, so an energy entry cannot
    # become a pin even if one were added to the file by mistake.
    data = {"factories": [{"id": "f", "location": {"lat": 1.0, "lon": 2.0}}],
            "energy": [{"id": "e", "location": {"lat": 5.0, "lon": 6.0}}]}
    assert vd.cross_layer_points(data) == [("factories", "f", 1.0, 2.0)]


def test_a_point_with_no_coordinate_is_not_a_landing_map_pin():
    # A lab may have no coordinate yet; it is counted, never drawn
    data = _two_layers({"lat": 1.0, "lon": 2.0}, {})
    assert vd.cross_layer_points(data) == [("factories", "f", 1.0, 2.0)]


def test_a_cross_layer_collision_warns():
    _reset()
    shared = {"lat": 26.3744, "lon": 106.1271}
    n = vd.check_cross_layer_points(_two_layers(shared, shared))
    assert n == 2
    assert vd.errors == []
    assert len(vd.warnings) == 1
    assert "sits 0.00 m from 'factories/f' in another layer" in vd.warnings[0]
    assert "separately clickable" in vd.warnings[0]
    assert "never nudge" in vd.warnings[0]


def test_a_collision_inside_one_layer_is_left_to_that_layer_as_an_error():
    # check_distinct_coords already errors on this pair; a second report of the same
    # pair as a cross-layer warning would read as a different, softer defect
    _reset()
    shared = {"lat": 26.3744, "lon": 106.1271}
    vd.check_cross_layer_points({"factories": [{"id": "a", "location": shared},
                                               {"id": "b", "location": shared}]})
    assert vd.warnings == []
    assert vd.errors == []


def test_the_shipped_data_has_no_cross_layer_collision():
    """The Gui'an pair is gone, and not because a coordinate moved.

    It was a cluster and a factory 0.25 m apart — the same place described twice,
    once by an NDRC approval letter and once by the site built inside it. The
    landing map drew both and could separate neither. The clusters left that map in
    January 2027 when the energy layer was rebuilt around generation, so only one
    of the two is now a map object and the pair cannot collide. Both coordinates
    are unchanged in the data, and hubs.yml still records the 0.25 m.
    """
    _reset()
    loaded = {name: vd.load_dataset(f"data/{name}.yml", name) for name in vd.MAPPED_LAYERS}
    n = vd.check_cross_layer_points(loaded)
    assert vd.errors == []
    # Derived: every located entry in every mapped layer is checked. A literal
    # count here went stale as soon as a site was entered, and the property the
    # test is named for — no two pins on one point — is the assertion below.
    expected = sum(
        1
        for name in vd.MAPPED_LAYERS
        for e in loaded[name]
        for loc in [e.get("location") or {}]
        if loc.get("lat") is not None and loc.get("lon") is not None
    )
    assert n == expected
    assert vd.warnings == []


# ---- Two pins collide when the map cannot separate them, not when the numbers match ----
#
# Exact equality passed a real defect: the Gui'an pair carries two different
# coordinates a quarter of a metre apart, which is one pin at every zoom the maps
# allow. The test is metres against pixels.

def test_metres_per_pixel_narrows_with_latitude_and_halves_with_zoom():
    # Web Mercator at zoom 16: 40075016.686 / (256 * 65536) at the equator
    assert vd.metres_per_pixel(0, 16) == pytest.approx(2.38865, rel=1e-4)
    assert vd.metres_per_pixel(60, 16) == pytest.approx(vd.metres_per_pixel(0, 16) / 2,
                                                        rel=1e-3)
    assert vd.metres_per_pixel(0, 15) == pytest.approx(2 * vd.metres_per_pixel(0, 16))


def test_two_pins_need_the_sum_of_their_radii_in_pixels():
    # Both circles are radius_px, so the centres must clear 2 * radius_px
    assert vd.min_separation_m(0, 7) == pytest.approx(14 * vd.metres_per_pixel(0))
    # A map that draws bigger circles needs more ground between two correct points
    assert vd.min_separation_m(26.47, 22) > vd.min_separation_m(26.47, 7)


def test_the_guian_pair_is_a_quarter_of_a_metre_apart_and_collides():
    gap = vd.great_circle_m(26.4687897, 106.4830925, 26.46879, 106.48309)
    assert gap == pytest.approx(0.25, abs=0.05)
    assert gap < vd.min_separation_m(26.4687897, vd.MARKER_RADIUS_PX["landing"])
    assert vd.min_separation_m(26.4687897, 7) == pytest.approx(29.94, abs=0.1)


def test_a_near_miss_inside_one_layer_is_an_error_not_a_pass():
    # The same 0.25 m gap, with both entries in one file: the hole the geometric
    # test closes in check_distinct_coords as well as in the cross-layer sweep
    _reset()
    vd.check_distinct_coords(
        [{"id": "a", "location": {"lat": 26.4687897, "lon": 106.4830925}},
         {"id": "b", "location": {"lat": 26.46879, "lon": 106.48309}}],
        "factories", vd.MARKER_RADIUS_PX["factories"])
    assert len(vd.errors) == 1
    assert "sits 0.25 m from 'a'" in vd.errors[0]
    assert "22 px pins" in vd.errors[0]


def test_a_pair_the_map_can_separate_is_left_alone():
    # The Beijing lab pair: 174.73 m, well clear of what two 8 px pins need
    _reset()
    vd.check_distinct_coords(
        [{"id": "zai", "location": {"lat": 39.993621, "lon": 116.3246435}},
         {"id": "modelbest", "location": {"lat": 39.9925954, "lon": 116.3230926}}],
        "labs", vd.MARKER_RADIUS_PX["labs"])
    assert vd.errors == []


def test_a_caller_that_names_no_map_gets_the_largest_radius_any_map_draws():
    # Forgetting the argument must be conservative, never permissive
    assert vd.DEFAULT_RADIUS_PX == max(vd.MARKER_RADIUS_PX.values())
    assert vd.MARKER_RADIUS_PX["landing"] < vd.DEFAULT_RADIUS_PX


def test_colliding_pairs_reports_the_gap_and_what_was_needed():
    pairs = vd.colliding_pairs(
        [("a", 26.4687897, 106.4830925), ("b", 26.46879, 106.48309)], 7)
    assert len(pairs) == 1
    name_a, name_b, gap, needed = pairs[0]
    assert (name_a, name_b) == ("a", "b")
    assert gap < needed


# ---- The map's dimensions come from config/map-geometry.yml, never from here ----


def test_the_geometry_is_the_file_s_and_not_a_literal():
    cfg = yaml.safe_load(vd.MAP_GEOMETRY_PATH.read_text(encoding="utf-8"))
    assert vd.MAP_MAX_ZOOM == cfg["zoom"]["max"]
    assert vd.TILE_SIZE_PX == cfg["web_mercator"]["tile_size_px"]
    assert vd.EARTH_CIRCUMFERENCE_M == cfg["web_mercator"]["earth_circumference_m"]
    assert vd.MARKER_RADIUS_PX["landing"] == cfg["marker_radius_px"]["landing"]
    # The factories figure is the largest circle its scale reaches, derived here and
    # in marker_radius() in R/helpers.R from the same two numbers
    assert vd.MARKER_RADIUS_PX["factories"] == (cfg["factory_marker_radius_px"]["base"]
                                                + cfg["factory_marker_radius_px"]["scale"])


def test_a_changed_config_changes_the_geometry_the_validator_reports(tmp_path):
    cfg = yaml.safe_load(vd.MAP_GEOMETRY_PATH.read_text(encoding="utf-8"))
    cfg["zoom"]["max"] = 14
    cfg["marker_radius_px"]["landing"] = 9
    path = tmp_path / "map-geometry.yml"
    path.write_text(yaml.safe_dump(cfg), encoding="utf-8")
    # Confirm the tamper landed before believing what the reader reports
    assert yaml.safe_load(path.read_text(encoding="utf-8"))["zoom"]["max"] == 14
    reread = vd._read_map_geometry(path)
    assert reread["zoom"]["max"] == 14
    assert reread["marker_radius_px"]["landing"] == 9


@pytest.mark.parametrize("contents", [None, "zoom:\n  max: 16\n", "{{not yaml",
                                      "- a list\n"])
def test_an_unusable_config_stops_the_validator_rather_than_defaulting(tmp_path, contents):
    # A silent fallback would be the two-sources problem at its worst: the validator
    # checking a different map from the one the renderer draws.
    path = tmp_path / "map-geometry.yml"
    if contents is not None:
        path.write_text(contents, encoding="utf-8")
    assert path.exists() is (contents is not None)
    with pytest.raises(SystemExit):
        vd._read_map_geometry(path)


def test_a_folded_block_may_not_wrap_between_two_chinese_characters(tmp_path):
    """The bug: YAML joins a folded block's lines with a space, and Chinese has no
    word spaces, so the wrap point silently enters the quotation."""
    f = tmp_path / "policy.yml"
    f.write_text(
        "policy:\n"
        "  - id: x\n"
        "    narrative:\n"
        "      caveats: >-\n"
        "        Sources paraphrase it as 严禁借直连变相新增\n"
        "        燃煤自备机组, which the official text does not say.\n",
        encoding="utf-8")
    vd.errors.clear()
    vd.check_folded_cjk_wraps(str(f))
    assert len(vd.errors) == 1
    assert "wraps between two Chinese characters" in vd.errors[0]
    assert "'增' / '燃'" in vd.errors[0]


def test_a_literal_block_keeps_the_chinese_phrase_whole(tmp_path):
    f = tmp_path / "policy.yml"
    f.write_text(
        "policy:\n"
        "  - id: x\n"
        "    narrative:\n"
        "      caveats: |-\n"
        "        Sources paraphrase it as 严禁借直连变相新增燃煤自备机组,\n"
        "        which the official text does not say.\n",
        encoding="utf-8")
    vd.errors.clear()
    vd.check_folded_cjk_wraps(str(f))
    assert vd.errors == []


def test_spaces_chinese_prose_really_uses_are_not_reported(tmp_path):
    """Chinese has no word spaces, but bylines, paired issuing bodies and the
    parallel clauses of a headline all use one. Nine such spaces are in this
    repo's source titles and every one is correct, so the check reads wrap
    points in the raw file rather than searching values for a space."""
    f = tmp_path / "policy.yml"
    f.write_text(
        "policy:\n"
        "  - id: x\n"
        "    sources:\n"
        "      - title: \"国家发展改革委 国家能源局关于有序推动绿电直连发展有关事项的通知\"\n"
        "    narrative:\n"
        "      caveats: >-\n"
        "        The notice was reported by 人民网湖北频道，图/文 王政 and says\n"
        "        nothing about nuclear power.\n",
        encoding="utf-8")
    vd.errors.clear()
    vd.check_folded_cjk_wraps(str(f))
    assert vd.errors == []


def test_the_shipped_data_has_no_folded_chinese_wraps():
    vd.errors.clear()
    for path in sorted(glob.glob("data/*.yml")):
        vd.check_folded_cjk_wraps(path)
    assert vd.errors == []


def _supply(**over):
    block = {
        "id": "iea-x", "name_en": "mix", "publisher_en": "IEA",
        "claimant": "the IEA", "baseline": "2024", "scenario": "Base Case",
        "last_verified": "2027-01-01",
        "sources": [{"url": "https://www.iea.org/reports/energy-and-ai",
                     "title": "Energy and AI", "date": "2025-04-10"}],
        "mix": {
            "coal_pct": {"value": 70, "qualifier": "about",
                         "claimant": "the IEA", "evidence_grade": "press"},
            "renewables_pct": {"value": 20, "claimant": "the IEA",
                               "evidence_grade": "press"},
            "nuclear_pct": {"value": 10, "claimant": "the IEA",
                            "evidence_grade": "press"},
            "gas_pct": {"value": None, "evidence_grade": "press",
                        "note": "given as the remainder"},
        },
    }
    block.update(over)
    return block


def test_a_modelled_mix_may_not_be_graded_above_press():
    """The IEA models this figure. Grading it official would put a government's
    authority behind an agency's projection."""
    b = _supply()
    b["mix"]["coal_pct"]["evidence_grade"] = "official"
    vd.errors.clear()
    vd.validate_national_supply(b)
    assert any("too strong for a modelled figure" in e for e in vd.errors)


def test_mix_shares_may_not_exceed_one_hundred():
    b = _supply()
    b["mix"]["renewables_pct"]["value"] = 40
    vd.errors.clear()
    vd.validate_national_supply(b)
    assert any("over 100" in e for e in vd.errors)


def test_mix_shares_need_not_reach_one_hundred():
    """The IEA gives gas as a remainder and states no figure, so the stated
    shares sum to 100 only by accident. A short sum is the expected shape."""
    vd.errors.clear()
    vd.validate_national_supply(_supply())
    assert vd.errors == []


def test_a_figure_the_iea_does_not_publish_must_be_marked_as_derived():
    """25% of 415 TWh is about 104 TWh, but the IEA publishes no China total.
    Printing the arithmetic as the IEA's would invent an attribution."""
    b = _supply(consumption_twh={"value": 104, "claimant": "the IEA",
                                 "evidence_grade": "press"})
    vd.errors.clear()
    vd.validate_national_supply(b)
    assert any("the IEA does not publish" in e for e in vd.errors)


def test_the_shipped_national_supply_block_is_valid():
    vd.errors.clear()
    vd.validate_national_supply(vd.read_sibling_block("data/energy.yml",
                                                      "national_supply"))
    assert vd.errors == []


def test_the_shipped_mix_says_coal_dominates():
    """The layer's three entries are all wind and solar. The national mix is the
    denominator that stops a reader taking them for the picture, so its presence
    and its direction are both load-bearing."""
    n = vd.read_sibling_block("data/energy.yml", "national_supply")
    assert n["mix"]["coal_pct"]["value"] == 70
    assert n["mix"]["coal_pct"]["qualifier"] == "about"
    assert n["mix"]["coal_pct"]["value"] > n["mix"]["renewables_pct"]["value"]
    # The IEA states no figure for gas, so none is recorded and none is derived.
    assert n["mix"]["gas_pct"]["value"] is None
    assert "claimant" not in n["mix"]["gas_pct"]
