"""Tests for the digest's query builders, deterministic sections and intake
backlog. None of them touches the network or calls Claude."""

import shutil
import sys
from datetime import date
from pathlib import Path
from types import SimpleNamespace

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import weekly_digest as wd  # noqa: E402


def _no_client(**options):
    raise AssertionError("a test tried to call Claude")


@pytest.fixture(autouse=True)
def no_live_claude(monkeypatch):
    """No test may make a paid call, even on a machine with a key and the SDK."""
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
    monkeypatch.setitem(sys.modules, "anthropic", SimpleNamespace(Anthropic=_no_client))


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
        # hubs.yml is exempt: an entry is an NDRC approval letter, and a letter
        # issued in 2021 has a 2021 source because that is when it was issued, not
        # because anybody stopped looking. This exemption was energy.yml's until
        # January 2027, when that file was rebuilt around generation projects.
        "hubs": [entry("hub", "https://example.org/b", "2000-01-01")],
        # An energy entry is a live construction project, so it is swept like any
        # other: a 2000 source on one means nobody has checked it lately.
        "energy": [entry("farm", "https://example.org/c", "2000-01-01")]})
    assert "**Only weak sources** (Wikipedia, Baidu Baike, Zhihu, self-media reposts): 1" in report
    assert "old (`labs/old`): newest source 2000-01-01" in report
    assert "hubs/hub" not in report
    assert "farm (`energy/farm`): newest source 2000-01-01" in report


def test_prompt_asks_for_a_grade_on_every_change():
    prompt = wd.SYNTHESIS_PROMPT
    assert "Every suggested change carries an evidence grade. No exceptions." in prompt
    assert "- Evidence grade: filing | official | operator | press | inferred" in prompt


def test_prompt_and_email_label_edits_as_candidates(monkeypatch):
    monkeypatch.setitem(sys.modules, "markdown",
                        SimpleNamespace(markdown=lambda text, **options: text))
    prompt = wd.SYNTHESIS_PROMPT
    assert 'Label every suggested edit "candidate: open the source before entering".' in prompt
    assert "Suggested YAML edit (candidate: open the source before entering)" in prompt
    assert "only if it appears verbatim in the headline" in prompt
    # The fixed line stands even when the model's text says nothing of the kind
    assert "is a candidate: open the source before entering it." in wd.to_html("s", "body")


def test_prompt_defines_the_not_checked_section():
    assert "\n### Not checked\n" in wd.SYNTHESIS_PROMPT


def _claude(monkeypatch, stop_reason="end_turn", text="THE DIGEST"):
    """Stand in for the SDK; returns the list of requests made."""
    content = [SimpleNamespace(type="text", text=text)] if text else []
    response = SimpleNamespace(stop_reason=stop_reason, content=content,
                               usage=SimpleNamespace(input_tokens=1, output_tokens=2))
    requests_made = []

    class Stream:
        def __enter__(self):
            return SimpleNamespace(get_final_message=lambda: response)

        def __exit__(self, *exc):
            return False

    def stream(**request):
        requests_made.append(request)
        return Stream()

    client = SimpleNamespace(beta=SimpleNamespace(messages=SimpleNamespace(stream=stream)))
    monkeypatch.setitem(sys.modules, "anthropic",
                        SimpleNamespace(Anthropic=lambda **options: client))
    monkeypatch.setenv("ANTHROPIC_API_KEY", "not-a-key")
    return requests_made


def _digest_with(data, monkeypatch, failed, headlines=5):
    """generate_digest over exactly 40 queries, `failed` of them unsearched."""
    monkeypatch.setattr(wd, "QUERIES", [(f"q{i}", "en") for i in range(40)])
    monkeypatch.setattr(wd, "build_auto_queries", lambda d: [])
    monkeypatch.setattr(wd, "fetch_snippets", lambda queries: ("RESULTS", failed, headlines))
    return wd.generate_digest(data, "2026-01-01")


def test_ten_failed_searches_of_forty_still_reach_claude(data, monkeypatch):
    made = _claude(monkeypatch)
    digest, problem = _digest_with(data, monkeypatch, failed=10)
    assert len(made) == 1 and problem is None
    assert "10 of 40 searches failed" in digest and digest.endswith("THE DIGEST")


def test_eleven_failed_searches_of_forty_do_not(data, monkeypatch):
    made = _claude(monkeypatch)
    digest, problem = _digest_with(data, monkeypatch, failed=11)
    assert made == [] and digest == ""
    assert "11 of 40 searches failed" in problem


