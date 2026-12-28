#!/usr/bin/env python3
"""
Fetch model specifications and download counts and write data/model_stats.yml.

Two keyless sources:

  Epoch AI's Notable AI Models CSV, filtered to Chinese organisations and joined
  to data/models.yml on `epoch_model_name` (Epoch's exact Model string);
  Hugging Face's model API, for the repository named in `hf_repo`. Its
  `downloads` figure covers the last 30 days, not all time.

data/models.yml is only read. Where a value entered there differs from Epoch's,
the entered value wins and the difference is printed here and on the model page.

A value the source does not give is written as null, never as zero.

Usage (from the repo root):
  .venv/bin/python scripts/fetch_model_stats.py

data/model_stats.yml is generated: re-run this script rather than editing it.
"""

import csv
import io
import sys
from datetime import date

import requests
import yaml

EPOCH_URL = "https://epoch.ai/data/notable_ai_models.csv"
HF_API = "https://huggingface.co/api/models/"
UA = {"User-Agent": "china-ai-tracker"}
MODELS = "data/models.yml"
ACCELERATORS = "data/accelerators.yml"
OUT = "data/model_stats.yml"


def _text(raw):
    return (raw or "").strip() or None


def _number(raw):
    # A float on purpose: R's yaml package reads an integer above 2^31 as NA
    return float(raw) if _text(raw) else None


def _count(raw):
    return int(float(raw)) if _text(raw) else None


# our key -> (Epoch column, converter)
EPOCH_FIELDS = {
    "publication_date": ("Publication date", _text),
    "parameters": ("Parameters", _number),
    "active_parameters": ("Active parameters", _number),
    "training_compute_flop": ("Training compute (FLOP)", _number),
    "training_hardware": ("Training hardware", _text),
    "hardware_quantity": ("Hardware quantity", _count),
    "open_weights": ("Open model weights?", _text),
    "confidence": ("Confidence", _text),
}


def fetch_epoch_rows(url: str) -> list[dict]:
    """Download Epoch's CSV. A renamed column raises: it would otherwise read as all null."""
    r = requests.get(url, headers=UA, timeout=60)
    r.raise_for_status()
    reader = csv.DictReader(io.StringIO(r.content.decode("utf-8-sig")))
    needed = ["Model", "Country (of organization)"] + [c for c, _ in EPOCH_FIELDS.values()]
    missing = [c for c in needed if c not in (reader.fieldnames or [])]
    if missing:
        raise ValueError(f"Epoch CSV has changed shape; missing column(s): {', '.join(missing)}")
    return list(reader)


def chinese_rows(rows: list[dict]) -> list[dict]:
    """Rows with a China-based organisation; the column lists one country per organisation."""
    return [r for r in rows
            if "China" in [c.strip() for c in (r.get("Country (of organization)") or "").split(",")]]


def join_on_epoch_name(models: list[dict], rows: list[dict]) -> dict[str, dict]:
    """{model id: Epoch figures}, joined on the exact Model string. No fuzzy matching."""
    by_name = {r["Model"]: r for r in rows}
    out = {}
    for m in models:
        row = by_name.get(m.get("epoch_model_name"))
        if row is not None:
            out[m["id"]] = {key: convert(row.get(column))
                            for key, (column, convert) in EPOCH_FIELDS.items()}
    return out


def fetch_hf_downloads(repo_ids: list[str]) -> dict[str, int]:
    """{repo id: downloads in the last 30 days}. A repo that fails is left out, with a warning."""
    out = {}
    for repo in repo_ids:
        try:
            r = requests.get(HF_API + repo, headers=UA, timeout=30)
            r.raise_for_status()
            downloads = r.json().get("downloads")
        except (requests.RequestException, ValueError) as e:
            print(f"  warning  Hugging Face {repo}: {e}", file=sys.stderr)
            continue
        if downloads is None:
            print(f"  warning  Hugging Face {repo}: no download count in the reply", file=sys.stderr)
            continue
        out[repo] = int(downloads)
    return out


def _value(block):
    return block.get("value") if isinstance(block, dict) else block


