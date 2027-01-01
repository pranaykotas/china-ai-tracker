#!/usr/bin/env python3
"""
Fortnightly digest agent for the China AI Tracker.

Same structure as china-semicon's scripts/weekly_digest.py:
  1. Python fetches headlines from Google News and Bing News RSS (free, no key)
  2. Claude compares them with the live data/*.yml and writes a digest, with an
     evidence grade on every suggested change (no search tools: cheap, bounded)
  3. The output is written as HTML for the workflow to email
  4. The digest's new-entry section is also filed, as YAML, into candidates.yml —
     the intake backlog, deduplicated against the live data and committed by the
     workflow. The email asks for the work once; the backlog keeps asking until
     the work is done.

Two sections are computed here without Claude: where a hand-entered value and
Epoch AI's differ, and which entries rest on weak or old sources. The workflow
passes in the result of the model statistics refresh.

Run from the repo root:
    ANTHROPIC_API_KEY=... .venv/bin/python scripts/weekly_digest.py
(needs: anthropic markdown googlenewsdecoder==0.2.2, as the workflow installs)
"""

import json
import os
import re
import sys
import time
import xml.etree.ElementTree as ET
from datetime import date, datetime, timezone, timedelta
from email.utils import parsedate_to_datetime
from urllib.parse import parse_qs, quote, quote_plus, urlparse

import requests
import yaml

from fetch_model_stats import find_disagreements

# anthropic, markdown and googlenewsdecoder are imported where they are used, so
# that the query builders can be tested without them.

# ---------------------------------------------------------------------------
# Curated queries: (query, locale) pairs.
#   locale "zh" -> Google News zh-CN (ceid=CN:zh-Hans)
#   locale "en" -> Google News en-US
# Queries for tracked entries are built from the YAML below.
# ---------------------------------------------------------------------------
QUERIES = [
    # New intelligent computing centres: approvals, tenders, commissioning
    ("智算中心 获批 OR 备案 OR 批复", "zh"),
    ("智算中心 开工 OR 投产 OR 上线", "zh"),
    ("智算中心 招标 OR 中标 算力", "zh"),
    ("发改委 智算中心 项目 批复", "zh"),
    ("智算中心 闲置 OR 停建 OR 利用率", "zh"),
    # New model releases
    ("大模型 发布 开源 参数", "zh"),
    ("大模型 技术报告 训练 国产芯片", "zh"),
    ("China new open-weight AI model release", "en"),
    # Chips, policy and export controls
    ("国产AI芯片 发布 OR 量产", "zh"),
    ("工信部 OR 国家数据局 人工智能 算力 通知", "zh"),
    ("Nvidia AMD China AI chip export controls", "en"),
    ("China AI data center compute buildout", "en"),
]

DATASETS = ["factories", "accelerators", "labs", "models", "energy", "applications"]
# hubs.yml is deliberately absent: its entries are NDRC approval letters, which do
# not change, so a staleness sweep over them would report a gap that is not one.

# Datasets a backlog item can belong to. policy.yml is supporting data rather
# than a sixth layer, but a new instrument belongs on the tracker's plate the
# same as a new factory does.
CANDIDATE_DATASETS = DATASETS + ["policy"]

# Where the intake backlog lives. Repo root, deliberately not data/: data/ is
# the site's own sourced record, and commits under data/*.yml are listed on the
# "What Changed" page — backlog churn is not a data change. Nothing in Quarto,
# the validator or the exporters reads this file.
CANDIDATES_PATH = "candidates.yml"


def load_yaml(path: str) -> dict:
    with open(path, encoding="utf-8") as f:
        return yaml.safe_load(f) or {}


def load_datasets() -> dict[str, list]:
    """The six datasets, plus policy.yml, which is supporting data."""
    return {name: load_yaml(f"data/{name}.yml").get(name) or []
            for name in DATASETS + ["policy"]}


def search_name(entry: dict) -> tuple[str, str]:
    """(name, locale): the Chinese name where there is one, without brackets."""
    name, locale = entry.get("name_zh"), "zh"
    if not name:
        name, locale = entry.get("name_en") or "", "en"
    return re.sub(r"\s*[（(](.*?)[）)]", r" \1", name).strip(), locale


def _value(block):
    return block.get("value") if isinstance(block, dict) else block


def build_factory_queries(factories: list[dict]) -> list[tuple[str, str]]:
    """One per factory. Cancelled projects are skipped."""
    return [search_name(f) for f in factories if _value(f.get("status")) != "Cancelled"]


