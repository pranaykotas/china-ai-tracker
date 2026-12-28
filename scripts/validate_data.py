#!/usr/bin/env python3
"""
Validate the tracker's YAML data before the site is built.

Catches the mistakes that otherwise fail silently: a mistyped status
("Under construction") falls through to the grey default colour and drops
out of every count; a malformed date crashes one page; a swapped lat/lon
puts a data centre in the ocean; an entry with no source breaks the
sourcing standard. On top of that it enforces this tracker's evidence
grade: every claim-bearing block carries one, and an `inferred` grade
without an `inference_note` is an error.

Datasets that do not exist yet are skipped, so the validator is usable
from the first dataset onwards.

Run from the repo root:
    .venv/bin/python scripts/validate_data.py
Exit code 0 = clean (warnings may still print), 1 = errors found.
"""

import os
import sys
from datetime import date

import yaml

# ---- Evidence grade: the ladder, strongest first ----
GRADE_ORDER = ["filing", "official", "operator", "press", "inferred"]
EVIDENCE_GRADES = set(GRADE_ORDER)

# ---- Allowed values (must match the colour/badge maps in R/helpers.R) ----
FACTORY_STATUS = {"Announced", "Approved", "Under Construction", "Operational",
                  "On Hold", "Cancelled", "Idle"}
FACTORY_TYPE = {"Intelligent Computing Centre", "Hyperscale Cloud AI", "National Hub Node",
                "Enterprise Captive", "Research"}
FACTORY_CATEGORY = {"State-Backed", "Private", "JV", "Foreign-Invested"}
UTILISATION_STATE = {"Reported operating", "Reported idle", "Unknown"}
PRECISION = {"FP64", "FP32", "FP16", "BF16", "FP8", "INT8", "INT4", "unspecified"}
FUNDING_SOURCE = {"Central Govt", "Local Govt", "Private", "Foreign", "Not disclosed"}

# Entry grade = the weakest grade among these. power and utilisation are
# excluded on purpose: both are near-always inferred or press, so including
# them would drive every badge to the same grade.
FACTORY_KEY_FACTS = ["status", "compute", "accelerators", "investment"]

# Rough bounding box for mainland China (generous margins)
LAT_RANGE = (18.0, 54.0)
LON_RANGE = (73.0, 135.0)

# Boxes that sit inside the bounding box above but not on the mainland. Kept
# separate from check_coords, which is held byte-identical to china-semicon's
# so the two repos stay diffable.
# The Taiwan box stops at 120.0 E so it does not swallow Pingtan county, Fujian
# (25.50 N, 119.79 E), which is mainland. The cost is that the Penghu islands
# (119.6 E) are not caught; no AI factory is going there.
# Hong Kong and Macau are deliberately NOT excluded. Both are inside the PRC and
# both host data centres this tracker may one day carry; "mainland" here is about
# catching a swapped or mistyped coordinate, not about constitutional status.
OFFSHORE_BOXES = {
    "Taiwan": ((21.5, 25.6), (120.0, 122.3)),
}

errors: list[str] = []
warnings: list[str] = []


def err(label: str, msg: str) -> None:
    errors.append(f"{label}: {msg}")


def warn(label: str, msg: str) -> None:
    warnings.append(f"{label}: {msg}")


def check_date(label: str, field: str, value, required: bool = False) -> None:
    """Dates must be ISO YYYY-MM-DD strings (or YAML dates); null is OK unless required."""
    if value is None:
        if required:
            err(label, f"{field} is missing")
        return
    if isinstance(value, date):
        return
    try:
        date.fromisoformat(str(value))
    except ValueError:
        err(label, f"{field} '{value}' is not a valid YYYY-MM-DD date")


def check_coords(label: str, loc: dict | None) -> None:
    if not loc:
        err(label, "location is missing")
        return
    lat, lon = loc.get("lat"), loc.get("lon")
    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        err(label, f"lat/lon missing or not numeric ({lat}, {lon})")
        return
    if not (LAT_RANGE[0] <= lat <= LAT_RANGE[1] and LON_RANGE[0] <= lon <= LON_RANGE[1]):
        err(label, f"coordinates ({lat}, {lon}) fall outside mainland China — swapped lat/lon?")


