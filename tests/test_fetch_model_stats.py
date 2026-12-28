"""Tests for the model stats fetcher. None of them touches the network:
requests.get is replaced by a fake that serves a small CSV and HF payloads."""

import shutil
import sys
from datetime import date
from pathlib import Path

import pytest
import requests
import yaml

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import fetch_model_stats as fm  # noqa: E402
from fetch_model_stats import (chinese_rows, fetch_epoch_rows,  # noqa: E402
                               fetch_hf_downloads, find_disagreements,
                               join_on_epoch_name, write_model_stats)

HEADER = ("Model,Country (of organization),Publication date,Parameters,Active parameters,"
          "Training compute (FLOP),Training hardware,Hardware quantity,Open model weights?,Confidence")
CSV = "\n".join([
    HEADER,
    'DeepSeek-V3,China,2024-12-24,671000000000.0,37000000000.0,3.3e+24,NVIDIA H800 SXM5,2048.0,Yes,Confident',
    'GLM-4.5,"China,China",2025-07-28,355000000000.0,,,,,Yes,Confident',
    'Other,United States of America,2025-01-01,1.0,,,,,No,Likely',
])


class FakeResponse:
    def __init__(self, text="", payload=None, status=200):
        self.content = text.encode("utf-8")
        self._payload = payload
        self.status_code = status

    def raise_for_status(self):
        if self.status_code >= 400:
            raise requests.HTTPError(f"{self.status_code}")

    def json(self):
        return self._payload


def serve(monkeypatch, csv_text=CSV, downloads=None):
    """Route requests.get to fixtures; unknown Hugging Face repos return 404."""
    if downloads is None:
        real = yaml.safe_load((ROOT / "data/models.yml").read_text())["models"]
        downloads = {m["hf_repo"]: 1000 for m in real if m.get("hf_repo")}
        downloads["zai-org/GLM-4.5"] = 0

    def get(url, **kwargs):
        if url == fm.EPOCH_URL:
            return FakeResponse(csv_text)
        repo = url.removeprefix(fm.HF_API)
        if repo in downloads:
            return FakeResponse(payload={"id": repo, "downloads": downloads[repo]})
        return FakeResponse(status=404)

    monkeypatch.setattr(fm.requests, "get", get)


def models_file(tmp_path, models):
    path = tmp_path / "models.yml"
    path.write_text(yaml.safe_dump({"models": models}))
    return str(path)


# ---- the brief's tests ----

def test_chinese_rows_filters_on_country():
    rows = [{"Model": "A", "Country (of organization)": "China"},
            {"Model": "B", "Country (of organization)": "United States of America"},
            {"Model": "C", "Country (of organization)": "China,United States of America"}]
    assert {r["Model"] for r in chinese_rows(rows)} == {"A", "C"}


def test_join_is_exact_on_epoch_model_name():
    models = [{"id": "dsv3", "epoch_model_name": "DeepSeek-V3"}, {"id": "x", "epoch_model_name": None}]
    rows = [{"Model": "DeepSeek-V3", "Parameters": "671000000000"}]
    out = join_on_epoch_name(models, rows)
    assert out["dsv3"]["parameters"] == 671000000000
    assert "x" not in out


def test_fetcher_never_mutates_models_yml(tmp_path, monkeypatch):
    serve(monkeypatch)
    monkeypatch.chdir(ROOT)
    before = (ROOT / "data/models.yml").read_bytes()
    write_model_stats(str(tmp_path / "model_stats.yml"))
    assert (ROOT / "data/models.yml").read_bytes() == before


def test_as_of_date_is_stamped(tmp_path, monkeypatch):
    serve(monkeypatch)
    monkeypatch.chdir(ROOT)
    out = tmp_path / "model_stats.yml"
    write_model_stats(str(out))
    assert yaml.safe_load(out.read_text())["as_of"] == date.today().isoformat()


# ---- nulls, shape changes and failures ----

def test_join_does_not_fuzzy_match():
    models = [{"id": "a", "epoch_model_name": "deepseek-v3"}]
    assert join_on_epoch_name(models, [{"Model": "DeepSeek-V3"}]) == {}


def test_blank_upstream_value_is_none_and_zero_stays_zero():
    models = [{"id": "a", "epoch_model_name": "M"}]
    out = join_on_epoch_name(models, [{"Model": "M", "Parameters": "",
                                       "Training hardware": " ", "Hardware quantity": "0.0"}])
    assert out["a"]["parameters"] is None
    assert out["a"]["training_hardware"] is None
    assert out["a"]["hardware_quantity"] == 0