def build_accelerator_queries(accelerators: list[dict]) -> list[tuple[str, str]]:
    """One per chip. A foreign model number (H20) means nothing without its maker."""
    out = []
    for a in accelerators:
        maker = a.get("maker_external")
        if maker:
            out.append((f"{maker} {a.get('name_en')} China", "en"))
        else:
            name, locale = search_name(a)
            out.append((f"{name} 芯片" if locale == "zh" else f"{name} chip", locale))
    return out


def build_lab_queries(labs: list[dict], models: list[dict]) -> list[tuple[str, str]]:
    """One per lab, naming its latest tracked release so that a successor surfaces."""
    out = []
    for lab in labs:
        name, locale = search_name(lab)
        released = [m for m in models if m.get("developer_id") == lab.get("id")]
        latest = max(released, key=lambda m: str(_value(m.get("release_date")) or ""),
                     default=None)
        terms = [name] + ([latest["name_en"]] if latest else [])
        suffix = "大模型 发布 OR 融资" if locale == "zh" else "AI model"
        out.append((f"{' OR '.join(terms)} {suffix}", locale))
    return out


def build_named_queries(entries: list[dict], suffix_zh: str) -> list[tuple[str, str]]:
    """One per energy hub or deployment."""
    out = []
    for e in entries:
        name, locale = search_name(e)
        out.append((f"{name} {suffix_zh}" if locale == "zh" else name, locale))
    return out


def build_auto_queries(data: dict[str, list]) -> list[tuple[str, str]]:
    """Queries from all six datasets, so a new entry is searched without editing this file."""
    queries = (build_factory_queries(data["factories"])
               + build_accelerator_queries(data["accelerators"])
               + build_lab_queries(data["labs"], data["models"])
               + build_named_queries(data["energy"], "绿电")
               + build_named_queries(data["applications"], "应用"))
    return list(dict.fromkeys(queries))


def build_dataset_summary(data: dict[str, list]) -> str:
    """Every entry as it stands, less the fields that do not help spot news."""
    skip = {"name_pinyin", "last_verified"}
    trimmed = {name: [{k: v for k, v in e.items() if k not in skip} for e in entries]
               for name, entries in data.items()}
    return yaml.safe_dump(trimmed, allow_unicode=True, sort_keys=False)


SYNTHESIS_PROMPT = """\
You are the editor of the fortnightly digest of the China AI Tracker, a sourced
reference map of China's AI sector above the silicon layer, maintained at the
Takshashila Institution. Chip fabs and chip design firms belong to a sibling
tracker: leave them out unless the news is about an AI accelerator product.

## Current state of the tracked data

```yaml
{dataset_summary}
```

## Search results from the past fortnight

{search_results}

## Evidence grades, strongest first

- filing: exchange filing, prospectus, audited report, Federal Register
- official: a government body stating a fact it administers
- operator: the operator or developer stating a fact about itself
- press: credible journalism, not traceable to a primary document
- inferred: derived from other figures; needs an inference_note

## Your task

Compare the search results with the current YAML and write the digest. Report
only what CHANGES the YAML. Outlets re-report old events with fresh dates, so
check an entry's existing fields and sources before calling something new.

Use exactly this format:

---

### Likely updates needed

**[Entry name]** (`dataset/id`)
- What changed: 1-2 sentences, in the claimant's voice where the grade is operator or press
- Evidence grade: filing | official | operator | press | inferred, and why
- Source: [URL] (date)
- Suggested YAML edit (candidate: open the source before entering):
  ```yaml
  <changed fields only, each with evidence_grade (and claimant), plus a sources[] entry>
  ```

### Possibly relevant (lower confidence)

Short bullets with a source URL and the evidence grade the claim would carry.

### New entries not yet tracked

New intelligent computing centres and their approvals, new model releases, new
labs, accelerators or deployments. Give the dataset, a source URL and an
evidence grade for each.

### Policy and export controls

New instruments or export-control changes. State an evidence grade for each.
Write "None this fortnight." if there are none.

### Not checked

The ids of tracked entries whose query is marked SEARCH FAILED and that appear
in no section above. Write "None." if no query failed.

### No news

The ids of tracked entries that appear in no section above.

### The intake backlog block

After the "No news" section, outside every section, append one final block
between the marker lines <<<CANDIDATES and CANDIDATES>>>, and nothing after
it. It is machine-read as the tracker's intake backlog and removed from the
emailed digest. In it, list as YAML every item from "New entries not yet
tracked" and every new policy instrument from "Policy and export controls"
that is absent from the current YAML, one item per lead:

<<<CANDIDATES
candidates:
  - dataset: factories
    name_zh: "..."
    name_en: "..."
    why: "one line, in the headline's words"
    evidence_grade: press
    source: "the URL the digest cites for it"
CANDIDATES>>>

---

Rules:
- Every suggested change carries an evidence grade. No exceptions.
- The CANDIDATES block carries only items the search results named and the
  current YAML does not track: an update to a tracked entry is not a lead.
  Write "candidates: []" when there are none.
- dataset in the block is one of: factories, accelerators, labs, models,
  energy, applications, policy.
- Every claim cites a URL from the search results. No invented sources or figures.
- A figure goes into a YAML edit only if it appears verbatim in the headline you
  cite. Otherwise leave that field null.
- Label every suggested edit "candidate: open the source before entering".
- A query marked SEARCH FAILED was not checked. Never list an entry it covers
  under "No news"; list it under "Not checked" instead.
- You see headlines, not articles. Grade by who is making the claim: a press
  report of a filing is "press" until the filing itself has been read.
- operator and press claims name the claimant: the publication or body that
  reported it, never a portal that reposted it.
- inferred claims carry an inference_note.
- A planned investment is not committed or spent: set investment.basis to match.
- Benchmark scores are the claimant's claims, never verified results.
- Today's date: {today}
"""