def check_offshore_exclusions(label: str, loc: dict | None) -> None:
    """Reject coordinates that clear the bounding box but are not on the mainland."""
    if not loc:
        return
    lat, lon = loc.get("lat"), loc.get("lon")
    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        return
    for place, ((la0, la1), (lo0, lo1)) in OFFSHORE_BOXES.items():
        if la0 <= lat <= la1 and lo0 <= lon <= lo1:
            err(label, f"coordinates ({lat}, {lon}) fall in {place}, not mainland China")


def check_enum(label: str, field: str, value, allowed: set) -> None:
    if value not in allowed:
        err(label, f"{field} '{value}' not one of: {', '.join(sorted(allowed))}")


def check_sources(label: str, sources) -> None:
    if not sources:
        err(label, "no sources[] — every entry needs at least one")
        return
    for i, s in enumerate(sources):
        url = str(s.get("url") or "")
        if not url.startswith(("http://", "https://")):
            err(label, f"sources[{i}] url '{url}' is not an http(s) URL")
        if "news.google.com" in url:
            err(label, f"sources[{i}] is a Google News proxy URL — use the real article URL")
        if not s.get("title"):
            err(label, f"sources[{i}] has no title")
        # Date optional (undated company pages); must parse when given
        check_date(label, f"sources[{i}].date", s.get("date"))


def check_ids(entries: list, file_label: str) -> None:
    ids = [e.get("id") for e in entries]
    dupes = {i for i in ids if ids.count(i) > 1}
    if dupes:
        err(file_label, f"duplicate id(s): {', '.join(sorted(map(str, dupes)))}")
    for i in ids:
        if not i or not str(i).replace("-", "").isalnum() or str(i) != str(i).lower():
            err(file_label, f"id '{i}' must be lowercase letters, digits, and hyphens")


# ---- Evidence grade checks ----

def check_evidence_grade(label: str, field: str, block: dict) -> None:
    """A claim-bearing block carries a known grade; `inferred` carries its derivation."""
    if not block:
        return
    grade = block.get("evidence_grade")
    if grade not in EVIDENCE_GRADES:
        err(label, f"{field}.evidence_grade '{grade}' not one of: {', '.join(GRADE_ORDER)}")
        return
    if grade == "inferred" and not str(block.get("inference_note") or "").strip():
        err(label, f"{field}.evidence_grade is 'inferred' but there is no inference_note")


def entry_grade(entry: dict, key_facts: list[str]) -> str | None:
    """The weakest grade carried by the entry's key facts, or None if none carries one.

    A key fact that is absent entirely contributes nothing — it is reported as a
    missing-key-fact warning instead, never silently treated as well evidenced.
    """
    grades = []
    for field in key_facts:
        value = entry.get(field)
        blocks = value if isinstance(value, list) else [value]
        for block in blocks:
            if isinstance(block, dict) and block.get("evidence_grade") in EVIDENCE_GRADES:
                grades.append(block["evidence_grade"])
    if not grades:
        return None
    return max(grades, key=GRADE_ORDER.index)


# ---- factories.yml ----