@pytest.mark.parametrize("stop_reason, text, expected", [
    ("refusal", "", "declined"),
    ("max_tokens", "HALF A DIGEST", "cut off"),
    ("max_tokens", "", "No digest was written"),
])
def test_an_incomplete_reply_is_a_problem(data, monkeypatch, stop_reason, text, expected):
    _claude(monkeypatch, stop_reason, text)
    digest, problem = _digest_with(data, monkeypatch, failed=0)
    assert expected in problem
    assert digest == text


@pytest.mark.parametrize("status", ["0", "1"])
def test_the_email_does_not_vouch_for_checks_still_to_run(data, monkeypatch, status):
    monkeypatch.setenv("STATS_REFRESH_STATUS", status)
    assert "had not run when this email was written" in wd.build_stats_section(data)


# ---------------------------------------------------------------------------
# The intake backlog (candidates.yml)
# ---------------------------------------------------------------------------
def _digest_with_block(items):
    """A digest whose last thing is a candidates block holding `items`."""
    block = yaml.safe_dump({"candidates": items}, allow_unicode=True, sort_keys=False)
    return "The digest body.\n<<<CANDIDATES\n" + block + "CANDIDATES>>>"


def _lead(**overrides):
    item = {"dataset": "labs", "name_zh": None, "name_en": "New Lab",
            "why": "a lead", "evidence_grade": "press", "source": "https://example.org/a"}
    item.update(overrides)
    return item


def test_the_prompt_asks_for_the_intake_backlog_block():
    prompt = wd.SYNTHESIS_PROMPT
    assert "<<<CANDIDATES" in prompt and "CANDIDATES>>>" in prompt
    assert "candidates: []" in prompt
    assert "an update to a tracked entry is not a lead" in prompt


def test_split_candidates_strips_the_block_and_returns_the_leads():
    email, leads, present = wd.split_candidates(_digest_with_block([_lead()]))
    assert present and "CANDIDATES" not in email
    assert email == "The digest body.\n"
    assert leads[0]["name_en"] == "New Lab"


def test_a_digest_without_a_block_leaves_the_text_untouched():
    email, leads, present = wd.split_candidates("An ordinary digest.")
    assert email == "An ordinary digest." and leads == [] and not present


def test_a_malformed_block_still_leaves_a_clean_email_and_no_leads(capsys):
    email, leads, present = wd.split_candidates(
        "Body.\n<<<CANDIDATES\ncandidates: [unclosed\nCANDIDATES>>>")
    assert present and leads == [] and "CANDIDATES" not in email
    assert "not valid YAML" in capsys.readouterr().out


def test_incomplete_leads_are_dropped_and_counted(capsys):
    bad = [_lead(dataset="spaceships"),
           _lead(name_zh="无名实验室", name_en=None, source="nope"),
           _lead(evidence_grade="rumour")]
    _, leads, present = wd.split_candidates(_digest_with_block(bad + [_lead()]))
    assert present and len(leads) == 1 and leads[0]["name_en"] == "New Lab"
    assert "3 lead(s) in the block were incomplete" in capsys.readouterr().out


def test_merge_adds_a_new_lead_with_both_dates():
    merged = wd.merge_candidates([], [_lead()], {"labs": []}, "2027-01-11")
    assert merged == [{"dataset": "labs", "name_zh": None, "name_en": "New Lab",
                       "why": "a lead", "evidence_grade": "press",
                       "first_seen": "2027-01-11", "last_seen": "2027-01-11",
                       "sources": ["https://example.org/a"], "status": "open"}]


def test_a_repeated_lead_moves_last_seen_and_joins_the_source_but_keeps_the_first_wording():
    old = {"dataset": "labs", "name_zh": None, "name_en": "New Lab",
           "why": "first", "evidence_grade": "press", "first_seen": "2026-12-28",
           "last_seen": "2026-12-28", "sources": ["https://example.org/a"], "status": "open"}
    fresh = _lead(name_zh="新实验室", why="second (must be ignored)",
                  evidence_grade="official", source="https://example.org/b")
    merged = wd.merge_candidates([old], [fresh], {"labs": []}, "2027-01-11")
    assert len(merged) == 1
    item = merged[0]
    assert (item["first_seen"], item["last_seen"]) == ("2026-12-28", "2027-01-11")
    assert item["sources"] == ["https://example.org/a", "https://example.org/b"]
    assert item["why"] == "first" and item["evidence_grade"] == "press"
    # The inputs are never mutated: the comparison that decides whether to write
    # the file would otherwise report no change
    assert old["last_seen"] == "2026-12-28" and old["sources"] == ["https://example.org/a"]