HTML_TEMPLATE = """\
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
  body {{ font-family: Arial, Helvetica, sans-serif; max-width: 680px; margin: 0 auto;
          padding: 20px; color: #222; line-height: 1.5; }}
  h2   {{ color: #620d3c; border-bottom: 2px solid #620d3c; padding-bottom: 6px; }}
  h3   {{ color: #620d3c; border-bottom: 1px solid #ddd; padding-bottom: 4px; margin-top: 28px; }}
  code {{ background: #f4f4f4; padding: 2px 5px; border-radius: 3px; font-size: 0.88em; }}
  pre  {{ background: #f4f4f4; padding: 12px; border-radius: 6px; overflow-x: auto;
          font-size: 0.85em; border-left: 3px solid #f1a222; }}
  pre code {{ background: none; padding: 0; }}
  a    {{ color: #1565C0; }}
  hr   {{ border: none; border-top: 1px solid #eee; margin: 24px 0; }}
  ul   {{ padding-left: 20px; }}
  li   {{ margin-bottom: 6px; }}
  strong {{ color: #111; }}
  p    {{ margin: 8px 0; }}
</style>
</head>
<body>
<h2>{subject}</h2>
<p><strong>Every suggested edit below is a candidate: open the source before entering it.</strong>
The digest is written from headlines; no article has been read.</p>
{content}
</body>
</html>"""

LOCALE_PARAMS = {
    "zh": "hl=zh-CN&gl=CN&ceid=CN:zh-Hans",
    "en": "hl=en-US&gl=US&ceid=US:en",
}


GN_UA = {
    "User-Agent": (
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Safari/537.36"
    )
}


def decode_google_news_url(url: str) -> str | None:
    """
    Decode the current (2024+) Google News link format. The article id no longer
    embeds the URL, so: fetch the article page for its signature and timestamp,
    then ask Google's batchexecute endpoint for the publisher URL.
    Returns None if anything fails.
    """
    # Primary: googlenewsdecoder (pinned in weekly-digest.yml, as in the India
    # tracker); maintained upstream when Google changes the format again.
    try:
        from googlenewsdecoder import gnewsdecoder
        result = gnewsdecoder(url, interval=1)
        if result.get("success") and str(result.get("decoded_url", "")).startswith("http"):
            return result["decoded_url"]
    except Exception:
        pass
    # Fallback: same mechanism, done directly
    m = re.search(r"news\.google\.com/(?:rss/)?articles/([^?&/]+)", url)
    if not m:
        return None
    aid = m.group(1)
    try:
        page = requests.get(f"https://news.google.com/articles/{aid}", headers=GN_UA, timeout=10).text
        sig = re.search(r'data-n-a-sg="([^"]+)"', page)
        ts = re.search(r'data-n-a-ts="([^"]+)"', page)
        if not (sig and ts):
            return None
        inner = (
            '["garturlreq",[["X","X",["X","X"],null,null,1,1,"US:en",null,1,null,null,null,null,null,0,1],'
            '"X","X",1,[1,1,1],1,1,null,0,0,null,0],"%s",%s,"%s"]' % (aid, ts.group(1), sig.group(1))
        )
        body = "f.req=" + quote(json.dumps([[["Fbv4je", inner, None, "generic"]]]))
        r = requests.post(
            "https://news.google.com/_/DotsSplashUi/data/batchexecute",
            data=body, timeout=10,
            headers={**GN_UA, "Content-Type": "application/x-www-form-urlencoded;charset=UTF-8"},
        )
        payload = json.loads(r.text.split("\n\n", 1)[1])[0][2]
        decoded = json.loads(payload)[1]
        return decoded if decoded.startswith("http") else None
    except Exception:
        return None


