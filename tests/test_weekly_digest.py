"""Tests for the digest's query builders and deterministic sections. None of
them touches the network or calls Claude."""

import shutil
import sys
from datetime import date
from pathlib import Path
from types import SimpleNamespace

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


def _blocked(query, locale):
    raise RuntimeError("blocked")


def _quiet(query, locale):
    return []


def test_only_a_query_that_both_sources_failed_counts_as_not_checked(monkeypatch):
    monkeypatch.setattr(wd.time, "sleep", lambda s: None)
    monkeypatch.setattr(wd, "_google_items", _blocked)
    monkeypatch.setattr(wd, "_bing_items", _quiet)
    text, failed, _ = wd.fetch_snippets([("a", "en")])
    assert failed == 0 and "SEARCH FAILED" not in text
    monkeypatch.setattr(wd, "_bing_items", _blocked)
    text, failed, headlines = wd.fetch_snippets([("a", "en"), ("b", "zh")])
    assert (failed, headlines) == (2, 0)
    assert text.count("SEARCH FAILED, not checked") == 2


@pytest.mark.parametrize("source", [_blocked, _quiet])
def test_a_dead_news_feed_sends_a_warning_and_fails(monkeypatch, tmp_path, source):
    """Nothing reaches Claude, and no "No news" list is emailed."""
    # Only the digest workflow installs `markdown`; the warning is plain text either way
    monkeypatch.setitem(sys.modules, "markdown",
                        SimpleNamespace(markdown=lambda text, **options: text))
    shutil.copytree(ROOT / "data", tmp_path / "data", ignore=shutil.ignore_patterns("shp"))
    monkeypatch.chdir(tmp_path)
    monkeypatch.setattr(wd.time, "sleep", lambda s: None)
    monkeypatch.setattr(wd, "_google_items", source)
    monkeypatch.setattr(wd, "_bing_items", source)
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    with pytest.raises(SystemExit) as stop:
        wd.main()
    assert "No entry was checked" in str(stop.value)
    html = (tmp_path / "data/digest.html").read_text(encoding="utf-8")
    assert "WARNING: The news search did not work" in html
    assert "open the source before entering" in html
    assert "(FAILED)" in (tmp_path / "data/digest.txt").read_text(encoding="utf-8")


def test_a_dead_feed_says_how_many_searches_failed(data, monkeypatch):
    monkeypatch.setattr(wd.time, "sleep", lambda s: None)
    monkeypatch.setattr(wd, "_google_items", _blocked)
    monkeypatch.setattr(wd, "_bing_items", _blocked)
    digest, problem = wd.generate_digest(data, "2026-01-01")
    assert digest == ""
    queries = len(wd.QUERIES) + len(wd.build_auto_queries(data))
    assert f"{queries} of {queries} searches failed" in problem


def test_a_failed_refresh_is_reported(data, monkeypatch, tmp_path):
    log = tmp_path / "fetch.log"
    log.write_text("Hugging Face fetch failed\n  a (o/m): 404\n", encoding="utf-8")
    monkeypatch.setenv("STATS_REFRESH_STATUS", "1")
    monkeypatch.setenv("STATS_REFRESH_LOG", str(log))
    section = wd.build_stats_section(data)
    assert "**FAILED**" in section
    assert "a (o/m): 404" in section


def test_a_refresh_that_wrote_nothing_says_so(data, monkeypatch, tmp_path):
    log = tmp_path / "fetch.log"
    monkeypatch.setenv("STATS_REFRESH_STATUS", "1")
    monkeypatch.setenv("STATS_REFRESH_LOG", str(log))
    log.write_text("requests.exceptions.HTTPError: 503\n", encoding="utf-8")
    assert "It wrote nothing" in wd.build_stats_section(data)
    log.write_text("Wrote data/model_stats.yml: 8 models.\n", encoding="utf-8")
    assert "It wrote the statistics file" in wd.build_stats_section(data)


def test_source_quality_flags_weak_and_old_sources():
    def entry(i, url, when):
        return {"id": i, "name_en": i, "sources": [{"url": url, "date": when}]}
    today = date.today().isoformat()
    report = wd.build_source_quality({
        "labs": [entry("weak", "https://zhuanlan.zhihu.com/p/1", today),
                 entry("old", "https://example.org/a", "2000-01-01")],
        "energy": [entry("hub", "https://example.org/b", "2000-01-01")]})
    assert "**Only weak sources** (Wikipedia, Baidu Baike, Zhihu, self-media reposts): 1" in report
    assert "old (`labs/old`): newest source 2000-01-01" in report
    assert "energy/hub" not in report