def test_a_closed_lead_stays_closed_when_the_digest_proposes_it_again():
    closed = {"dataset": "labs", "name_zh": None, "name_en": "Closed Lab",
              "why": "not notable", "evidence_grade": "press", "first_seen": "2026-12-28",
              "last_seen": "2026-12-28", "sources": ["https://example.org/a"],
              "status": "closed", "closed_reason": "below the inclusion bar"}
    merged = wd.merge_candidates([closed], [_lead(name_en="Closed Lab")],
                                 {"labs": []}, "2027-01-11")
    assert len(merged) == 1
    assert merged[0]["status"] == "closed"
    assert merged[0]["closed_reason"] == "below the inclusion bar"
    assert merged[0]["last_seen"] == "2027-01-11"


def test_the_data_promotes_a_lead_and_refuses_one_already_tracked(data, capsys):
    today = "2027-01-11"
    lead = {"dataset": "labs", "name_zh": None, "name_en": "DeepSeek",
            "why": "a lead", "evidence_grade": "press", "first_seen": today,
            "last_seen": today, "sources": ["https://example.org/a"], "status": "open"}
    # A backlog lead whose name the labs now carry is promoted away...
    assert wd.merge_candidates([lead], [], data, today) == []
    assert "Promoted" in capsys.readouterr().out
    # ...and a lead the digest emits for an already-tracked entry is not added
    assert wd.merge_candidates([], [lead], data, today) == []


def test_a_lead_matches_on_the_chinese_name_alone():
    old = {"dataset": "labs", "name_zh": "无名实验室", "name_en": None,
           "why": "w", "evidence_grade": "press", "first_seen": "2026-12-28",
           "last_seen": "2026-12-28", "sources": [], "status": "open"}
    merged = wd.merge_candidates([old], [_lead(name_zh="无名实验室", name_en=None)],
                                 {"labs": []}, "2027-01-11")
    assert len(merged) == 1 and merged[0]["last_seen"] == "2027-01-11"


def test_write_candidates_roundtrips_through_the_file(tmp_path, monkeypatch):
    monkeypatch.chdir(tmp_path)
    merged = wd.merge_candidates([], [_lead()], {"labs": []}, "2027-01-11")
    wd.write_candidates(merged)
    written = (tmp_path / "candidates.yml").read_text(encoding="utf-8")
    assert "NOT SITE DATA" in written and "New Lab" in written
    assert wd.load_yaml("candidates.yml")["candidates"] == merged


def test_a_healthy_digest_files_the_backlog_and_emails_without_the_block(monkeypatch, tmp_path):
    """End to end: the block leaves the email and lands in candidates.yml."""
    shutil.copytree(ROOT / "data", tmp_path / "data", ignore=shutil.ignore_patterns("shp"))
    monkeypatch.chdir(tmp_path)
    block = ("THE DIGEST\n<<<CANDIDATES\ncandidates:\n  - dataset: labs\n    name_zh: null\n"
             "    name_en: New Lab\n    why: a lead\n    evidence_grade: press\n"
             "    source: https://example.org/a\nCANDIDATES>>>")
    _claude(monkeypatch, text=block)
    monkeypatch.setitem(sys.modules, "markdown",
                        SimpleNamespace(markdown=lambda text, **options: text))
    monkeypatch.setattr(wd, "QUERIES", [("q", "en")])
    monkeypatch.setattr(wd, "build_auto_queries", lambda d: [])
    monkeypatch.setattr(wd, "fetch_snippets", lambda queries: ("RESULTS", 0, 5))
    monkeypatch.setattr(wd.time, "sleep", lambda s: None)
    wd.main()
    backlog = (tmp_path / "candidates.yml").read_text(encoding="utf-8")
    assert "New Lab" in backlog and "NOT SITE DATA" in backlog
    html = (tmp_path / "data/digest.html").read_text(encoding="utf-8")
    assert "CANDIDATES" not in html and "THE DIGEST" in html
    assert "candidates.yml" in html  # the email's closing note points at the backlog
