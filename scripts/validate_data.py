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

Cross-repo: accelerator maker_id values are resolved against the design-firm
list china-semicon publishes. That check needs the network; --offline skips it,
and only it. Any other argument is rejected rather than ignored.

Run from the repo root:
    .venv/bin/python scripts/validate_data.py [--offline]
Exit code 0 = clean (warnings may still print), 1 = errors found.
"""

import functools
import json
import math
import os
import re
import sys
from datetime import date
from pathlib import Path

import requests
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
# What a map point is. A reader takes a dot over a city for the building, so the
# entry has to say which of these it is, and `precision_note` has to say what the
# sources gave and where the coordinate came from. One enum serves factories.yml,
# labs.yml and the clusters in hubs.yml, because a shared vocabulary three layers
# read differently would be worse than three separate ones.
#
# The first four run coarse to fine and answer "how closely does this point locate
# the thing?". `partial` answers a different question, and was added for the hub
# clusters (in data/energy.yml until January 2027, now data/hubs.yml):
# an NDRC approval letter defines a data centre cluster's starting area as several
# separate named places — 怀来县、张北县、宣化区 for Zhangjiakou, eighty kilometres
# apart — and no single dot is the cluster. For such a point the headline caveat is
# not how precise it is but how much of the object it leaves out, which none of the
# four says. The note then records what the located feature is and which places the
# letter names beside it. Nothing stops another layer using `partial`; today only
# hubs.yml does.
# Query: grep -c 'precision: "partial"' data/*.yml
LOCATION_PRECISION = {"city", "district", "street", "facility", "partial"}
HF_REPO = re.compile(r"[\w.-]+/[\w.-]+")
# A claim in these grades is printed in the claimant's voice, so it must name one
CLAIMANT_GRADES = {"operator", "press"}
INVESTMENT_BASIS = {"planned", "committed", "spent"}
# What a money figure covers. Only a `site` figure is a figure for the facility this
# entry describes, so only `site` figures enter the headline investment totals. The
# three values are the three kinds of figure the sources actually publish: a whole-site
# figure, a figure for one build phase, and one contractor's award. A figure with no
# scope is an error rather than a default, because every default here is wrong in one
# direction: defaulting to `site` would promote a part to a whole, and defaulting the
# other way would silently drop a site figure out of the totals.
INVESTMENT_SCOPE = {"site", "phase", "contract"}
# Wording printed before a figure, as in "at least 25,000 PFLOPS"
QUALIFIER = {"about", "at least", "more than", "up to", "as low as", "below"}
FUNDING_SOURCE = {"Central Govt", "Local Govt", "Private", "Foreign", "Not disclosed"}

# Entry grade = the weakest grade among these. power and utilisation are
# excluded on purpose: both are near-always inferred or press, so including
# them would drive every badge to the same grade.
FACTORY_KEY_FACTS = ["status", "compute", "accelerators", "investment"]
ACCELERATOR_KEY_FACTS = ["specs", "fabrication", "mass_production_date"]
# These two were written first in R/helpers.R, from spec section 6, before any Python
# counterpart existed. The lists here are copied from there unchanged; a testthat test
# compares the two files and fails on any drift.
MODEL_KEY_FACTS = ["weights", "params_total", "trained_on", "release_date"]
LAB_KEY_FACTS = ["funding", "valuation", "compute_disclosed"]
APPLICATION_KEY_FACTS = ["claimed_effect"]

# ---- accelerators.yml allowed values ----
# section_title is read by the page generator, so a mistyped key must not pass
EXPORT_CONTROL_KEYS = {"value", "evidence_grade", "claimant", "note", "inference_note",
                       "section_title"}
ACCELERATOR_ORIGIN = {"Domestic", "Foreign"}
ACCELERATOR_WORKLOAD = {"Training", "Inference", "Both", "Edge", "Automotive"}
FOUNDRY = {"SMIC", "TSMC", "Samsung", "unknown"}
# Foreign makers are tracked by name because they are outside china-semicon's
# design.yml, which covers Chinese firms only.
FOREIGN_MAKERS = {"Nvidia", "AMD"}

# ---- labs.yml allowed values ----
LAB_CATEGORY = {"Independent Lab", "Tech-Giant Programme", "Industry Incumbent",
                "Academic/Institute"}
LAB_LISTING_STATUS = {"Private", "Listed", "Subsidiary of a listed parent", "Not disclosed"}

# ---- models.yml allowed values ----
MODEL_WEIGHTS = {"Open", "Open-with-restrictions", "Closed"}
MODEL_ARCHITECTURE = {"Dense", "MoE", "Hybrid"}
MODEL_MODALITY = {"Text", "Code", "Vision-Language", "Image Generation", "Audio",
                  "Video", "Omni-modal"}
DISTRIBUTION_CHANNEL = {"Hugging Face", "ModelScope", "GitHub", "API", "Web app"}

# ---- applications.yml allowed values ----
# The domain vocabulary is NOT defined here. It lives in the `sectors` block of
# data/applications.yml, because applications.qmd groups the page by it and a
# second copy in R would drift from this one. validate_applications reads the
# block and fills this in before checking any entry; it stays empty otherwise so
# that a missing block fails loudly rather than silently passing everything.
APPLICATION_SECTOR: set = set()

# ---- policy.yml allowed values ----
# The layers of the frame an instrument can act on. policy.yml is supporting data,
# so "policy" is not itself a layer.
POLICY_LAYERS = {"energy", "accelerators", "factories", "models", "applications"}

# china-semicon publishes its design-firm list as part of its site build. The file
# is gitignored in that repo, so the published site is the only place to read it.
DESIGN_FIRMS_URL = "https://fabs-china.pranaykotas.com/downloads/design-firms.json"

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

# India's official boundary, the same file every map on this site uses to clip
# China's polygon (load_boundaries() in R/helpers.R). A marker is not a polygon:
# without this test an entry in Aksai Chin or Arunachal Pradesh would clear the
# bounding box above and draw a Chinese marker inside India. A bounding box
# cannot stand in for the boundary — along the Ladakh frontier it either leaks
# (southern Aksai Chin reaches 33.27 N, Shaksgam 36.3 N) or swallows places
# China administers east of the line (Zedang, Cona, Mainling, Medog), so the
# test is point-in-polygon against the boundary itself.
INDIA_GEOJSON = Path(__file__).resolve().parent.parent / "data/shp/datameet/india-composite.geojson"


@functools.lru_cache(maxsize=1)
def india_polygons() -> list:
    """Every ring of India's official boundary, as [polygon][ring][point] lists."""
    out = []
    for feature in json.loads(INDIA_GEOJSON.read_text(encoding="utf-8"))["features"]:
        geometry = feature["geometry"]
        if geometry["type"] == "Polygon":
            out.append(geometry["coordinates"])
        else:
            out += geometry["coordinates"]
    return out


def in_india(lat: float, lon: float) -> bool:
    """Ray-casting test against India's official boundary."""
    for poly in india_polygons():
        inside = False
        for ring in poly:
            for (x1, y1, *_), (x2, y2, *_) in zip(ring, ring[1:] + ring[:1]):
                if (y1 > lat) != (y2 > lat) and lon < (x2 - x1) * (lat - y1) / (y2 - y1) + x1:
                    inside = not inside
        if inside:
            return True
    return False

errors: list[str] = []
warnings: list[str] = []


def err(label: str, msg: str) -> None:
    errors.append(f"{label}: {msg}")


def warn(label: str, msg: str) -> None:
    warnings.append(f"{label}: {msg}")


# Keys that describe a claim without stating one
GRADE_METADATA = ["evidence_grade", "inference_note", "claimant", "note"]

# Keys that describe another key's figure rather than state one of their own. A
# block holding nothing but these states nothing, whatever they say: a compute
# block of {claimed_flops_p: null, precision: unspecified} is an empty claim and
# must not contribute its grade to the entry grade. `no_figure_reason` is one of
# these: it says why a figure is absent from the field, which is a statement about
# the sources and not a figure, so it neither fills the field nor grades the entry.
FIGURE_ANNOTATIONS = ["precision", "qualifier", "pue_qualifier", "no_figure_reason",
                      "carrying_capacity_qualifier"]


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


def check_location_precision(label: str, loc: dict | None) -> None:
    """A map point has to say what it is, and where it came from.

    A dot drawn over a prefecture centroid reads as the building. The enum says
    which the point is; the note is required on every entry, including a centroid,
    because "no source gives an address" is a claim about the sources and has to be
    written down rather than inferred from a missing field.
    """
    if not loc:
        return
    precision = loc.get("precision")
    if precision is None:
        err(label, "location.precision is missing — say what the point is "
                   f"({sorted(LOCATION_PRECISION)})")
    else:
        check_enum(label, "location.precision", precision, LOCATION_PRECISION)
    note = loc.get("precision_note")
    if not isinstance(note, str) or not note.strip():
        err(label, "location.precision_note is missing — state the closest a cited "
                   "source places the site and where the coordinate came from")


# ---- When two pins collide ----
#
# Exact equality was the wrong test and passed a real defect. The Gui'an data centre
# cluster sits at (26.4687897, 106.4830925) and guian-guizhou-hub-centre at
# (26.46879, 106.48309): different numbers, 0.25 m apart, and perfectly superimposed
# at every zoom the maps allow. Two pins collide when the map cannot separate them,
# which is a question about metres and pixels, not about decimal places. Exact
# equality is the zero-distance special case of that, not the rule.
#
# The numbers below are not written here. config/map-geometry.yml holds them, and
# R/helpers.R reads the same file, so the validator and the renderer cannot hold
# different ideas of how big a pin is or how far the map zooms. They were written
# twice, once per language, with a test that grepped this file for R's values: that
# proved they matched, it did not stop them diverging. There is no fallback default
# — a missing or malformed file stops the validator, because quietly checking a
# different map from the one the site draws is the failure this guard exists to stop.
MAP_GEOMETRY_PATH = Path(__file__).resolve().parent.parent / "config/map-geometry.yml"