BING_MARKETS = {"zh": "zh-HK", "en": "en-US"}  # zh-CN redirects to cn.bing.com (no RSS)


def _rss_items(url: str) -> list:
    """GET an RSS feed and return its <item> elements; retry non-XML replies."""
    for attempt in range(3):
        try:
            resp = requests.get(url, timeout=10, headers={"User-Agent": "Mozilla/5.0"})
            resp.raise_for_status()
            return ET.fromstring(resp.content).findall(".//item")
        except (requests.RequestException, ET.ParseError):
            time.sleep(3 * (attempt + 1))
    raise RuntimeError(f"RSS fetch failed after 3 attempts: {url[:80]}")


def _anchor_terms(query: str) -> list[str]:
    """
    First term group of a query: "中芯北方 OR 中芯南方 OR SN2 增资" -> [中芯北方, 中芯南方, SN2].
    Bing matches OR queries loosely, so its headlines must contain one of these.
    """
    tokens = [t.strip('"()') for t in query.split() if ":" not in t]
    group = tokens[:1]
    i = 1
    while i + 1 < len(tokens) and tokens[i] == "OR":
        group.append(tokens[i + 1])
        i += 2
    return [g.lower() for g in group if g and g != "OR"]


def _bing_items(query: str, locale: str) -> list[tuple[datetime, str, str]]:
    """Bing News RSS, newest first. Links carry the publisher URL in ?url=."""
    anchors = _anchor_terms(query)
    # Bing handles OR loosely; ask it for the firm/topic terms only, newest first
    bing_q = " OR ".join(f'"{t}"' for t in anchors) if anchors else query
    url = (
        f"https://www.bing.com/news/search?q={quote_plus(bing_q)}&format=rss"
        f"&setmkt={BING_MARKETS[locale]}&qft=sortbydate%3d%221%22"
    )
    out = []
    for item in _rss_items(url):
        link = item.findtext("link") or ""
        real = parse_qs(urlparse(link).query).get("url", [link])[0]
        title = (item.findtext("title") or "").strip()
        if anchors and not any(t in title.lower() for t in anchors):
            continue  # off-topic match
        out.append((parsedate_to_datetime(item.findtext("pubDate")), (item.findtext("title") or "").strip(), real))
    return out


def _google_items(query: str, locale: str) -> list[tuple[datetime, str, str]]:
    """Google News RSS. when:15d restricts to recent items (default is relevance-ranked)."""
    q = query if "when:" in query else f"{query} when:15d"
    url = f"https://news.google.com/rss/search?q={quote_plus(q)}&{LOCALE_PARAMS[locale]}"
    out = []
    for item in _rss_items(url):
        out.append((parsedate_to_datetime(item.findtext("pubDate")), (item.findtext("title") or "").strip(),
                    (item.findtext("link") or "").strip()))
    return out


# Daily trading chatter: no information about AI, firms or policy
MARKET_NOISE = re.compile(
    r"主力资金|资金净流|融资融券|融资买入|融券|换手率|ETF|涨停|跌停|盘中|收盘|龙虎榜|股价|市值|"
    r"大宗交易|北向资金|目标价|评级"
)


def fetch_snippets(queries: list[tuple[str, str]], max_results: int = 5) -> tuple[str, int, int]:
    """
    Fetch news for each query from Bing News and Google News RSS (both free,
    no key), keep items from the past 15 days, drop duplicate headlines.
    Google items come first (better topical matching); Bing adds recent
    items with direct publisher URLs. Google links are resolved later, only
    for items the digest cites. Stock-trading chatter is dropped.

    Returns (text, failed, headlines): `failed` counts the queries for which
    both sources raised, which are searches never made rather than quiet ones.
    """
    cutoff = datetime.now(timezone.utc) - timedelta(days=15)
    lines = []
    failed = headlines = 0

    for query, locale in queries:
        lines.append(f"\n### Query: {query} [{locale}]")
        items, errors = [], []
        for source in (_google_items, _bing_items):
            try:
                items += source(query, locale)
            except Exception as e:
                errors.append(f"{source.__name__}: {e}")
        seen, found = set(), 0
        for pub, title, link in items:
            key = re.sub(r"\W+", "", title.split(" - ")[0])[:30]
            if pub < cutoff or key in seen or MARKET_NOISE.search(title):
                continue
            seen.add(key)
            lines.append(f"  - {title} ({pub.strftime('%Y-%m-%d')})")
            lines.append(f"    URL: {link}")
            found += 1
            if found >= max_results:
                break
        headlines += found
        if len(errors) == 2:
            failed += 1
            lines.append(f"  SEARCH FAILED, not checked [errors: {'; '.join(errors)}]")
        elif found == 0:
            lines.append("  (no results in past 15 days)" + (f" [errors: {'; '.join(errors)}]" if errors else ""))
        time.sleep(0.5)

    return "\n".join(lines), failed, headlines