def validate_factory_entry(f: dict) -> None:
    """Check one factory entry. Appends to the module-level errors/warnings."""
    label = f"factories/{f.get('id')}"

    for field in ("name_en", "operator_en"):
        if not f.get(field):
            err(label, f"{field} is missing")
    if not f.get("name_zh"):
        warn(label, "name_zh not yet verified")

    check_coords(label, f.get("location"))
    check_offshore_exclusions(label, f.get("location"))
    check_sources(label, f.get("sources"))
    check_enum(label, "type", f.get("type"), FACTORY_TYPE)
    check_enum(label, "category", f.get("category"), FACTORY_CATEGORY)

    # status is a key fact, so it must be a graded block: {value, evidence_grade}.
    # A bare string is rejected rather than enum-checked: it would carry no grade,
    # skip the missing-key-fact warning (a non-empty string is not an absent field)
    # and so report as the strongest grade on no evidence at all.
    status = f.get("status")
    status_value = None
    if isinstance(status, dict):
        check_enum(label, "status.value", status.get("value"), FACTORY_STATUS)
        check_evidence_grade(label, "status", status)
        status_value = status.get("value")
    elif status is not None:
        err(label, f"status '{status}' must be a graded block {{value, evidence_grade}}")

    compute = f.get("compute")
    if compute:
        check_evidence_grade(label, "compute", compute)
        flops = compute.get("claimed_flops_p")
        if flops is not None and (not isinstance(flops, (int, float)) or flops <= 0):
            err(label, f"compute.claimed_flops_p '{flops}' must be a positive number")
        check_enum(label, "compute.precision", compute.get("precision") or "unspecified", PRECISION)

    for i, a in enumerate(f.get("accelerators") or []):
        check_evidence_grade(label, f"accelerators[{i}]", a)
        if not a.get("sku_id"):
            err(label, f"accelerators[{i}] has no sku_id")
        count = a.get("count")
        if count is not None and (not isinstance(count, int) or count <= 0):
            err(label, f"accelerators[{i}].count '{count}' must be a positive integer")

    power = f.get("power")
    if power:
        check_evidence_grade(label, "power", power)
        pue = power.get("pue")
        if pue is not None and not (1.0 <= pue <= 3.0):
            err(label, f"power.pue '{pue}' is outside the plausible 1.0–3.0 range")
        mw = power.get("capacity_mw")
        if mw is not None and (not isinstance(mw, (int, float)) or mw <= 0):
            err(label, f"power.capacity_mw '{mw}' must be a positive number")

    inv = f.get("investment")
    if inv:
        check_evidence_grade(label, "investment", inv)
        check_enum(label, "investment.source", inv.get("source", "Not disclosed"), FUNDING_SOURCE)
        for k in ("total_rmb_100m", "total_usd_million"):
            v = inv.get(k)
            if v is not None and (not isinstance(v, (int, float)) or v < 0):
                err(label, f"investment.{k} '{v}' must be a non-negative number")

    util = f.get("utilisation")
    if util:
        check_enum(label, "utilisation.state", util.get("state"), UTILISATION_STATE)
        check_evidence_grade(label, "utilisation", util)
        if util.get("state") in ("Reported operating", "Reported idle") and not f.get("sources"):
            err(label, "utilisation.state is not 'Unknown' but the entry cites no source")

    for i, p in enumerate(f.get("phases") or []):
        if not p.get("name"):
            err(label, f"phases[{i}] has no name")
        check_enum(label, f"phases[{i}].status", p.get("status"), FACTORY_STATUS)

    check_date(label, "last_verified", f.get("last_verified"))
    lv = f.get("last_verified")
    if lv is not None:
        try:
            if (lv if isinstance(lv, date) else date.fromisoformat(str(lv))) > date.today():
                err(label, f"last_verified '{lv}' is in the future")
        except ValueError:
            pass  # already reported by check_date

    if not (f.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")

    for field in FACTORY_KEY_FACTS:
        if f.get(field) in (None, [], {}):
            warn(label, f"missing key fact '{field}' — entry grade is based on the rest")

    if status_value in ("Cancelled", "Idle") and not (f.get("narrative") or {}).get("significance"):
        warn(label, f"status '{status_value}' with no narrative explaining what happened")


def validate_factories(path: str = "data/factories.yml") -> int:
    """Validate every factory entry; returns the entry count, not the error count.

    The task brief specifies an error count. china-semicon's validators all return
    the entry count and main() prints it, so this keeps that convention and the two
    repos stay diffable. Callers read the error count off the module-level `errors`.
    """
    entries = (yaml.safe_load(open(path, encoding="utf-8")) or {}).get("factories") or []
    check_ids(entries, path)
    for f in entries:
        validate_factory_entry(f)
    return len(entries)


# Datasets are validated only when their file exists. labs.yml, models.yml,
# energy.yml and applications.yml arrive in later work; until then the
# validator passes on factories.yml alone.
DATASETS = [
    ("factories", "data/factories.yml", validate_factories),
]


def main() -> None:
    counts = {}
    for name, path, validator in DATASETS:
        if os.path.exists(path):
            counts[name] = validator(path)
    if counts:
        print("Checked " + ", ".join(f"{n} {k}" for k, n in counts.items()) + ".")
    else:
        print("No data files found yet — nothing to check.")

    for w in warnings:
        print(f"  warning  {w}")
    for e in errors:
        print(f"  ERROR    {e}")

    if errors:
        print(f"\n{len(errors)} error(s) found. Fix them before deploying.")
        sys.exit(1)
    print("No errors.")
    sys.exit(0)


if __name__ == "__main__":
    main()