def _read_map_geometry(path: Path = MAP_GEOMETRY_PATH) -> dict:
    """Load the map's dimensions, or stop. A partial file is as bad as none."""
    try:
        with open(path, encoding="utf-8") as fh:
            cfg = yaml.safe_load(fh)
    except FileNotFoundError:
        raise SystemExit(
            f"Map geometry config not found at {path}. scripts/validate_data.py will "
            "not guess the map's dimensions; restore config/map-geometry.yml.")
    except yaml.YAMLError as exc:
        raise SystemExit(f"{path} is not valid YAML: {exc}")
    if not isinstance(cfg, dict):
        raise SystemExit(f"{path} is malformed: expected a mapping at the top level.")
    for section, key in (("zoom", "min"), ("zoom", "max"),
                         ("web_mercator", "tile_size_px"),
                         ("web_mercator", "earth_circumference_m"),
                         ("marker_radius_px", "labs"),
                         ("marker_radius_px", "hubs"),
                         ("marker_radius_px", "landing"),
                         ("factory_marker_radius_px", "base"),
                         ("factory_marker_radius_px", "scale"),
                         ("factory_marker_radius_px", "cancelled")):
        value = (cfg.get(section) or {}).get(key) if isinstance(cfg.get(section), dict) else None
        if not isinstance(value, (int, float)) or isinstance(value, bool) or value <= 0:
            raise SystemExit(f"{path} is malformed: {section}.{key} must be a single "
                             "positive number.")
    return cfg


MAP_GEOMETRY = _read_map_geometry()
# Web Mercator resolution, which is what Leaflet draws in: the equatorial
# circumference over one tile's pixels, narrowed by latitude.
EARTH_CIRCUMFERENCE_M = MAP_GEOMETRY["web_mercator"]["earth_circumference_m"]
TILE_SIZE_PX = MAP_GEOMETRY["web_mercator"]["tile_size_px"]
# tracker_map()'s ceiling in R/helpers.R, from the same file.
MAP_MAX_ZOOM = MAP_GEOMETRY["zoom"]["max"]
# The radius each map draws, in pixels. Two circles are separately clickable only
# where their centres are further apart than the sum of their radii, so a map that
# draws bigger circles needs more metres between two correct coordinates. The labs,
# energy and landing maps draw a fixed circle, which their pages take from the same
# config through map_radius_px(). The factories map sizes its circles by claimed
# compute, so the figure its pairs are held to is the largest its scale can reach —
# base + scale — because either entry in a pair may be the largest site on the map.
MARKER_RADIUS_PX = dict(MAP_GEOMETRY["marker_radius_px"])
MARKER_RADIUS_PX["factories"] = (MAP_GEOMETRY["factory_marker_radius_px"]["base"]
                                 + MAP_GEOMETRY["factory_marker_radius_px"]["scale"])
# A caller that names no map gets the largest radius any map draws, so forgetting the
# argument is conservative rather than permissive.
DEFAULT_RADIUS_PX = max(MARKER_RADIUS_PX.values())


def metres_per_pixel(lat: float, zoom: int = MAP_MAX_ZOOM) -> float:
    """Ground distance one screen pixel covers at this latitude and zoom."""
    return (EARTH_CIRCUMFERENCE_M * math.cos(math.radians(lat))
            / (TILE_SIZE_PX * 2 ** zoom))


def min_separation_m(lat: float, radius_px: int = DEFAULT_RADIUS_PX) -> float:
    """How far apart two pins of this radius must be to be separately clickable."""
    return 2 * radius_px * metres_per_pixel(lat)


def great_circle_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Distance between two points on the sphere, in metres."""
    radius = EARTH_CIRCUMFERENCE_M / (2 * math.pi)
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = p2 - p1
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * radius * math.asin(min(1.0, math.sqrt(a)))


def colliding_pairs(points: list, radius_px: int = DEFAULT_RADIUS_PX) -> list:
    """Every pair of (name, lat, lon) too close to be separately clickable.

    Returns (name_a, name_b, distance_m, needed_m), the later point named second, so
    a caller can report the pin that was drawn over an existing one.
    """
    out = []
    for i, (name_b, lat_b, lon_b) in enumerate(points):
        for name_a, lat_a, lon_a in points[:i]:
            gap = great_circle_m(lat_a, lon_a, lat_b, lon_b)
            needed = min_separation_m((lat_a + lat_b) / 2, radius_px)
            if gap < needed:
                out.append((name_a, name_b, gap, needed))
    return out


def numeric_points(points: list) -> list:
    """(name, location) pairs reduced to (name, lat, lon), dropping what cannot be drawn."""
    out = []
    for name, loc in points:
        loc = loc or {}
        lat, lon = loc.get("lat"), loc.get("lon")
        if isinstance(lat, (int, float)) and isinstance(lon, (int, float)):
            out.append((str(name), lat, lon))
    return out


def check_distinct_coords(entries: list, path: str, radius_px: int | None = None) -> None:
    """Two entries may not sit close enough together to render as one pin.

    Stacked pins are unreachable: the one underneath cannot be clicked at any zoom,
    so its popup and its profile link are gone from the map however correct the
    markup is. The fix is a better-sourced coordinate or, failing that, an entry that
    says in its precision_note why it cannot have one — never a nudge, which would
    put a figure in the data that no source supports.
    """
    check_distinct_points([(e.get("id"), e.get("location")) for e in entries], path,
                          radius_px)


def check_distinct_points(points: list, path: str,
                          radius_px: int | None = None) -> None:
    """The same rule over any list of (name, location) pairs.