# Above this share of failed queries, no digest is written from what is left
MAX_FAILED_SHARE = 0.25

def to_html(subject: str, digest_md: str) -> str:
    """Convert markdown digest to a styled HTML email body."""
    import markdown

    content = markdown.markdown(
        digest_md,
        extensions=["fenced_code"],
    )
    return HTML_TEMPLATE.format(subject=subject, content=content)


def generate_digest(data: dict[str, list], today: str) -> tuple[str, str | None]:
    """(digest, problem). A problem is printed in the email and fails the run."""
    auto_queries = build_auto_queries(data)
    print(f"  Fetching headlines via Google News + Bing News RSS ({len(QUERIES)} curated "
          f"+ {len(auto_queries)} built from the data)...")
    queries = QUERIES + auto_queries
    search_results, failed, headlines = fetch_snippets(queries)
    searches = f"{failed} of {len(queries)} searches failed on both Google News and Bing News."
    if failed > MAX_FAILED_SHARE * len(queries) or not headlines:
        problem = (f"The news search did not work: {searches} {headlines} headlines came back. "
                   "No entry was checked, so this is not a quiet fortnight.")
        return "", problem

    prompt = SYNTHESIS_PROMPT.format(
        dataset_summary=build_dataset_summary(data),
        search_results=search_results,
        today=today,
    )

    print(f"  Sending to Claude for synthesis (~{len(prompt.split()):,} words)...")
    import anthropic

    client = anthropic.Anthropic(api_key=os.environ["ANTHROPIC_API_KEY"])

    # Streamed so a long digest (every entry must be accounted for) doesn't hit
    # the HTTP timeout. fallbacks="default" re-runs the request on Anthropic's
    # recommended fallback model if a safety classifier declines it.
    with client.beta.messages.stream(
        model="claude-sonnet-5-6",
        # Thinking shares this budget. In china-semicon, effort "high"
        # (then the default) spent all 32k tokens thinking and wrote no digest.
        max_tokens=64000,
        output_config={"effort": "medium"},
        betas=["server-side-fallback-2026-07-01"],
        fallbacks="default",
        messages=[{"role": "user", "content": prompt}],
    ) as stream:
        response = stream.get_final_message()

    note = f"*{searches} Entries they cover were not checked.*\n\n" if failed else ""
    if response.stop_reason == "refusal":
        return note, "The model declined to write this fortnight's digest. Re-run the workflow."

    text_blocks = [b.text for b in response.content if b.type == "text" and b.text]
    if not text_blocks:
        return note, (f"No digest was written (stop reason: {response.stop_reason}; "
                      f"{response.usage.output_tokens} output tokens). Re-run the workflow; if "
                      "it repeats, the search results are too long for the token budget.")
    problem = None
    if response.stop_reason == "max_tokens":
        problem = "The digest hit the token limit and is cut off: entries are missing from it."
    return note + text_blocks[-1], problem


def resolve_digest_links(text: str) -> str:
    """
    Replace the Google News links the digest cites with publisher URLs.
    Paced, with one back-off retry on rate limiting; unresolved links are kept
    and flagged so they are not merged as sources by mistake.
    """
    links = sorted(set(re.findall(r"https://news\.google\.com/rss/articles/[^\s)\]>\"']+", text)))
    unresolved = 0
    for link in links:
        real = decode_google_news_url(link)
        if real is None:
            time.sleep(30)  # back off once if Google is throttling
            real = decode_google_news_url(link)
        if real:
            text = text.replace(link, real)
        else:
            unresolved += 1
        time.sleep(2)
    print(f"Resolved {len(links) - unresolved} of {len(links)} Google News links.")
    if unresolved:
        text += (f"\n\n*{unresolved} Google News link(s) could not be resolved to the publisher's page; "
                 "open them before using them as sources.*")
    return text


