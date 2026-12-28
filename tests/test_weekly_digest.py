"""Tests for the digest's query builders and deterministic sections. None of
them touches the network or calls Claude."""

import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import weekly_digest as wd  # noqa: E402


@pytest.fixture
def data(monkeypatch):
    monkeypatch.chdir(ROOT)
    return wd.load_datasets()


def test_every_tracked_factory_lab_and_chip_has_a_query(data):
    live = [f for f in data["factories"] if f["status"]["value"] != "Cancelled"]
    assert len(wd.build_factory_queries(data["factories"])) == len(live)
    assert len(wd.build_lab_queries(data["labs"], data["models"])) == len(data["labs"])
    assert len(wd.build_accelerator_queries(data["accelerators"])) == len(data["accelerators"])


def test_queries_drop_brackets_skip_cancelled_and_name_the_foreign_maker():
    factories = [{"name_zh": "中国移动智算中心（呼和浩特）"},
                 {"name_zh": "停建中心", "status": {"value": "Cancelled"}}]
    assert wd.build_factory_queries(factories) == [("中国移动智算中心 呼和浩特", "zh")]
    chips = [{"name_en": "H20", "maker_external": "Nvidia"}]
    assert wd.build_accelerator_queries(chips) == [("Nvidia H20 China", "en")]


def test_prompt_asks_for_a_grade_on_every_change(data):
    prompt = wd.SYNTHESIS_PROMPT.format(dataset_summary=wd.build_dataset_summary(data),
                                        search_results="", today="2026-01-01")
    assert "Every suggested change carries an evidence grade" in prompt


def test_a_failed_refresh_is_reported(data, monkeypatch, tmp_path):
    log = tmp_path / "fetch.log"
    log.write_text("Hugging Face fetch failed\n  a (o/m): 404\n", encoding="utf-8")
    monkeypatch.setenv("STATS_REFRESH_STATUS", "1")
    monkeypatch.setenv("STATS_REFRESH_LOG", str(log))
    section = wd.build_stats_section(data)
    assert "**FAILED**" in section
    assert "a (o/m): 404" in section


def test_source_quality_reads_every_dataset(data):
    assert "Source quality" in wd.build_source_quality(data)