Kept for the layers that still stack pins. The hub clusters it was written for
    are no longer drawn, so today only factories.yml and labs.yml reach it.
    """
    if radius_px is None:
        radius_px = MARKER_RADIUS_PX.get(path, DEFAULT_RADIUS_PX)
    for first, name, gap, needed in colliding_pairs(numeric_points(points), radius_px):
        err(f"{path}/{name}",
            f"sits {gap:.2f} m from '{first}', which is closer than the {needed:.0f} m "
            f"two {radius_px} px pins need at zoom {MAP_MAX_ZOOM} to be separately "
            "clickable — one pin is drawn over the other and the one underneath is "
            "unclickable at every zoom the map allows. Source a closer coordinate for "
            "one of them; never nudge a point to separate them.")


def check_offshore_exclusions(label: str, loc: dict | None) -> None:
    """Reject coordinates that clear the bounding box but must not be plotted."""
    if not loc:
        return
    lat, lon = loc.get("lat"), loc.get("lon")
    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        return
    for place, ((la0, la1), (lo0, lo1)) in OFFSHORE_BOXES.items():
        if la0 <= lat <= la1 and lo0 <= lon <= lo1:
            err(label, f"coordinates ({lat}, {lon}) fall in {place}, not mainland China")
    if in_india(lat, lon):
        err(label, f"coordinates ({lat}, {lon}) fall inside India's official boundary")


def check_enum(label: str, field: str, value, allowed: set) -> None:
    # A nested list or mapping where a scalar belongs is a data error like any other,
    # and `value not in allowed` raises TypeError on one because a set membership test
    # hashes its operand. A validator that dies on malformed input reports nothing
    # about the rest of the file, which is the opposite of its job.
    if isinstance(value, (list, dict, set)):
        err(label, f"{field} must be a single value, not {type(value).__name__}: {value!r}")
        return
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
        if "author" in s and not str(s.get("author") or "").strip():
            err(label, f"sources[{i}].author is present but empty")
        # Epoch AI's own citation for a report begins with the author; its dataset is
        # cited as a work of the organisation. R/helpers.R stops the export without
        # one, so catching it here keeps the failure in the validator.
        if "epoch.ai/publications/" in url and not str(s.get("author") or "").strip():
            err(label, f"sources[{i}] is an Epoch AI publication and names no author — "
                       "Epoch cites a report by its author, and CC BY requires it")
        # Date optional (undated company pages); must parse when given
        check_date(label, f"sources[{i}].date", s.get("date"))


def load_dataset(path: str, key: str) -> list:
    """Read one data file and return its top-level entry list.

    An empty file is an empty list. A file with content but no `key` is an error:
    entries under a mistyped key would otherwise vanish from the site unnoticed.
    """
    raw = yaml.safe_load(open(path, encoding="utf-8"))
    if not raw:
        return []
    if not isinstance(raw, dict) or key not in raw:
        message = f"no top-level '{key}' key, so nothing in the file is read"
        if f"{path}: {message}" not in errors:     # main() reads each file twice
            err(path, message)
        return []
    return raw[key] or []


def read_sibling_block(path: str, key: str):
    """A mapping stored alongside a dataset's entry list, such as applications.yml's
    miit_register. Its absence is not an error: the page generator treats the block as
    optional, so load_dataset's missing-key error would stop a build the site survives.
    """
    with open(path, encoding="utf-8") as handle:
        raw = yaml.safe_load(handle)
    return raw.get(key) if isinstance(raw, dict) else None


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
    check_block_keys(label, field, block)
    # A block that states nothing has nobody to credit. A claimant on one reads on the
    # page and in the exports as "<claimant> reported <value>" over a value the claimant
    # never gave: that is how TMTPOST was briefly credited with a mass-production date it
    # had explicitly not published, and how TrendForce shipped in two download files as
    # the source of a Siyuan 590 specification Cambricon has never published.
    # The test is states_nothing(), not `value is None`, so it covers both block shapes:
    # the `value` idiom and a named-key block (specs, compute) whose every figure is
    # empty. A block with one figure present and another null still states something and
    # is untouched. This runs for every graded block in every dataset.
    nothing_stated = states_nothing(block)
    if nothing_stated and str(block.get("claimant") or "").strip():
        err(label, f"{field} states nothing but {field}.claimant names "
                   f"'{block['claimant']}' — a block that states nothing credits nobody "
                   "with anything; put what the source does say in the note")
    grade = block.get("evidence_grade")
    if grade not in EVIDENCE_GRADES:
        err(label, f"{field}.evidence_grade '{grade}' not one of: {', '.join(GRADE_ORDER)}")
        return
    if grade == "inferred" and not str(block.get("inference_note") or "").strip():
        err(label, f"{field}.evidence_grade is 'inferred' but there is no inference_note")
    # A block that states nothing has no claim to attribute, so it needs no claimant.
    # The same test governs both halves of the rule: what may not name a claimant is
    # exactly what is not required to.
    if grade in CLAIMANT_GRADES and not nothing_stated and not str(block.get("claimant") or "").strip():
        err(label, f"{field}.evidence_grade is '{grade}' but there is no claimant")


# ---- Unknown keys in a graded block ----
# Three times a new schema field reached the renderer without the validator knowing
# it: `claimant`, `investment.basis` with its qualifier pair, and
# `export_control_status.section_title`. A typo in any of them fails silently (the
# renderer reads the correctly spelt key, finds nothing, and prints a default) or
# crashes the render. The list below is the whole schema of every graded block in
# every dataset: the keys that state something, on top of GRADE_METADATA, which
# every block may carry. A block whose field name is not listed is an error, so a
# new graded field cannot reach a page without being declared here first.
GRADED_BLOCK_KEYS = {
    # energy.yml — national_supply, the IEA's modelled mix. Every figure is a
    # percentage or a TWh total with the wording its source qualifies it by.
    "mix.coal_pct": {"value", "qualifier"},
    "mix.renewables_pct": {"value", "qualifier"},
    "mix.nuclear_pct": {"value", "qualifier"},
    "mix.gas_pct": {"value", "qualifier", "note"},
    "share_of_global_consumption_pct": {"value", "qualifier", "note"},
    "consumption_twh": {"value", "qualifier", "note", "inference_note"},
    # factories.yml
    "status": {"value"},
    "compute": {"claimed_flops_p", "precision", "qualifier", "no_figure_reason",
                "carrying_capacity_flops_p", "carrying_capacity_qualifier"},
    "accelerators": {"sku_id", "count"},
    "power": {"capacity_mw", "pue", "pue_qualifier"},
    "investment": {"total_rmb_100m", "total_usd_million", "source", "basis", "scope"},
    "utilisation": {"state"},
    # accelerators.yml
    "specs": {"peak_flops_p", "precision", "qualifier", "sparsity_enabled", "memory_gb",
              "memory_type", "memory_qualifier", "interconnect", "power_w", "as_announced"},
    "fabrication": {"foundry", "node"},
    "mass_production_date": {"value"},
    "export_control_status": {"value", "section_title"},
    # models.yml
    "release_date": {"value"},
    "weights": {"value", "licence", "licence_url"},
    "params_total": {"value"},
    "params_active": {"value"},
    "trained_on": {"value", "unresolved_origins"},
    "benchmark_claims": {"benchmark", "metric", "score"},
    # labs.yml
    "funding": {"value", "usd_million", "rmb_100m", "round", "as_of"},
    "valuation": {"value", "usd_million", "rmb_100m", "as_of"},
    "compute_disclosed": {"value", "accelerators", "factories"},
    "headcount": {"value", "as_of"},
    # applications.yml
    "claimed_effect": {"value", "as_of", "checkable_by"},
    "designated_total": {"value"},
    # hubs.yml
    "designation": {"value"},
    "role": {"value"},
    "targets": {"pue_max", "pue_qualifier", "rack_utilisation_min_pct"},
    # energy.yml
    "generation": {"total_mw", "wind_mw", "solar_mw", "hydro_mw", "nuclear_mw",
                   "thermal_mw", "phase", "capacity_note"},
    "storage": {"power_mw", "energy_mwh", "note"},
    "supply_model": {"value"},
    "emissions_avoided": {"co2_kt_per_year", "standard_coal_kt_per_year", "note"},
    "milestone": {"date", "event_en", "note"},
    # policy.yml
    "summary": {"value"},
}


# Ungraded blocks the page generators and scripts/fetch_model_stats.py read. These
# never reach check_block_keys, because that runs off a grade, so a typo in one of
# them would pass silently into a renderer — the failure the check above exists to
# close, in the one place the check cannot see.
PLAIN_BLOCK_KEYS = {
    "distribution": {"channels", "downloads", "as_of"},
    "location": {"city", "province", "lat", "lon", "precision", "precision_note"},
    # hubs.yml: a hub's data centre clusters, as the approval letter sets them.
    # The cluster, not the hub, carries the coordinate: a hub node is a designation
    # over whole provinces and one dot for it would be a worse lie than no map.
    "clusters": {"name_en", "name_zh", "starting_area_en", "starting_area_zh",
                 "province", "location"},
    # applications.yml: one heading of the MIIT register. A count under a heading is
    # not always the ministry's own: where the notice states only a total, the count
    # can be had by counting the rows the attachment carries under that heading, and
    # that is this tracker's arithmetic. So a direction carries its own grade.
    "directions": {"name_en", "name_zh", "count", "evidence_grade", "inference_note"},
}


def check_plain_keys(label: str, field: str, block) -> None:
    """Reject a key nobody declared for an ungraded block the renderer reads.

    As in check_block_keys, `field` may carry a list index (`clusters[0]`); the
    schema is per block type, so the index is stripped before the lookup.
    """
    if block is None:
        return
    if not isinstance(block, dict):
        err(label, f"{field} '{block}' must be a mapping")
        return
    allowed = PLAIN_BLOCK_KEYS[field.split("[")[0]]
    for key in block:
        if key not in allowed:
            err(label, f"{field} has an unknown key '{key}'; allowed: "
                       f"{', '.join(sorted(allowed))}")


def check_block_keys(label: str, field: str, block: dict) -> None:
    """Reject a key nobody declared for this graded block, and an undeclared block.

    `field` may carry a list index, as in `accelerators[0]`; the schema is per block
    type, not per item, so the index is stripped before the lookup.
    """
    base = field.split("[")[0]
    if base not in GRADED_BLOCK_KEYS:
        err(label, f"{field} is a graded block with no declared key list — add one to "
                   "GRADED_BLOCK_KEYS in scripts/validate_data.py so its keys are checked")
        return
    allowed = GRADED_BLOCK_KEYS[base] | set(GRADE_METADATA)
    for key in block:
        if key not in allowed:
            err(label, f"{field} has an unknown key '{key}'; allowed: "
                       f"{', '.join(sorted(allowed))}")


def check_qualifier(label: str, block: dict | None, field: str, key: str, figure: str) -> None:
    """A qualifier is a known phrase attached to a figure that exists."""
    if not block or block.get(key) is None:
        return
    check_enum(label, f"{field}.{key}", block[key], QUALIFIER)
    if block.get(figure) is None:
        err(label, f"{field}.{key} is set but {field}.{figure} is empty")


def states_nothing(block: dict) -> bool:
    """`value: null`, or, with no `value` key, nothing but the grade, its annotations
    and keys that only describe a figure."""
    if "value" in block:
        return block["value"] is None
    described = set(GRADE_METADATA) | set(FIGURE_ANNOTATIONS)
    return all(v is None for k, v in block.items() if k not in described)


def entry_grade(entry: dict, key_facts: list[str]) -> str | None:
    """The weakest grade carried by the entry's key facts, or None if none carries one.

    A key fact that is absent entirely contributes nothing — it is reported as a
    missing-key-fact warning instead, never silently treated as well evidenced.
    A block that states no value contributes nothing either.
    """
    grades = []
    for field in key_facts:
        value = entry.get(field)
        blocks = value if isinstance(value, list) else [value]
        for block in blocks:
            if (isinstance(block, dict) and block.get("evidence_grade") in EVIDENCE_GRADES
                    and not states_nothing(block)):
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
    check_location_precision(label, f.get("location"))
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
        for key in ("claimed_flops_p", "carrying_capacity_flops_p"):
            flops = compute.get(key)
            if flops is not None and (not isinstance(flops, (int, float)) or flops <= 0):
                err(label, f"compute.{key} '{flops}' must be a positive number")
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
        # A money figure must say what it covers. Without a scope a contractor's award
        # for one phase is indistinguishable from the facility's investment, and the
        # totals would add the two.
        if any(inv.get(k) is not None for k in ("total_rmb_100m", "total_usd_million")) \
                and inv.get("scope") is None:
            err(label, "investment states a figure but no scope — say whether it covers "
                       f"the site, one phase or one contract ({', '.join(sorted(INVESTMENT_SCOPE))})")

    util = f.get("utilisation")
    if util:
        check_enum(label, "utilisation.state", util.get("state"), UTILISATION_STATE)
        check_evidence_grade(label, "utilisation", util)
        if util.get("state") in ("Reported operating", "Reported idle") and not f.get("sources"):
            err(label, "utilisation.state is not 'Unknown' but the entry cites no source")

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

    check_qualifier(label, f.get("compute"), "compute", "qualifier", "claimed_flops_p")
    check_qualifier(label, f.get("compute"), "compute", "carrying_capacity_qualifier",
                    "carrying_capacity_flops_p")
    check_qualifier(label, f.get("power"), "power", "pue_qualifier", "pue")
    basis = (f.get("investment") or {}).get("basis")
    if basis is not None:
        check_enum(label, "investment.basis", basis, INVESTMENT_BASIS)
    scope = (f.get("investment") or {}).get("scope")
    if scope is not None:
        check_enum(label, "investment.scope", scope, INVESTMENT_SCOPE)


def validate_factories(path: str = "data/factories.yml") -> int:
    """Validate every factory entry; returns the entry count, not the error count.

    The task brief specifies an error count. china-semicon's validators all return
    the entry count and main() prints it, so this keeps that convention and the two
    repos stay diffable. Callers read the error count off the module-level `errors`.
    """
    entries = load_dataset(path, "factories")
    check_ids(entries, path)
    check_distinct_coords(entries, "factories", MARKER_RADIUS_PX["factories"])
    for f in entries:
        validate_factory_entry(f)
    return len(entries)


# ---- accelerators.yml ----

def fetch_design_firm_ids(offline: bool = False) -> set[str] | None:
    """The design-firm ids published by china-semicon, or None when offline.

    This is the join that makes the cross-layer graph work: an accelerator's
    maker_id must name a firm in the other tracker. A network failure must stop
    the run rather than hand back an empty set, which would resolve nothing and
    so pass every maker_id silently. Use --offline to skip the check on purpose.
    """
    if offline:
        return None
    try:
        response = requests.get(DESIGN_FIRMS_URL, timeout=30)
        response.raise_for_status()
        payload = response.json()
    except Exception as exc:                                   # noqa: BLE001
        sys.exit(f"Could not read design-firms.json from {DESIGN_FIRMS_URL}: {exc}\n"
                 "maker_id cannot be resolved against china-semicon. Re-run with "
                 "--offline to skip the cross-repo check deliberately.")
    firms = payload.get("design_firms") if isinstance(payload, dict) else payload
    ids = {str(f["id"]) for f in (firms or []) if isinstance(f, dict) and f.get("id")}
    if not ids:
        sys.exit(f"design-firms.json at {DESIGN_FIRMS_URL} parsed but holds no firm ids. "
                 "Treating that as zero firms would pass every maker_id, so this is "
                 "an error, not an empty result.")
    return ids


def check_maker(label: str, a: dict, firm_ids: set[str] | None) -> None:
    """Exactly one maker field is set, and a domestic maker_id resolves upstream.

    firm_ids is None on an offline run: the exactly-one rule still applies, only
    the cross-repo resolution is skipped.
    """
    maker_id, maker_external = a.get("maker_id"), a.get("maker_external")
    if bool(maker_id) == bool(maker_external):
        err(label, "exactly one of maker_id (Chinese firm) and maker_external "
                   f"(foreign maker) must be set; got maker_id={maker_id!r}, "
                   f"maker_external={maker_external!r}")
        return
    if maker_external:
        check_enum(label, "maker_external", maker_external, FOREIGN_MAKERS)
        if a.get("origin") != "Foreign":
            err(label, f"maker_external is set but origin is '{a.get('origin')}', "
                       "not 'Foreign'")
        return
    if a.get("origin") != "Domestic":
        err(label, f"maker_id is set but origin is '{a.get('origin')}', not 'Domestic'")
    if firm_ids is not None and str(maker_id) not in firm_ids:
        err(label, f"maker_id '{maker_id}' does not resolve to a firm in "
                   f"china-semicon's design-firms.json ({DESIGN_FIRMS_URL})")


def validate_accelerator_entry(a: dict, firm_ids: set[str] | None) -> None:
    """Check one accelerator entry. Appends to the module-level errors/warnings."""
    label = f"accelerators/{a.get('id')}"

    if not a.get("name_en"):
        err(label, "name_en is missing")
    if not a.get("maker_name_en"):
        err(label, "maker_name_en is missing — profile pages render it without a lookup")
    check_maker(label, a, firm_ids)
    check_enum(label, "origin", a.get("origin"), ACCELERATOR_ORIGIN)
    check_enum(label, "workload", a.get("workload"), ACCELERATOR_WORKLOAD)
    check_sources(label, a.get("sources"))
    check_date(label, "announced_date", a.get("announced_date"))
    check_date(label, "last_verified", a.get("last_verified"))

    specs = a.get("specs")
    if specs:
        check_evidence_grade(label, "specs", specs)
        check_enum(label, "specs.precision", specs.get("precision") or "unspecified", PRECISION)
        check_qualifier(label, specs, "specs", "qualifier", "peak_flops_p")
        check_qualifier(label, specs, "specs", "memory_qualifier", "memory_gb")
        # as_announced puts ", as announced" in every specs cell on the page, so a
        # string or a 1 must not pass for true: a renderer reading isTRUE() would
        # silently drop the hedge the flag exists to print.
        if specs.get("as_announced") is not None and not isinstance(
                specs.get("as_announced"), bool):
            err(label, f"specs.as_announced '{specs.get('as_announced')}' must be true "
                       "or false")
        for field in ("peak_flops_p", "memory_gb"):
            value = specs.get(field)
            if value is not None and (not isinstance(value, (int, float)) or value <= 0):
                err(label, f"specs.{field} '{value}' must be a positive number")
        # A sparsity-enabled figure is about double the dense figure for the same part,
        # so the two cannot share a field unmarked: a chart would read a sparse H800
        # as twice a dense Ascend. The flag is what a renderer can act on; a note is not.
        if specs.get("peak_flops_p") is not None and not isinstance(
                specs.get("sparsity_enabled"), bool):
            err(label, "specs.peak_flops_p is set but specs.sparsity_enabled is not true "
                       "or false — a figure counting structural sparsity is roughly double "
                       "the dense figure and nothing else in the entry says which it is")

    fabrication = a.get("fabrication")
    if fabrication:
        check_evidence_grade(label, "fabrication", fabrication)
        check_enum(label, "fabrication.foundry", fabrication.get("foundry") or "unknown", FOUNDRY)

    # mass_production_date is a key fact, so like the factory status it is a graded
    # block {value, evidence_grade} rather than a bare date: when a chip entered
    # volume production is nearly always someone's claim, and the claim needs a grade.
    mpd = a.get("mass_production_date")
    if isinstance(mpd, dict):
        check_date(label, "mass_production_date.value", mpd.get("value"))
        check_evidence_grade(label, "mass_production_date", mpd)
    elif mpd is not None:
        err(label, f"mass_production_date '{mpd}' must be a graded block "
                   "{value, evidence_grade}")

    # Not a key fact, but it carries a claim, so it carries a grade.
    control = a.get("export_control_status")
    if isinstance(control, dict):
        check_evidence_grade(label, "export_control_status", control)
        for key in control:
            if key not in EXPORT_CONTROL_KEYS:
                err(label, f"export_control_status has an unknown key '{key}'")
        title = control.get("section_title")
        if title is not None and (not isinstance(title, str) or not title.strip()):
            err(label, f"export_control_status.section_title '{title}' must be a non-empty string")
    elif control is not None:
        err(label, f"export_control_status '{control}' must be a graded block "
                   "{value, evidence_grade}")

    if not (a.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")
    for field in ACCELERATOR_KEY_FACTS:
        if a.get(field) in (None, [], {}):
            warn(label, f"missing key fact '{field}' — entry grade is based on the rest")


def validate_accelerators(path: str = "data/accelerators.yml",
                          firm_ids: set[str] | None = None) -> int:
    """Validate every accelerator entry; returns the entry count, as validate_factories does."""
    entries = load_dataset(path, "accelerators")
    check_ids(entries, path)
    for a in entries:
        validate_accelerator_entry(a, firm_ids)
    return len(entries)


# ---- labs.yml ----

def validate_lab_entry(lab: dict) -> None:
    """Check one lab entry. Appends to the module-level errors/warnings."""
    label = f"labs/{lab.get('id')}"

    if not lab.get("name_en"):
        err(label, "name_en is missing")
    if not lab.get("name_zh"):
        warn(label, "name_zh not yet verified")
    check_enum(label, "category", lab.get("category"), LAB_CATEGORY)
    # Absent means nobody here has sourced it, which is not the same claim as a lab
    # declining to disclose; only a value that is present is checked.
    if lab.get("listing_status") is not None:
        check_enum(label, "listing_status", lab.get("listing_status"), LAB_LISTING_STATUS)
    check_sources(label, lab.get("sources"))
    check_date(label, "last_verified", lab.get("last_verified"))
    check_date(label, "founded", lab.get("founded"))
    # A lab is a point on the same map as a factory, so it is held to the same three
    # rules: the coordinate has to be numeric and inside mainland China, it has to say
    # what it is and where it came from, and no two labs may share it. The last is the
    # live risk in this layer rather than a theoretical one — seven of the twelve labs
    # sit in Beijing and five of those in Haidian, so the next hand edit that reaches
    # for a district centroid stacks two pins without the check.
    check_plain_keys(label, "location", lab.get("location"))
    check_coords(label, lab.get("location"))
    check_location_precision(label, lab.get("location"))

    for field in ("funding", "valuation", "compute_disclosed", "headcount"):
        block = lab.get(field)
        if isinstance(block, dict):
            check_evidence_grade(label, field, block)
            check_date(label, f"{field}.as_of", block.get("as_of"))
            for money in ("usd_million", "rmb_100m"):
                amount = block.get(money)
                if amount is not None and (not isinstance(amount, (int, float)) or amount < 0):
                    err(label, f"{field}.{money} '{amount}' must be a non-negative number")
        elif block is not None:
            err(label, f"{field} '{block}' must be a graded block {{value, evidence_grade}}")

    headcount = (lab.get("headcount") or {}).get("value")
    if headcount is not None and (not isinstance(headcount, int) or headcount <= 0):
        err(label, f"headcount.value '{headcount}' must be a positive integer")

    if not (lab.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")
    for field in LAB_KEY_FACTS:
        if lab.get(field) in (None, [], {}):
            warn(label, f"missing key fact '{field}' — entry grade is based on the rest")


def validate_labs(path: str = "data/labs.yml") -> int:
    """Validate every lab entry; returns the entry count, as validate_factories does."""
    entries = load_dataset(path, "labs")
    check_ids(entries, path)
    check_distinct_coords(entries, "labs", MARKER_RADIUS_PX["labs"])
    for lab in entries:
        validate_lab_entry(lab)
    return len(entries)


# ---- models.yml ----

def _graded_value(block):
    """The value a field states, whether it is bare or a graded block."""
    return block.get("value") if isinstance(block, dict) else block


CJK = r"[\u4e00-\u9fff\u3400-\u4dbf]"


def check_folded_cjk_wraps(path: str) -> None:
    """A folded scalar (>-) must not wrap between two Han characters.

    YAML joins a folded block's wrapped lines with a space. For English that is
    invisible, because English wraps at spaces anyway. For Chinese it inserts a
    space that was never in the text, silently altering a quotation that a page
    then prints. It corrupted a quotation of 严禁借直连变相新增燃煤自备机组 before
    this check existed.

    The test is structural, not textual: it reads the raw file and looks only at
    the wrap points of folded blocks. Checking values instead would be wrong,
    because Chinese prose legitimately carries spaces — bylines (记者 张沛), two
    issuing bodies (国家发展改革委 国家能源局), and the parallel clauses of a
    headline (建设数智新城 做强算力经济) all use one. Nine such spaces are in this
    repo's source titles and every one is correct.

    The fix for a real hit is to re-wrap the block so the break falls at a space
    that is already in the text, or to use a literal block (|-) on one line.
    """
    with open(path, encoding="utf-8") as f:
        lines = f.read().split("\n")
    han_end, han_start = re.compile(CJK + r"$"), re.compile(r"^" + CJK)
    i = 0
    while i < len(lines):
        m = re.match(r"^(\s*)(?:- )?[\w\-]+:\s*>-?\s*$", lines[i])
        if not m:
            i += 1
            continue
        base, j = len(m.group(1)), i + 1
        body = []
        while j < len(lines) and lines[j].strip() and \
                len(lines[j]) - len(lines[j].lstrip()) > base:
            body.append(lines[j].strip())
            j += 1
        for k in range(len(body) - 1):
            if han_end.search(body[k]) and han_start.match(body[k + 1]):
                err(f"{path}:{i + 2 + k}",
                    f"a folded block wraps between two Chinese characters "
                    f"({body[k][-1]!r} / {body[k + 1][0]!r}), which inserts a "
                    f"space that is not in the text — re-wrap the block so the "
                    f"break falls at a space, or use a literal block (|-)")
        i = max(j, i + 1)


def check_not_future(label: str, field: str, value) -> None:
    """A model cannot be released after today. Spec section 9 asks for this by name."""
    if value is None:
        return
    try:
        released = value if isinstance(value, date) else date.fromisoformat(str(value))
    except ValueError:
        return                                   # already reported by check_date
    if released > date.today():
        err(label, f"{field} '{value}' is in the future")


def validate_model_entry(m: dict) -> None:
    """Check one model entry. Appends to the module-level errors/warnings."""
    label = f"models/{m.get('id')}"

    if not m.get("name_en"):
        err(label, "name_en is missing")
    if not m.get("developer_id"):
        err(label, "developer_id is missing — a release with no developer joins nothing")
    check_sources(label, m.get("sources"))
    check_date(label, "last_verified", m.get("last_verified"))
    check_enum(label, "architecture", m.get("architecture") or "Dense", MODEL_ARCHITECTURE)
    check_enum(label, "modality", m.get("modality") or "Text", MODEL_MODALITY)

    # release_date, weights, params_total, params_active and trained_on may each be a
    # bare value or a graded block; the key facts among them carry a grade in practice.
    for field in ("release_date", "weights", "params_total", "params_active", "trained_on"):
        block = m.get(field)
        if isinstance(block, dict):
            check_evidence_grade(label, field, block)

    release = _graded_value(m.get("release_date"))
    check_date(label, "release_date.value", release)
    check_not_future(label, "release_date", release)

    weights = _graded_value(m.get("weights"))
    if weights is not None:
        check_enum(label, "weights.value", weights, MODEL_WEIGHTS)
    if weights in ("Open", "Open-with-restrictions") and not (
            m.get("weights") or {}).get("licence"):
        warn(label, "weights are open but no licence is named")

    for field in ("params_total", "params_active"):
        count = _graded_value(m.get(field))
        if count is not None and (not isinstance(count, (int, float)) or count <= 0):
            err(label, f"{field} '{count}' must be a positive number of billions of parameters")
    total, active = (_graded_value(m.get("params_total")),
                     _graded_value(m.get("params_active")))
    if isinstance(total, (int, float)) and isinstance(active, (int, float)) and active > total:
        err(label, f"params_active '{active}' exceeds params_total '{total}'")

    trained_on = _graded_value(m.get("trained_on"))
    if trained_on is not None and not isinstance(trained_on, list):
        err(label, f"trained_on '{trained_on}' must be a list of accelerator ids")

    # The cadence chart shades a release by the origins its disclosure names, not by
    # the ids that happen to resolve. Where a developer names both a domestic and a
    # foreign part and only one resolves to a SKU, unresolved_origins carries the
    # other, so the shade cannot contradict the developer on the strength of a gap in
    # accelerators.yml. An origin already covered by a resolved id is not recorded
    # twice: that would say the register lacks a part it carries.
    block = m.get("trained_on")
    named = (block or {}).get("unresolved_origins") if isinstance(block, dict) else None
    if named is not None:
        if not isinstance(named, list) or not named:
            err(label, f"trained_on.unresolved_origins '{named}' must be a non-empty list "
                       "of origins")
        else:
            for origin in named:
                check_enum(label, "trained_on.unresolved_origins", origin,
                           ACCELERATOR_ORIGIN)
            if not str((block or {}).get("note") or "").strip():
                err(label, "trained_on.unresolved_origins is set but there is no note "
                           "saying what was named and why it does not resolve")

    # A claimed score is its claimant's claim, never a measurement this tracker made,
    # so every one carries a grade and a claimant. check_evidence_grade enforces the
    # claimant on operator and press; nothing else may grade a leaderboard score.
    for i, claim in enumerate(m.get("benchmark_claims") or []):
        field = f"benchmark_claims[{i}]"
        if not isinstance(claim, dict):
            err(label, f"{field} must be a graded block {{benchmark, score, evidence_grade}}")
            continue
        check_evidence_grade(label, field, claim)
        if not claim.get("benchmark"):
            err(label, f"{field} has no benchmark name")
        if claim.get("score") is None:
            err(label, f"{field} has no score")
        if claim.get("evidence_grade") not in CLAIMANT_GRADES:
            err(label, f"{field}.evidence_grade is "
                       f"'{claim.get('evidence_grade')}'; a benchmark score is always "
                       "someone's claim, so it must be graded operator or press and "
                       "name its claimant")

    check_plain_keys(label, "distribution", m.get("distribution"))
    # check_plain_keys has already reported a non-mapping; reading .get off it here
    # would raise before that message ever printed
    distribution = m.get("distribution") if isinstance(m.get("distribution"), dict) else {}
    for i, channel in enumerate(distribution.get("channels") or []):
        check_enum(label, f"distribution.channels[{i}]", channel, DISTRIBUTION_CHANNEL)
    check_date(label, "distribution.as_of", distribution.get("as_of"))
    downloads = distribution.get("downloads")
    if downloads is not None and (not isinstance(downloads, int) or downloads < 0):
        err(label, f"distribution.downloads '{downloads}' must be a non-negative integer")
    if downloads is not None and distribution.get("as_of") is None:
        err(label, "distribution.downloads is set but distribution.as_of is empty")

    # Epoch AI's exact Model string, or null where Epoch carries no row for the
    # release. An invented string would join to nothing in scripts/fetch_model_stats.py.
    epoch = m.get("epoch_model_name")
    if epoch is not None and (not isinstance(epoch, str) or not epoch.strip()):
        err(label, f"epoch_model_name '{epoch}' must be Epoch AI's exact Model string or null")

    # The other join key for that script: the Hugging Face repository, not its URL
    repo = m.get("hf_repo")
    if repo is not None and not (isinstance(repo, str) and HF_REPO.fullmatch(repo)):
        err(label, f"hf_repo '{repo}' must be 'owner/name' or null")

    if not (m.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")
    for field in MODEL_KEY_FACTS:
        if m.get(field) in (None, [], {}):
            warn(label, f"missing key fact '{field}' — entry grade is based on the rest")


def validate_models(path: str = "data/models.yml") -> int:
    """Validate every model entry; returns the entry count, as validate_factories does."""
    entries = load_dataset(path, "models")
    check_ids(entries, path)
    for m in entries:
        validate_model_entry(m)
    return len(entries)


# ---- hubs.yml ----

def validate_hub_entry(e: dict) -> None:
    """Check one hub entry. Appends to the module-level errors/warnings.

    An entry is a national hub node or a cluster of them, never a power plant, so
    there is no single coordinate and no installed capacity to check. Spec section 6
    names no key facts for this dataset, so no entry grade is derived from it; every
    claim-bearing block still carries its own grade. A hub is supporting data, not a
    layer: the power serving these clusters lives in data/energy.yml.
    """
    label = f"hubs/{e.get('id')}"

    if not e.get("name_en"):
        err(label, "name_en is missing")
    if not e.get("name_zh"):
        warn(label, "name_zh not yet verified")

    provinces = e.get("provinces")
    if not provinces or not isinstance(provinces, list):
        err(label, "provinces is missing — a hub node spans provinces, so it carries a "
                   "list of them rather than one location")
    else:
        for i, province in enumerate(provinces):
            if not isinstance(province, str) or not province.strip():
                err(label, f"provinces[{i}] '{province}' must be a non-empty name")

    for field in ("designation", "role", "targets"):
        block = e.get(field)
        if isinstance(block, dict):
            check_evidence_grade(label, field, block)
        elif block is not None:
            err(label, f"{field} '{block}' must be a graded block {{value, evidence_grade}}")

    clusters = e.get("clusters") or []
    if not clusters:
        warn(label, "no clusters[] — the approval letter for a hub names at least one")
    for i, cluster in enumerate(clusters):
        check_plain_keys(label, f"clusters[{i}]", cluster)
        if not isinstance(cluster, dict):
            continue
        if not cluster.get("name_en"):
            err(label, f"clusters[{i}] has no name_en")
        # The cluster is the mapped object, so it is held to the same rules as a
        # factory and a lab: numeric and inside mainland China, not in an offshore
        # box or inside India's official boundary, and saying what the point is and
        # where the coordinate came from. A cluster with no location at all is
        # allowed and goes unmapped — the approval letter names starting areas that
        # no opened source locates, and an unmapped cluster is better than a dot
        # nobody can stand behind. What is rejected is a half-filled one.
        cluster_label = f"{label}/clusters[{i}]"
        location = cluster.get("location")
        if location is not None:
            check_plain_keys(cluster_label, "location", location)
            check_coords(cluster_label, location)
            check_offshore_exclusions(cluster_label, location)
            check_location_precision(cluster_label, location)

    targets = e.get("targets") or {}
    pue = targets.get("pue_max")
    if pue is not None and not (1.0 <= pue <= 3.0):
        err(label, f"targets.pue_max '{pue}' is outside the plausible 1.0-3.0 range")
    utilisation = targets.get("rack_utilisation_min_pct")
    if utilisation is not None and not (
            isinstance(utilisation, (int, float)) and 0 < utilisation <= 100):
        err(label, f"targets.rack_utilisation_min_pct '{utilisation}' must be a "
                   "percentage above zero")
    if targets.get("pue_qualifier") is not None:
        check_qualifier(label, targets, "targets", "pue_qualifier", "pue_max")

    check_sources(label, e.get("sources"))
    check_date(label, "last_verified", e.get("last_verified"))
    if not (e.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")


def validate_hubs(path: str = "data/hubs.yml") -> int:
    """Validate every hub entry; returns the entry count, as validate_factories does."""
    entries = load_dataset(path, "hubs")
    check_ids(entries, path)
    # Across hubs, not within one: two clusters of different hubs stack as readily
    # as two of the same, and the pin underneath is unclickable either way. This is
    # still checked because hubs.qmd draws these points; what changed in January
    # 2027 is that the landing map no longer does, so a cluster can no longer
    # collide with a factory inside it.
    check_distinct_points(
        [(f"{e.get('id')}:{c.get('name_en')}", c.get("location"))
         for e in entries for c in (e.get("clusters") or []) if isinstance(c, dict)],
        "hubs", MARKER_RADIUS_PX["hubs"])
    for e in entries:
        validate_hub_entry(e)
    return len(entries)



# ---- energy.yml ----

ENERGY_STATUS = {"operating", "partially_operating", "under_construction",
                 "approved", "announced"}
GENERATION_PHASE = {"phase_one", "phase_two", "phase_three", "all_phases"}


def validate_energy_entry(e: dict) -> None:
    """Check one energy entry. Appends to the module-level errors/warnings.

    An entry is a generation project built to supply compute. It carries no
    location on purpose: dispersed wind and solar has no honest point, so these
    never reach a map and no coordinate is checked or accepted here.
    """
    label = f"energy/{e.get('id')}"

    if not e.get("name_en"):
        err(label, "name_en is missing")
    if not e.get("name_zh"):
        warn(label, "name_zh not yet verified")
    if not e.get("developer_en"):
        warn(label, "developer_en is missing — an entry is somebody's project")

    # A coordinate here is always a mistake, never an omission to fill in. A single
    # dot for generation spread across a county would be the lie this file exists to
    # avoid, so the validator refuses one rather than drawing it.
    if e.get("location") is not None:
        err(label, "location is not allowed on an energy entry — generation is "
                   "dispersed and carries no honest point; per-site figures belong "
                   "on the factory entry's power block")

    status = e.get("status")
    if status not in ENERGY_STATUS:
        err(label, f"status '{status}' is not one of {sorted(ENERGY_STATUS)}")

    # The offtaker is what makes an entry an entry: a wind farm near compute is not
    # in this file, a wind farm wired to it is. Something must name what it serves.
    if not e.get("serves_hub") and not (e.get("serves_factories") or []):
        err(label, "neither serves_hub nor serves_factories is set — an entry is "
                   "generation built for a named offtaker, and an entry that serves "
                   "nothing named is a power station, which this file does not track")

    gen = e.get("generation")
    if not isinstance(gen, dict):
        err(label, "generation block is missing")
    else:
        check_evidence_grade(label, "generation", gen)
        total = gen.get("total_mw")
        if not isinstance(total, (int, float)) or total <= 0:
            err(label, f"generation.total_mw '{total}' must be a positive number of MW")
        parts = [gen.get(k) for k in ("wind_mw", "solar_mw", "hydro_mw", "nuclear_mw",
                                      "thermal_mw") if gen.get(k) is not None]
        for key in ("wind_mw", "solar_mw", "hydro_mw", "nuclear_mw", "thermal_mw"):
            v = gen.get(key)
            if v is not None and (not isinstance(v, (int, float)) or v <= 0):
                err(label, f"generation.{key} '{v}' must be a positive number of MW")
        # Chinese sources give capacity in 万千瓦, which is ten MW. A split that does
        # not sum to its own total is the signature of that conversion going wrong
        # somewhere, so it is worth catching even though a source may legitimately
        # round.
        if parts and isinstance(total, (int, float)):
            if abs(sum(parts) - total) > max(1.0, total * 0.02):
                err(label, f"generation: the parts sum to {sum(parts):g} MW but "
                           f"total_mw is {total:g} MW")
        if not gen.get("capacity_note"):
            err(label, "generation.capacity_note is missing — it records the 万千瓦 "
                       "conversion, and 万千瓦 read as MW is a tenfold error")
        phase = gen.get("phase")
        if phase is not None and phase not in GENERATION_PHASE:
            err(label, f"generation.phase '{phase}' is not one of {sorted(GENERATION_PHASE)}")

    planned = e.get("planned_total_mw")
    if planned is not None:
        if not isinstance(planned, (int, float)) or planned <= 0:
            err(label, f"planned_total_mw '{planned}' must be a positive number of MW")
        elif not e.get("planned_total_note"):
            err(label, "planned_total_note is missing — a planned figure needs the "
                       "wording that distinguishes it from what is built")
        elif isinstance(gen, dict) and isinstance(gen.get("total_mw"), (int, float)) \
                and planned < gen["total_mw"]:
            err(label, f"planned_total_mw {planned:g} MW is below the built "
                       f"generation.total_mw {gen['total_mw']:g} MW")

    storage = e.get("storage")
    if isinstance(storage, dict):
        check_evidence_grade(label, "storage", storage)
        power, energy_mwh = storage.get("power_mw"), storage.get("energy_mwh")
        for key, v in (("power_mw", power), ("energy_mwh", energy_mwh)):
            if v is not None and (not isinstance(v, (int, float)) or v <= 0):
                err(label, f"storage.{key} '{v}' must be a positive number")
        if (power is None) != (energy_mwh is None):
            warn(label, "storage states one of power_mw and energy_mwh but not the "
                        "other, so its duration cannot be read")
        if power is None and energy_mwh is None and not storage.get("note"):
            err(label, "storage states no figures and no note saying why")

    for field in ("supply_model", "emissions_avoided"):
        block = e.get(field)
        if isinstance(block, dict):
            check_evidence_grade(label, field, block)
        elif block is not None:
            err(label, f"{field} '{block}' must be a graded block")

    # Generation and demand are different quantities and the sources mix them, so a
    # figure for either must say which it is and never stand in for the other.
    for key, note_key in (("annual_generation_gwh", "annual_generation_note"),
                          ("demand_served_gwh", "demand_served_note")):
        v = e.get(key)
        if v is None:
            continue
        if not isinstance(v, (int, float)) or v <= 0:
            err(label, f"{key} '{v}' must be a positive number of GWh")
        if not e.get(note_key):
            err(label, f"{note_key} is missing — {key} needs the source's own wording, "
                       "because a demand figure and a generation figure read alike and "
                       "are not the same quantity")

    share = e.get("share_of_park_demand_pct")
    if share is not None:
        if not isinstance(share, (int, float)) or not 0 < share <= 100:
            err(label, f"share_of_park_demand_pct '{share}' must be a percentage above zero")
        if not e.get("share_of_park_demand_note"):
            err(label, "share_of_park_demand_note is missing")

    investment = e.get("investment")
    if isinstance(investment, dict):
        check_evidence_grade(label, "investment", investment)
        if investment.get("basis") is not None:
            check_enum(label, "investment.basis", investment["basis"], INVESTMENT_BASIS)
        if investment.get("scope") is None:
            err(label, "investment.scope is missing — it has no default, because "
                       "defaulting either way would promote or drop a figure")
        else:
            check_enum(label, "investment.scope", investment["scope"], INVESTMENT_SCOPE)

    for i, m in enumerate(e.get("milestones") or []):
        m_label = f"{label}/milestones[{i}]"
        if not isinstance(m, dict):
            err(m_label, "must be a mapping")
            continue
        if not m.get("event_en"):
            err(m_label, "event_en is missing")
        check_evidence_grade(m_label, "milestone", m)
        date = m.get("date")
        # A milestone may be known only to the month: 2026-09 for a planned grid
        # connection is what the source says, and padding it to a day would invent
        # precision the source does not carry.
        if not isinstance(date, str) or not re.fullmatch(r"\d{4}(-\d{2}){0,2}", date or ""):
            err(m_label, f"date '{date}' must be YYYY, YYYY-MM or YYYY-MM-DD")

    check_sources(label, e.get("sources"))
    check_date(label, "last_verified", e.get("last_verified"))
    if not (e.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")


def validate_national_supply(block: dict | None) -> None:
    """Check the IEA mix carried alongside the entries in energy.yml.

    This is a modelled national figure, not a project, so it takes no location,
    no capacity and no investment, and it never enters a total. It is the
    denominator the entries sit inside: without it the file reads as a claim that
    Chinese AI runs on wind and solar, which is what its three entries happen to
    be and not what the evidence says.
    """
    if not block:
        return
    label = f"energy/{block.get('id') or 'national_supply'}"

    for field in ("name_en", "publisher_en", "claimant", "baseline", "scenario"):
        if not block.get(field):
            err(label, f"{field} is missing")
    check_date(label, "last_verified", block.get("last_verified"))
    check_sources(label, block.get("sources"))

    # A modelled percentage is never stronger than press: it is analysis, not a
    # figure the operator or a government states about itself.
    def graded_pct(key: str, node) -> None:
        if not isinstance(node, dict):
            err(label, f"{key} must be a graded block {{value, evidence_grade}}")
            return
        check_evidence_grade(label, key, node)
        grade = node.get("evidence_grade")
        if grade not in (None, "press", "inferred"):
            err(label, f"{key}.evidence_grade '{grade}' is too strong for a "
                       f"modelled figure — use press, or inferred with a note")
        v = node.get("value")
        if v is None:
            if not node.get("note"):
                err(label, f"{key} states no value and must say why in a note")
            if node.get("claimant"):
                err(label, f"{key} states no value, so it takes no claimant")
            return
        if not isinstance(v, (int, float)) or not 0 <= v <= 100:
            err(label, f"{key}.value '{v}' must be a percentage between 0 and 100")

    mix = block.get("mix")
    if not isinstance(mix, dict):
        err(label, "mix is missing")
        return
    for key in ("coal_pct", "renewables_pct", "nuclear_pct", "gas_pct"):
        if key not in mix:
            err(label, f"mix.{key} is missing")
        else:
            graded_pct(f"mix.{key}", mix[key])

    # The stated shares must not exceed 100. They need not reach it: the IEA
    # gives gas as a remainder and states no figure for it, so a sum short of
    # 100 is the expected shape and only an overshoot is an error.
    stated = [m.get("value") for m in mix.values()
              if isinstance(m, dict) and isinstance(m.get("value"), (int, float))]
    if sum(stated) > 100:
        err(label, f"mix shares sum to {sum(stated)}%, which is over 100")

    for key in ("share_of_global_consumption_pct", "consumption_twh"):
        if key in block:
            graded_pct(key, block[key]) if key.endswith("_pct") else None

    # A figure this tracker derives must be marked as derived, never attributed
    # to the IEA. The consumption_twh block exists to hold that reasoning with a
    # null value rather than to publish the arithmetic as the IEA's.
    consumption = block.get("consumption_twh")
    if isinstance(consumption, dict) and consumption.get("value") is not None \
            and not consumption.get("inference_note"):
        err(label, "consumption_twh states a value the IEA does not publish — "
                   "give an inference_note or leave it null")


def validate_energy(path: str = "data/energy.yml") -> int:
    """Validate every energy entry; returns the entry count."""
    entries = load_dataset(path, "energy")
    check_ids(entries, path)
    for e in entries:
        validate_energy_entry(e)
    validate_national_supply(read_sibling_block(path, "national_supply"))
    return len(entries)


# ---- applications.yml ----

def validate_application_entry(a: dict) -> None:
    """Check one application entry. Appends to the module-level errors/warnings.

    The effect claimed for a deployment is nearly always claimed by whoever built or
    bought it, so check_evidence_grade's claimant rule does most of the work here.
    """
    label = f"applications/{a.get('id')}"

    if not a.get("name_en"):
        err(label, "name_en is missing")
    if not a.get("name_zh"):
        warn(label, "name_zh not yet verified")
    if a.get("sector") is not None:
        # An empty vocabulary means the `sectors` block is missing, which
        # validate_sectors has already reported once. Checking each entry against
        # nothing would bury that one error under one per entry, all of them
        # reading "not one of: ".
        if APPLICATION_SECTOR:
            check_enum(label, "sector", a.get("sector"), APPLICATION_SECTOR)
    else:
        warn(label, "sector is missing — the page prints 'Not recorded' for it")
    if not a.get("deployed_by_en"):
        warn(label, "deployed_by_en is missing — a deployment with no deployer is an anecdote")

    effect = a.get("claimed_effect")
    if isinstance(effect, dict):
        check_evidence_grade(label, "claimed_effect", effect)
        check_date(label, "claimed_effect.as_of", effect.get("as_of"))
        check_not_future(label, "claimed_effect.as_of", effect.get("as_of"))
        # Almost every effect on this layer is claimed by the party that built or bought
        # the thing, so the grade says who said it and nothing says who could settle it.
        # checkable_by names the record or the body that would: a plant's own fuel
        # accounts, a regulator's return, a ride count. Where nothing could settle the
        # claim, that is itself worth writing down, which is why the field takes prose
        # and not a party name.
        checkable = effect.get("checkable_by")
        if checkable is None:
            if not states_nothing(effect):
                warn(label, "claimed_effect.checkable_by is missing — an effect with no "
                            "stated way to check it reads as a measurement")
        elif not isinstance(checkable, str) or not checkable.strip():
            err(label, f"claimed_effect.checkable_by '{checkable}' must be prose naming "
                       "the record or body that could settle the claim")
    elif effect is not None:
        err(label, f"claimed_effect '{effect}' must be a graded block "
                   "{value, evidence_grade}")

    check_sources(label, a.get("sources"))
    check_date(label, "last_verified", a.get("last_verified"))
    if not (a.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")
    for field in APPLICATION_KEY_FACTS:
        if a.get(field) in (None, [], {}):
            warn(label, f"missing key fact '{field}' — entry grade is based on the rest")


def validate_miit_register(register: dict | None) -> None:
    """Check the register of MIIT-designated cases carried in applications.yml.

    The register is a count of designations. It is not a list of deployments and says
    nothing about what any case achieved, so nothing here is graded operator or press.
    """
    if not register:
        return
    label = f"applications/{register.get('id') or 'miit_register'}"

    for field in ("name_en", "instrument", "issuer_en"):
        if not register.get(field):
            err(label, f"{field} is missing")
    check_date(label, "issued", register.get("issued"))
    check_date(label, "last_verified", register.get("last_verified"))
    check_sources(label, register.get("sources"))

    total = register.get("designated_total")
    if isinstance(total, dict):
        check_evidence_grade(label, "designated_total", total)
        count = total.get("value")
        if count is not None and (not isinstance(count, int) or count <= 0):
            err(label, f"designated_total.value '{count}' must be a positive count")
    elif total is not None:
        err(label, f"designated_total '{total}' must be a graded block "
                   "{value, evidence_grade}")

    counted = []
    for i, direction in enumerate(register.get("directions") or []):
        field = f"directions[{i}]"
        check_plain_keys(label, field, direction)
        if not isinstance(direction, dict):
            continue
        if not direction.get("name_en"):
            err(label, f"{field} has no name_en")
        count = direction.get("count")
        grade = direction.get("evidence_grade")
        note = str(direction.get("inference_note") or "").strip()
        if count is None:
            # The same rule as every graded block: a direction that states no count
            # attributes nothing, so it carries no grade and no derivation either.
            if grade is not None or note:
                err(label, f"{field} states no count but carries an evidence_grade or an "
                           "inference_note — there is nothing to grade or to derive; put "
                           "what the notice and its attachment do give in the register note")
            continue
        if not isinstance(count, int) or count < 0:
            err(label, f"{field}.count '{count}' must be a non-negative count or null, "
                       "which says no count under this heading has been established")
            continue
        counted.append(count)
        if grade not in EVIDENCE_GRADES:
            err(label, f"{field}.evidence_grade '{grade}' not one of: "
                       f"{', '.join(GRADE_ORDER)} — a count under a heading is a claim "
                       "and is graded like any other")
        elif grade == "inferred" and not note:
            err(label, f"{field}.evidence_grade is 'inferred' but there is no "
                       "inference_note stating how the count was arrived at")

    # Where every heading carries a count, the headings must account for the total the
    # notice states. A per-direction breakdown that does not add up to the published
    # total is either a miscount or a reading of a different list, and either way the
    # page would print five numbers that contradict the one above them.
    directions = register.get("directions") or []
    total = register.get("designated_total")
    stated = total.get("value") if isinstance(total, dict) else None
    if directions and len(counted) == len(directions) and isinstance(stated, int):
        if sum(counted) != stated:
            err(label, f"the direction counts sum to {sum(counted)} but designated_total "
                       f"states {stated} — the headings must account for the total")


def validate_sectors(block) -> set:
    """Check the domain vocabulary and return the set of names it allows.

    The block is the single source of the vocabulary for both this validator and
    applications.qmd, so a malformed one has to stop the build rather than quietly
    narrow what entries are allowed to say.
    """
    label = "applications/sectors"
    if not isinstance(block, list) or not block:
        err(label, "the `sectors` block is missing or empty — it is the domain "
                   "vocabulary every entry's sector is checked against, and "
                   "applications.qmd groups the page by it")
        return set()
    names = []
    for i, sector in enumerate(block):
        if not isinstance(sector, dict):
            err(label, f"sectors[{i}] is not a mapping")
            continue
        name = sector.get("name_en")
        if not name:
            err(label, f"sectors[{i}] has no name_en")
            continue
        if name in names:
            err(label, f"'{name}' is listed twice")
        names.append(name)
    return set(names)


def validate_applications(path: str = "data/applications.yml") -> int:
    """Validate every application entry and the register; returns the entry count."""
    global APPLICATION_SECTOR
    APPLICATION_SECTOR = validate_sectors(read_sibling_block(path, "sectors"))
    entries = load_dataset(path, "applications")
    check_ids(entries, path)
    for a in entries:
        validate_application_entry(a)
    validate_miit_register(read_sibling_block(path, "miit_register"))
    return len(entries)


# ---- policy.yml ----

def validate_policy_entry(p: dict) -> None:
    """Check one policy entry. Appends to the module-level errors/warnings."""
    label = f"policy/{p.get('id')}"

    for field in ("name_en", "instrument", "issuer_en"):
        if not p.get(field):
            err(label, f"{field} is missing")
    check_date(label, "issued", p.get("issued"))
    check_date(label, "last_verified", p.get("last_verified"))

    layers = p.get("layers")
    if not layers or not isinstance(layers, list):
        err(label, "layers is missing — an instrument is recorded here because it acts "
                   f"on a layer; one of: {', '.join(sorted(POLICY_LAYERS))}")
    else:
        for i, layer in enumerate(layers):
            check_enum(label, f"layers[{i}]", layer, POLICY_LAYERS)

    summary = p.get("summary")
    if isinstance(summary, dict):
        check_evidence_grade(label, "summary", summary)
    elif summary is not None:
        err(label, f"summary '{summary}' must be a graded block {{value, evidence_grade}}")

    check_sources(label, p.get("sources"))
    if not (p.get("narrative") or {}).get("significance"):
        warn(label, "narrative.significance is missing")


def validate_policy(path: str = "data/policy.yml") -> int:
    """Validate every policy entry; returns the entry count, as validate_factories does."""
    entries = load_dataset(path, "policy")
    check_ids(entries, path)
    for p in entries:
        validate_policy_entry(p)
    return len(entries)


# ---- points shared across layers ----

# Where the combined pins come from. The landing page draws all three layers on one
# canvas; each layer's own validator already rejects a collision inside its file, and
# nothing before this looked across files.
# Query: see tests/test_validate_data.py::test_a_cross_layer_collision_warns
# energy.yml left this tuple in January 2027. Its entries are generation projects
# and carry no coordinate; the clusters that used to supply its pins moved to
# data/hubs.yml and are not drawn. The Gui'an pair this check was written for — a
# cluster and a factory 0.25 m apart, being the same place described twice — cannot
# recur, because only one of the two is now a map object.
MAPPED_LAYERS = ("factories", "labs")


def cross_layer_points(data: dict) -> list:
    """Every point the landing map draws, as (layer, name, lat, lon).

    Both layers carry a `location` on the entry itself. data/energy.yml supplies no
    points at all: generation is dispersed and carries no honest coordinate.
    """
    points = []
    for entry in data.get("factories") or []:
        points.append(("factories", entry.get("id"), entry.get("location")))
    for entry in data.get("labs") or []:
        points.append(("labs", entry.get("id"), entry.get("location")))
    out = []
    for layer, name, loc in points:
        loc = loc or {}
        lat, lon = loc.get("lat"), loc.get("lon")
        if isinstance(lat, (int, float)) and isinstance(lon, (int, float)):
            out.append((layer, name, lat, lon))
    return out


def check_cross_layer_points(data: dict) -> int:
    """Warn where two layers put a pin on the same point. Returns the point count.

    This warns where check_distinct_points errors, and the difference is deliberate.
    Inside one file a shared point means at least one coordinate is wrong or too
    coarse: two data centres are two buildings, two labs are two headquarters, and
    neither pair can honestly occupy one spot. Across files the objects nest. A data
    centre stands inside the cluster that contains it, and where the only feature a
    source gives for the cluster's starting area is the same OpenStreetMap node the
    site is located by, both coordinates are the truthful record of what the sources
    say. The repairs available to a within-file collision — a closer coordinate, or a
    precision_note explaining why there is none — may not exist here, and the two
    that are barred outright (invent precision, nudge a point) stay barred. So this
    cannot be an error.

    It is still a defect on the combined map, where the pin drawn first is
    unclickable at every zoom, which is why it is not silent either. The landing page
    resolves the same collision at render time: it omits the smaller object's pin and
    names it to the reader, so the map never carries a pin nobody can click under a
    caption saying every pin is clickable.
    """
    points = cross_layer_points(data)
    named = [(f"{layer}/{name}", lat, lon) for layer, name, lat, lon in points]
    layer_of = {label: label.split("/", 1)[0] for label, _, _ in named}
    for first, second, gap, needed in colliding_pairs(named, MARKER_RADIUS_PX["landing"]):
        # A collision inside one layer is that layer's own error, already reported
        if layer_of[first] == layer_of[second]:
            continue
        warn(second,
             f"sits {gap:.2f} m from '{first}' in another layer, which is closer than "
             f"the {needed:.0f} m two landing-map pins need at zoom {MAP_MAX_ZOOM} to "
             "be separately clickable. Both are drawn: the map fans a stack apart "
             "when it is clicked, so neither pin is lost. This stays a warning "
             "because two points a quarter of a metre apart usually means one of "
             "them is coarser than its precision claims. If a closer coordinate is "
             "sourceable for either, source it; never nudge a point to separate them.")
    return len(points)


# ---- references between datasets in this repo ----

def validate_internal_refs(data: dict) -> int:
    """Check every id reference between this repo's datasets; returns refs checked.

    `data` maps dataset name to its entry list. A reference into a dataset that is
    not in the mapping is skipped rather than reported: labs.yml, models.yml and
    hubs.yml arrive in later work, and an absent file is not a dead link.
    """
    def ids_in(name: str) -> set | None:
        entries = data.get(name)
        return None if entries is None else {e.get("id") for e in entries}

    accelerator_ids, lab_ids = ids_in("accelerators"), ids_in("labs")
    hub_ids, energy_ids = ids_in("hubs"), ids_in("energy")
    factory_ids = ids_in("factories")
    checked = 0

    for m in data.get("models") or []:
        label = f"models/{m.get('id')}"
        # trained_on is a graded block, so the ids are under its `value`
        if accelerator_ids is not None:
            resolved = []
            for sku in _graded_value(m.get("trained_on")) or []:
                checked += 1
                if sku not in accelerator_ids:
                    err(label, f"trained_on '{sku}' is not an id in accelerators.yml")
                else:
                    resolved.append(sku)
            # An origin a resolved id already carries must not also be listed as
            # unresolved: that would tell the chart the register lacks a part it has.
            origins = {a.get("id"): a.get("origin") for a in data.get("accelerators") or []}
            covered = {origins.get(sku) for sku in resolved}
            block = m.get("trained_on")
            for origin in ((block or {}).get("unresolved_origins") or []
                           if isinstance(block, dict) else []):
                checked += 1
                if origin in covered:
                    err(label, f"trained_on.unresolved_origins lists '{origin}', which "
                               f"{', '.join(sorted(resolved))} already resolves to")
        developer = m.get("developer_id")
        if lab_ids is not None and developer is not None:
            checked += 1
            if developer not in lab_ids:
                err(label, f"developer_id '{developer}' is not an id in labs.yml")

    # A lab's compute_disclosed block links to the parts and sites it is known to use
    for lab in data.get("labs") or []:
        label = f"labs/{lab.get('id')}"
        disclosed = lab.get("compute_disclosed") or {}
        if accelerator_ids is not None:
            for sku in disclosed.get("accelerators") or []:
                checked += 1
                if sku not in accelerator_ids:
                    err(label, f"compute_disclosed.accelerators '{sku}' is not an id in "
                               "accelerators.yml")
        if factory_ids is not None:
            for site in disclosed.get("factories") or []:
                checked += 1
                if site not in factory_ids:
                    err(label, f"compute_disclosed.factories '{site}' is not an id in "
                               "factories.yml")

    for f in data.get("factories") or []:
        label = f"factories/{f.get('id')}"
        if accelerator_ids is not None:
            for i, a in enumerate(f.get("accelerators") or []):
                checked += 1
                if a.get("sku_id") not in accelerator_ids:
                    err(label, f"accelerators[{i}].sku_id '{a.get('sku_id')}' is not an id "
                               "in accelerators.yml")
        hub = f.get("hub")
        if hub_ids is not None and hub is not None:
            checked += 1
            if hub not in hub_ids:
                err(label, f"hub '{hub}' is not an id in hubs.yml")

    # An energy entry says what it supplies. Both ends are checked, because an
    # entry that serves nothing real is generation this tracker has mis-attributed,
    # which is the one way this file can lie while every figure in it stays true.
    for e in data.get("energy") or []:
        label = f"energy/{e.get('id')}"
        serves_hub = e.get("serves_hub")
        if hub_ids is not None and serves_hub is not None:
            checked += 1
            if serves_hub not in hub_ids:
                err(label, f"serves_hub '{serves_hub}' is not an id in hubs.yml")
        if factory_ids is not None:
            for i, fid in enumerate(e.get("serves_factories") or []):
                checked += 1
                if fid not in factory_ids:
                    err(label, f"serves_factories[{i}] '{fid}' is not an id in factories.yml")

    return checked


# Datasets are validated only when their file exists, so the validator stays usable
# while a dataset is being written.
DATASETS = [
    # name, path, validator, whether it needs china-semicon's design-firm ids
    ("factories", "data/factories.yml", validate_factories, False),
    ("accelerators", "data/accelerators.yml", validate_accelerators, True),
    ("labs", "data/labs.yml", validate_labs, False),
    ("models", "data/models.yml", validate_models, False),
    ("energy", "data/energy.yml", validate_energy, False),
    ("hubs", "data/hubs.yml", validate_hubs, False),
    ("applications", "data/applications.yml", validate_applications, False),
    ("policy", "data/policy.yml", validate_policy, False),
]


def main(argv: list[str] | None = None) -> None:
    """Validate every dataset present. argv defaults to the real command line.

    Arguments are parsed by hand rather than with argparse, to keep the dependency
    surface identical to china-semicon's scripts. Unknown arguments are rejected
    rather than ignored: a mistyped --ofline would otherwise go to the network and
    read in CI as a pass of an offline run that never happened.
    """
    args = sys.argv[1:] if argv is None else argv
    unknown = [a for a in args if a != "--offline"]
    if unknown:
        sys.exit(f"Unknown argument(s): {' '.join(unknown)}\n"
                 "Usage: validate_data.py [--offline]")
    offline = "--offline" in args
    counts = {}
    loaded = {}
    for name, path, validator, needs_firm_ids in DATASETS:
        if not os.path.exists(path):
            continue
        if needs_firm_ids:
            counts[name] = validator(path, fetch_design_firm_ids(offline=offline))
        else:
            counts[name] = validator(path)
        loaded[name] = load_dataset(path, name)
        # Raw-source check: the damage is at the wrap point, not in any one field.
        check_folded_cjk_wraps(path)
    validate_internal_refs(loaded)
    n_points = check_cross_layer_points(loaded)
    if counts:
        print("Checked " + ", ".join(f"{n} {k}" for k, n in counts.items()) + ".")
        print(f"Checked {n_points} map points across "
              + ", ".join(k for k in MAPPED_LAYERS if k in loaded)
              + " for collisions between layers.")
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
