"""Tests for the data validator.

The validator keeps its errors and warnings in two module-level lists, so each
helper below clears them first and returns whatever the call under test added.
"""

import sys
from pathlib import Path

import pytest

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
    e = {"status": {"evidence_grade": "official"}, "compute": {"evidence_grade": "press"},
         "accelerators": [{"evidence_grade": "filing"}], "investment": {"evidence_grade": "filing"}}
    assert entry_grade(e, FACTORY_KEY_FACTS) == "press"


def test_entry_grade_ignores_power_and_utilisation():
    e = {"status": {"evidence_grade": "official"}, "compute": {"evidence_grade": "official"},
         "accelerators": [{"evidence_grade": "official"}], "investment": {"evidence_grade": "official"},
         "power": {"evidence_grade": "inferred", "inference_note": "x"},
         "utilisation": {"state": "Unknown", "evidence_grade": "press"}}
    assert entry_grade(e, FACTORY_KEY_FACTS) == "official"


def test_missing_key_fact_is_not_graded_as_filing():
    e = {"status": {"evidence_grade": "official"}}          # no compute, accelerators, investment
    assert entry_grade(e, FACTORY_KEY_FACTS) == "official"
    assert any("missing key fact" in w for w in warnings_for(e))


def test_entry_grade_is_none_when_no_key_fact_is_graded():
    assert entry_grade({"id": "x"}, FACTORY_KEY_FACTS) is None


def test_entry_grade_takes_weakest_within_an_accelerator_list():
    e = {"accelerators": [{"evidence_grade": "official"}, {"evidence_grade": "inferred",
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
    errs = validate_one({"status": {"value": "Idle", "evidence_grade": "press"}})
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
        vd.main()
    assert exc.value.code == 0
    out = capsys.readouterr().out
    assert "No data files found yet" in out
    assert "No errors." in out