# ---------------------------------------------------------------------------
# Intake backlog (candidates.yml)
# ---------------------------------------------------------------------------
# The digest is an email, and emails are forgotten: a lead seen this fortnight
# and not acted on is gone by the next one. So the digest's new-entry section
# is also written as YAML, stripped from the email, and merged into
# candidates.yml: a backlog a researcher works down, item by item, into real
# entries. The merge trusts nothing the model wrote beyond its shape — the
# data is the judge: a name the data now tracks drops the lead (promotion),
# a repeated lead only moves last_seen and joins its source, and a lead a
# human closed is never reopened by the digest that keeps proposing it.

CANDIDATES_BLOCK = re.compile(r"<<<CANDIDATES\n(.*?)\n?CANDIDATES>>>", re.DOTALL)
EVIDENCE_GRADE_WORDS = ("filing", "official", "operator", "press", "inferred")


def _norm_name(name) -> str:
    """Case-folded, whitespace-collapsed: the form two names are matched on."""
    return re.sub(r"\s+", " ", str(name or "").strip()).casefold()


def _candidate_names(item) -> set:
    """Both spellings of an item's name, normalised; an item with none matches nothing."""
    return {n for k in ("name_zh", "name_en") for n in [_norm_name(item.get(k))] if n} \
        if isinstance(item, dict) else set()


def _valid_candidate(item) -> bool:
    """A lead the merge will accept: a real dataset, a name, a URL, a grade."""
    return (isinstance(item, dict)
            and item.get("dataset") in CANDIDATE_DATASETS
            and _candidate_names(item)
            and str(item.get("source") or "").startswith("http")
            and item.get("evidence_grade") in EVIDENCE_GRADE_WORDS)


def split_candidates(digest: str) -> tuple[str, list, bool]:
    """
    Take the intake-backlog block out of the digest. Returns (email text,
    leads, block present). Incomplete leads — no dataset, no name, no URL, no
    grade — are counted and dropped here, so the merge below only ever sees
    whole ones. A block that is not valid YAML still leaves the email: it is
    machine data wherever it came from, and the email goes out regardless.
    """
    m = CANDIDATES_BLOCK.search(digest)
    if not m:
        return digest, [], False
    # The block is stripped wherever it stood; the text around it is the email
    email = re.sub(r"\n{3,}", "\n\n", digest[:m.start()] + digest[m.end():]).rstrip() + "\n"
    try:
        parsed = yaml.safe_load(m.group(1))
    except yaml.YAMLError:
        print("WARNING: the candidates block is not valid YAML; the backlog was not updated.")
        return email, [], True
    items = parsed.get("candidates") if isinstance(parsed, dict) else None
    items = items if isinstance(items, list) else []
    leads = [i for i in items if _valid_candidate(i)]
    if len(leads) < len(items):
        print(f"  {len(items) - len(leads)} lead(s) in the block were incomplete "
              "(dataset, name, source or grade) and were dropped.")
    return email, leads, True


def tracked_candidate_names(data: dict) -> dict:
    """{dataset: the normalised names of every tracked entry} — the promotion test."""
    out = {}
    for dataset, entries in data.items():
        for e in entries or []:
            out.setdefault(dataset, set()).update(_candidate_names(e))
    return out


def _copy_candidate(item: dict) -> dict:
    """A copy safe to mutate: its sources list is copied too."""
    out = dict(item)
    if not isinstance(out.get("sources"), list):
        out["sources"] = []
    else:
        out["sources"] = list(out["sources"])
    return out


def merge_candidates(backlog: list, leads: list, data: dict, today: str) -> list:
    """
    Fold one digest's leads into the backlog and return the new file's items
    (the inputs are never mutated). The data decides, not the model: a backlog
    item the data now tracks under either name is promoted away, and a lead
    naming a tracked entry is refused — the digest's update section is that
    entry's place. A repeated lead moves last_seen and joins its source, and
    keeps its first sighting's why and grade, so the queue does not churn
    under re-wording. A closed item stays closed however often the digest
    re-proposes it.
    """
    tracked = tracked_candidate_names(data)
    kept = []
    for item in backlog:
        if not isinstance(item, dict):
            print(f"  WARNING: a backlog item is not a mapping; it was dropped: {item!r}")
            continue
        if _candidate_names(item) & tracked.get(item.get("dataset"), set()):
            name = item.get("name_en") or item.get("name_zh")
            print(f"  Promoted: {item.get('dataset')}/{name} is now tracked; the lead is dropped.")
            continue
        kept.append(_copy_candidate(item))
    for lead in leads:
        names = _candidate_names(lead)
        if names & tracked.get(lead.get("dataset"), set()):
            continue
        match = next((i for i in kept if i.get("dataset") == lead.get("dataset")
                      and _candidate_names(i) & names), None)
        if match:
            match["last_seen"] = today
            if lead.get("source") and lead["source"] not in match["sources"]:
                match["sources"].append(lead["source"])
        else:
            kept.append({
                "dataset": lead["dataset"],
                "name_zh": lead.get("name_zh"),
                "name_en": lead.get("name_en"),
                "why": lead.get("why"),
                "evidence_grade": lead.get("evidence_grade"),
                "first_seen": today,
                "last_seen": today,
                "sources": [lead["source"]] if lead.get("source") else [],
                "status": "open",
            })

    def rank(item):
        dataset = item.get("dataset")
        index = (CANDIDATE_DATASETS.index(dataset) if dataset in CANDIDATE_DATASETS
                 else len(CANDIDATE_DATASETS))
        return index, str(item.get("first_seen")), _norm_name(item.get("name_en") or item.get("name_zh"))

    kept.sort(key=rank)
    return kept