def test_large_counts_are_written_as_floats_for_r(tmp_path, monkeypatch):
    # R's yaml package reads an integer above 2^31 as NA
    serve(monkeypatch)
    out = tmp_path / "model_stats.yml"
    write_model_stats(str(out), models_file(tmp_path, [{"id": "a", "epoch_model_name": "DeepSeek-V3"}]))
    assert "parameters: 671000000000.0" in out.read_text()


def test_missing_csv_column_is_an_error(monkeypatch):
    serve(monkeypatch, csv_text="Model,Country (of organization)\nA,China")
    with pytest.raises(ValueError, match="Parameters"):
        fetch_epoch_rows(fm.EPOCH_URL)


def test_failed_epoch_fetch_leaves_the_old_file(tmp_path, monkeypatch):
    monkeypatch.setattr(fm.requests, "get", lambda url, **kw: FakeResponse(status=500))
    out = tmp_path / "model_stats.yml"
    out.write_text("old")
    with pytest.raises(requests.HTTPError):
        write_model_stats(str(out), models_file(tmp_path, [{"id": "a"}]))
    assert out.read_text() == "old"


def test_hf_zero_is_a_count(monkeypatch):
    serve(monkeypatch, downloads={"o/zero": 0})
    assert fetch_hf_downloads(["o/zero"]) == {"o/zero": 0}


def serve_hf(monkeypatch, reply_for_x):
    """Epoch and repo o/ok answer; repo o/x gets `reply_for_x`, raised if it is an exception."""
    def get(url, **kwargs):
        if url == fm.EPOCH_URL:
            return FakeResponse(CSV)
        if url == fm.HF_API + "o/ok":
            return FakeResponse(payload={"downloads": 7})
        if isinstance(reply_for_x, Exception):
            raise reply_for_x
        return reply_for_x

    monkeypatch.setattr(fm.requests, "get", get)


TWO_MODELS = [{"id": "a", "epoch_model_name": "DeepSeek-V3", "hf_repo": "o/x"},
              {"id": "b", "hf_repo": "o/ok"}]
PREVIOUS = {"as_of": "2026-01-02", "models": {"a": {"epoch": None, "hugging_face": {
    "repo": "o/x", "downloads": 42, "as_of": "2026-01-01",
    "evidence_grade": "operator", "claimant": "Hugging Face"}}}}


@pytest.mark.parametrize("reply", [
    FakeResponse(status=404),                                    # permanent
    FakeResponse(payload=["not", "a", "dict"]), FakeResponse(payload={}),
    FakeResponse(payload={"downloads": "many"}),
    FakeResponse(status=503),                                    # transient
    requests.Timeout("timed out"), requests.ConnectionError("refused"),
])
def test_hf_failure_keeps_the_previous_count_and_exits_non_zero(tmp_path, monkeypatch, reply):
    serve_hf(monkeypatch, reply)
    out = tmp_path / "model_stats.yml"
    out.write_text(yaml.safe_dump(PREVIOUS))
    monkeypatch.setattr(fm, "OUT", str(out))
    monkeypatch.setattr(fm, "MODELS", models_file(tmp_path, TWO_MODELS))
    monkeypatch.chdir(ROOT)
    with pytest.raises(SystemExit) as stopped:
        fm.main()
    assert stopped.value.code not in (0, None)
    assert "a (o/x)" in str(stopped.value.code)
    blocks = yaml.safe_load(out.read_text())["models"]
    assert blocks["a"]["hugging_face"] == PREVIOUS["models"]["a"]["hugging_face"]
    assert blocks["a"]["epoch"]["parameters"] == 671e9
    assert blocks["b"]["hugging_face"]["downloads"] == 7
    assert blocks["b"]["hugging_face"]["as_of"] == date.today().isoformat()


@pytest.mark.parametrize("previous", [
    None,
    # a count for a repository that is no longer the entry's is not carried over
    {"as_of": "2026-01-02", "models": {"a": {"hugging_face": {"repo": "o/old", "downloads": 42}}}},
])
def test_hf_failure_with_no_previous_count_says_the_fetch_failed(tmp_path, monkeypatch, previous):
    serve_hf(monkeypatch, FakeResponse(status=503))
    out = tmp_path / "model_stats.yml"
    if previous:
        out.write_text(yaml.safe_dump(previous))
    with pytest.raises(fm.HuggingFaceError):
        write_model_stats(str(out), models_file(tmp_path, TWO_MODELS))
    block = yaml.safe_load(out.read_text())["models"]["a"]["hugging_face"]
    assert block["repo"] == "o/x" and block["downloads"] is None and block["fetch_failed"] is True


def test_malformed_csv_number_names_the_row():
    with pytest.raises(ValueError, match="'M'.*'Parameters'"):
        join_on_epoch_name([{"id": "a", "epoch_model_name": "M"}],
                           [{"Model": "M", "Parameters": "lots"}])