def find_disagreements(models: list[dict], stats: dict, chip_names: dict) -> list[dict]:
    """Where an entered value and Epoch's both exist and differ.

    chip_names is {accelerator id: name_en}. The rules mirror epoch_differences()
    in R/helpers.R, which prints the same differences on the model pages.
    """
    out = []
    for m in models:
        epoch = stats.get(m["id"]) or {}

        def report(field, entered, theirs):
            out.append({"id": m["id"], "field": field, "entered": entered, "epoch": theirs})

        # models.yml counts in billions, Epoch in single parameters
        for field, key in (("params_total", "parameters"), ("params_active", "active_parameters")):
            entered, theirs = _value(m.get(field)), epoch.get(key)
            if entered is not None and theirs is not None and abs(entered - theirs / 1e9) > 1e-6:
                report(field, entered, theirs / 1e9)

        weights, is_open = _value(m.get("weights")), epoch.get("open_weights")
        if weights and is_open and (weights == "Closed") == (is_open == "Yes"):
            report("weights", weights, f"open weights: {is_open}")

        released, published = _value(m.get("release_date")), epoch.get("publication_date")
        if released and published and str(released) != published:
            report("release_date", str(released), published)

        chips, hardware = _value(m.get("trained_on")), epoch.get("training_hardware")
        if chips and hardware:
            names = [chip_names.get(c, c) for c in chips]
            if (len(hardware.split(",")) != len(names)
                    or any(n.lower() not in hardware.lower() for n in names)):
                report("trained_on", ", ".join(names), hardware)
    return out


def _entries(path: str, key: str) -> list:
    with open(path, encoding="utf-8") as f:
        return (yaml.safe_load(f) or {}).get(key) or []


def write_model_stats(path: str, models_path: str = MODELS) -> None:
    """Fetch both sources and write one block per model. Nothing is written if Epoch fails."""
    models = _entries(models_path, "models")
    rows = chinese_rows(fetch_epoch_rows(EPOCH_URL))
    if not rows:
        raise ValueError("Epoch CSV has no China rows; refusing to overwrite the stats")
    epoch = join_on_epoch_name(models, rows)
    downloads = fetch_hf_downloads([m["hf_repo"] for m in models if m.get("hf_repo")])

    blocks = {}
    for m in models:
        name = m.get("epoch_model_name")
        if name and m["id"] not in epoch:
            print(f"  warning  {m['id']}: no Chinese-organisation Epoch row named '{name}'",
                  file=sys.stderr)
        blocks[m["id"]] = {
            "epoch_row": m["id"] in epoch,
            **{key: epoch.get(m["id"], {}).get(key) for key in EPOCH_FIELDS},
            "hf_repo": m.get("hf_repo"),
            "hf_downloads": downloads.get(m.get("hf_repo")),
        }

    with open(path, "w", encoding="utf-8") as f:
        f.write("# GENERATED by scripts/fetch_model_stats.py. Never hand-edit.\n"
                "# Epoch AI Notable AI Models figures are graded press; hf_downloads is\n"
                "# Hugging Face's own count for the last 30 days. null means not recorded.\n")
        yaml.safe_dump({"as_of": date.today().isoformat(), "models": blocks}, f,
                       sort_keys=False, allow_unicode=True)


def main() -> None:
    write_model_stats(OUT)
    with open(OUT, encoding="utf-8") as f:
        stats = yaml.safe_load(f)["models"]
    matched = sum(b["epoch_row"] for b in stats.values())
    counted = sum(b["hf_downloads"] is not None for b in stats.values())
    print(f"Wrote {OUT}: {len(stats)} models, {matched} joined to Epoch AI, "
          f"{counted} with a Hugging Face count.")
    chip_names = {a["id"]: a["name_en"] for a in _entries(ACCELERATORS, "accelerators")}
    found = find_disagreements(_entries(MODELS, "models"), stats, chip_names)
    print(f"{len(found)} disagreement(s) with hand-entered values (the entered value stands).")
    for d in found:
        print(f"  {d['id']}.{d['field']}: entered {d['entered']}, Epoch AI {d['epoch']}")


if __name__ == "__main__":
    main()