CANDIDATES_HEADER = """\
# China AI Tracker — intake backlog
#
# Entries the fortnightly digest saw in the news but that no data/*.yml tracks
# yet. NOT SITE DATA: nothing in this file has been read past its headline, so
# every figure, date and grade below is provisional, and nothing here is
# rendered, exported or licensed with the tracker's data. The whole file is
# rewritten on the next digest (this header from a constant in
# scripts/weekly_digest.py); comments on items do not survive it.
#
# How an item moves:
#   the digest names an untracked thing    -> an item appears, status: open
#   the digest names it again              -> last_seen moves, the source joins
#                                              sources[]
#   you verify it into data/*.yml          -> the next digest drops it (matched
#                                              on dataset and either name)
#   you decide it is not worth tracking    -> set status: closed, say why in
#                                              closed_reason. Do not delete it:
#                                              a deleted item returns with the
#                                              next digest that names it.
#
# why and evidence_grade are the first sighting's and are never rewritten.
# first_seen / last_seen are digest dates, not publication dates. sources[] is
# every headline that named the item, newest last. A lead whose name differs
# from the eventual entry's name will not match mechanically: close it by hand
# once you have entered the entry.
"""


def write_candidates(backlog: list) -> None:
    """Rewrite the whole backlog: this header (kept in step with the merge) plus the items."""
    body = yaml.safe_dump({"candidates": backlog}, allow_unicode=True,
                          sort_keys=False, default_flow_style=False)
    with open(CANDIDATES_PATH, "w", encoding="utf-8") as f:
        f.write(CANDIDATES_HEADER + body)


# ---------------------------------------------------------------------------
# Deterministic sections (no LLM)
# ---------------------------------------------------------------------------
def build_stats_section(data: dict[str, list]) -> str:
    """The refresh result, and where entered values and Epoch AI's differ."""
    lines = ["### Model statistics refresh", ""]
    status = os.environ.get("STATS_REFRESH_STATUS")
    log_path = os.environ.get("STATS_REFRESH_LOG")
    log = ""
    if log_path and os.path.exists(log_path):
        with open(log_path, encoding="utf-8", errors="replace") as f:
            log = f.read().strip()
    if not status:
        lines.append("Not run as part of this digest.")
    elif status == "0":
        lines.append("The fetch completed.")
        warnings = [w.strip() for w in log.splitlines() if w.strip().startswith("warning")]
        if warnings:
            lines += [""] + [f"- {w}" for w in warnings]
    else:
        # The fetcher prints "Wrote ..." only if it got as far as writing the file
        outcome = ("It wrote the statistics file; models it could not read keep their "
                   "earlier counts." if "Wrote data/model_stats.yml" in log else
                   "It wrote nothing; the earlier figures are unchanged.")
        lines.append(f"**FAILED** (exit status {status}). {outcome}")
        lines += ["", "```", *log.splitlines()[-30:], "```"]
    if status:
        lines += ["", "The data checks (validator and R tests) had not run when this email was "
                      "written. Look at the workflow run for their result: if they failed, the "
                      "site has not been rebuilt."]

    path = "data/model_stats.yml"
    figures = load_yaml(path) if os.path.exists(path) else {}
    epoch = {i: b["epoch"] for i, b in (figures.get("models") or {}).items() if b.get("epoch")}
    chip_names = {a["id"]: a["name_en"] for a in data["accelerators"]}
    found = find_disagreements(data["models"], epoch, chip_names)
    lines += ["", "### Entered values that differ from Epoch AI", "",
              f"Figures as of {figures.get('as_of', 'an unknown date')}. The entered value stands; "
              "check which is right.", ""]
    lines += [f"- `{d['id']}.{d['field']}`: entered {d['entered']}, Epoch AI {d['epoch']}"
              for d in found] or ["- None"]
    return "\n".join(lines)