def test_stats_block_per_model_with_nulls_and_grades(tmp_path, monkeypatch, capsys):
    serve(monkeypatch)
    out = tmp_path / "model_stats.yml"
    write_model_stats(str(out), models_file(tmp_path, [
        {"id": "a", "epoch_model_name": "GLM-4.5", "hf_repo": "zai-org/GLM-4.5"},
        {"id": "b", "epoch_model_name": None, "hf_repo": None},
        {"id": "c", "epoch_model_name": "Misspelt"}]))
    blocks = yaml.safe_load(out.read_text())["models"]
    assert blocks["a"]["epoch"]["active_parameters"] is None
    assert blocks["a"]["epoch"]["evidence_grade"] == "press"
    assert blocks["a"]["epoch"]["claimant"] == "Epoch AI"
    assert blocks["a"]["hugging_face"] == {"repo": "zai-org/GLM-4.5", "downloads": 0,
                                           "as_of": date.today().isoformat(),
                                           "evidence_grade": "operator", "claimant": "Hugging Face"}
    assert blocks["b"] == {"epoch": None, "hugging_face": None}
    assert blocks["c"]["epoch"] is None
    assert "Misspelt" in capsys.readouterr().err


def test_header_credits_epoch(tmp_path, monkeypatch):
    serve(monkeypatch)
    out = tmp_path / "model_stats.yml"
    write_model_stats(str(out), models_file(tmp_path, [{"id": "a"}]))
    header = out.read_text().split("as_of:")[0]
    text = " ".join(line.lstrip("# ") for line in header.splitlines())
    for wanted in ("Epoch AI, 'Data on AI models'. Published online at epoch.ai. Retrieved from "
                   "'https://epoch.ai/data/ai-models' [online resource]. "
                   f"Accessed {date.today():%d %b %Y}.",
                   "fetch_failed",
                   f"Date retrieved: {date.today().isoformat()}",
                   "https://creativecommons.org/licenses/by/4.0/", "Changes:"):
        assert wanted in text


def test_main_prints_a_disagreement(tmp_path, monkeypatch, capsys):
    serve(monkeypatch, csv_text=CSV.replace("671000000000.0", "700000000000.0"))
    monkeypatch.chdir(ROOT)
    monkeypatch.setattr(fm, "OUT", str(tmp_path / "model_stats.yml"))
    fm.main()
    assert "deepseek-v3.params_total: entered 671, Epoch AI 700.0" in capsys.readouterr().out


@pytest.mark.parametrize("case", yaml.safe_load(
    (ROOT / "tests/fixtures/hardware_match_cases.yml").read_text())["cases"])
def test_hardware_match_cases(case):
    assert fm.hardware_differs(case["entered"], case["epoch"]) is case["differs"]


# ---- hand-entered values win; differences are reported ----

CHIPS = {"nvidia-h800": "H800", "ascend-910c": "Ascend 910C"}


def block(value):
    return {"value": value}


def test_agreeing_values_report_nothing():
    models = [{"id": "a", "params_total": block(671), "params_active": block(37),
               "weights": block("Open-with-restrictions"), "release_date": block("2024-12-24"),
               "trained_on": block(["nvidia-h800"])}]
    stats = {"a": {"parameters": 671e9, "active_parameters": 37e9, "open_weights": "Yes",
                   "publication_date": "2024-12-24", "training_hardware": "NVIDIA H800 SXM5"}}
    assert find_disagreements(models, stats, CHIPS) == []


def test_each_differing_value_is_reported():
    models = [{"id": "a", "params_total": block(671), "params_active": block(37),
               "weights": block("Closed"), "release_date": block("2024-12-24"),
               "trained_on": block(["ascend-910c"])}]
    stats = {"a": {"parameters": 700e9, "active_parameters": 40e9, "open_weights": "Yes",
                   "publication_date": "2024-12-26", "training_hardware": "NVIDIA H800 SXM5"}}
    out = find_disagreements(models, stats, CHIPS)
    assert [d["field"] for d in out] == ["params_total", "params_active", "weights",
                                        "release_date", "trained_on"]
    assert out[0] == {"id": "a", "field": "params_total", "entered": 671, "epoch": 700.0}


def test_a_value_missing_on_either_side_is_not_a_disagreement():
    models = [{"id": "a", "params_total": block(None), "params_active": block(37)}]
    stats = {"a": {"parameters": 700e9, "active_parameters": None,
                   "training_hardware": "NVIDIA H800 SXM5"}}
    assert find_disagreements(models, stats, CHIPS) == []