WEAK_SOURCE_PATTERNS = [
    "wikipedia.org", "baike.baidu.com", "zhihu.com", "163.com/dy/", "sohu.com/a/",
    "k.sina.com.cn", "k.sina.cn", "toutiao.com", "baijiahao.baidu.com",
    "androidauthority.com", "medium.com", "reddit.com",
]
STALE_DAYS = 270


def build_source_quality(data: dict[str, list]) -> str:
    weak_only, has_weak, stale = [], [], []
    cutoff = date.today() - timedelta(days=STALE_DAYS)
    for dataset, entries in data.items():
        for e in entries:
            label = f"{e.get('name_en')} (`{dataset}/{e.get('id')}`)"
            srcs = e.get("sources") or []
            weak = [s for s in srcs if any(p in (s.get("url") or "") for p in WEAK_SOURCE_PATTERNS)]
            if srcs and len(weak) == len(srcs):
                weak_only.append(label)
            elif weak:
                has_weak.append(f"{label}: {len(weak)} of {len(srcs)}")
            dates = []
            for s in srcs:
                try:
                    dates.append(date.fromisoformat(str(s.get("date"))[:10]))
                except ValueError:
                    pass
            # Cancelled projects are expected to have old sources. Policy entries and
            # hub nodes rest on an instrument dated when it was issued
            if (dates and max(dates) < cutoff and dataset not in ("policy", "hubs")
                    and _value(e.get("status")) != "Cancelled"):
                stale.append(f"{label}: newest source {max(dates).isoformat()}")
    lines = ["### Source quality (automatic check)", ""]
    lines.append(f"**Only weak sources** (Wikipedia, Baidu Baike, Zhihu, self-media reposts): {len(weak_only)}")
    lines += [f"- {x}" for x in weak_only] or ["- None"]
    lines += ["", f"**Some weak sources to replace with filings or press**: {len(has_weak)}"]
    lines += [f"- {x}" for x in has_weak] or ["- None"]
    lines += ["", f"**No source newer than {STALE_DAYS} days**: {len(stale)}"]
    lines += [f"- {x}" for x in stale] or ["- None"]
    return "\n".join(lines)


def main():
    try:
        data = load_datasets()
    except FileNotFoundError as e:
        print(f"ERROR: {e.filename} not found. Run from repo root.", file=sys.stderr)
        sys.exit(1)

    today = date.today().isoformat()
    subject = f"[China AI Tracker] Fortnightly digest: {today}"

    print(f"Generating the digest for {today}...")
    digest, problem = generate_digest(data, today)
    digest = resolve_digest_links(digest)

    # File the digest's new-entry leads into the intake backlog (candidates.yml).
    # Best-effort: the email is the primary product, and a backlog that fails
    # this fortnight simply re-merges the next.
    present, leads = False, []
    try:
        digest, leads, present = split_candidates(digest)
        if present:
            backlog = []
            if os.path.exists(CANDIDATES_PATH):
                backlog = (load_yaml(CANDIDATES_PATH) or {}).get("candidates") or []
            merged = merge_candidates(backlog, leads, data, today)
            if merged != backlog:
                write_candidates(merged)
                print(f"  Intake backlog written: {len(merged)} item(s).")
            else:
                print("  Intake backlog unchanged.")
    except Exception as e:
        print(f"WARNING: the intake backlog was not updated: {e}")

    if problem:
        digest = f"**WARNING: {problem}**\n\n{digest}"
        subject += " (FAILED)"
    digest += "\n\n---\n\n" + build_stats_section(data)
    digest += "\n\n---\n\n" + build_source_quality(data)
    if present:
        n = len(leads)
        digest += (f"\n\n*New-entry leads from this digest are filed in `candidates.yml` "
                   f"({n} new lead{'s' if n != 1 else ''} this fortnight) and stay there "
                   "until they are verified into the data or closed.*")

    # Plain text file: subject on line 1 (workflow extracts it for email header)
    with open("data/digest.txt", "w", encoding="utf-8") as f:
        f.write(subject + "\n")

    # HTML file: full styled email body
    with open("data/digest.html", "w", encoding="utf-8") as f:
        f.write(to_html(subject, digest))

    print(f"Done. Written to data/digest.html ({len(digest):,} chars)")
    # Exit non-zero only after the files exist, so that the warning is still emailed
    if problem:
        sys.exit(problem)


if __name__ == "__main__":
    main()
