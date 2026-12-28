# China AI Tracker — Design

**Date:** 2026-12-28
**Author:** Pranay Kotasthane (with Claude)
**Status:** Draft for approval
**Siblings:** [china-semiconductor-tracker](https://github.com/pranaykotas/china-semiconductor-tracker) (`../china-semicon`), india-semiconductor-tracker (`../techgeopolitics`)

---

## 1. Intent and why

An open, sourced reference map of China's AI sector **above the silicon layer** — who is building what, where the compute physically sits, what it runs on, and what it is used for.

The gap this fills is the same one china-semicon fills for fabs. Evidence about China's AI buildout is scattered across provincial notices, NDRC announcements, MIIT plans, exchange filings, ModelScope/Hugging Face release pages and Chinese industry press. It is mostly in Chinese, frequently contradicted, and rarely corrected once published. Western coverage of China's AI tends to be either DeepSeek-shaped (one lab, one moment) or chip-shaped (export controls, Nvidia). The layers in between — intelligent computing centres, the breadth of model developers, what runs on domestic silicon — are undercovered and unmaintained.

This is a **reference map, not an argument**. It is the base layer of facts that arguments about China's AI, export controls, and India's own AI compute policy should be built on.

### Why not inside china-semicon

The chip layer is already covered there: `data/design.yml` holds Cambricon, Biren, Moore Threads, MetaX, Enflame, Hygon, Iluvatar CoreX, Kunlunxin, HiSilicon, Horizon Robotics, Black Sesame, plus a start-up cohort (Houmo, Lynxi, Moffett, Axera, Witmem). Rebuilding that here would duplicate roughly 60% of existing maintained work.

AI data centres are **not** new entries in china-semicon's `facilities.yml` either. They share a schema shape but almost no fields that mean the same thing (no wafer size, no process node, no wafers/month), and mixing them would corrupt three things that currently work on that site: the investment totals (adding data-centre spend to *manufacturing* investment), the map (which answers "where does China make chips"), and the tracker's stated scope. Entry-level overlap is zero.

---

## 2. Organising frame: Jensen Huang's five-layer cake

The site is organised by Huang's five-layer stack — energy, chips, infrastructure ("AI factories"), models, applications — each layer depending on the one beneath it ([NVIDIA, March 2026](https://blogs.nvidia.com/blog/ai-5-layer-cake)).

This is a framing device for navigation, not an endorsement. It is attributed on the About page as Huang's, with a note that it is a chip vendor's map of a market it sells into — useful because it is the stack as the industry's dominant supplier describes it, and because it forces the energy and application layers into view rather than stopping at models.

| Layer | Dataset | Entry unit | Sourcing strength |
|---|---|---|---|
| 1 Energy | `energy.yml` | Power provisioning for an AI-factory cluster | Weak–medium |
| 2 Chips | *cross-link only* | — (lives in china-semicon) | Already strong |
| 2b Accelerators | `accelerators.yml` | One chip SKU | Medium–strong |
| 3 Infrastructure | `factories.yml` | One 智算中心 / AI data centre | Strong |
| 4 Models | `labs.yml` + `models.yml` | Developer org; model release | Medium |
| 5 Applications | `applications.yml` | One deployed use | Weak |

Layer 2b is new and does not exist in either repo. It is the join that makes cross-layer links possible: a data centre cannot usefully link to a *firm* ("Inner Mongolia runs Huawei" says nothing); it links to a *product* (Ascend 910C). Each accelerator entry carries the `id` of its maker in china-semicon's `design.yml` where the maker is Chinese.

**Foreign SKUs are in scope.** Nvidia (H100, A100, H800, H20, B200, B30A) and AMD (MI308) parts get entries alongside the domestic ones. Without them, `models.yml.trained_on` would sit empty on most phase-one entries — DeepSeek V3/R1, Qwen and Kimi were trained on Nvidia silicon — and the release-cadence chart could only say which models used domestic chips, not track the shift between the two. The shift is the export-control story, so the dataset has to be able to name both sides of it. Foreign entries carry `maker_external` instead of `maker_id` and render without a cross-link.

### The cross-layer graph

```
energy cluster ──powers──> AI factory ──installs──> accelerator SKU ──made by──> design firm
                                │                         │                    (china-semicon)
                                │                         │
                           trained/served ──────── model release
                                                          │
                                                       lab (developer)
                                                          │
                                                      application
```

Maintaining this graph is the tracker's distinctive contribution. No one maintains it publicly.

---

## 3. Goals, non-goals, anti-goals

### Goals
- One entry per real thing; one source per claim; every claim carries an explicit evidence grade.
- Status tracked and corrected in public, as in china-semicon (git history + a "What Changed" page).
- Cross-layer links that resolve: a reader can go from a data centre to the chip it runs to the firm that makes it to the models trained on it.
- Data downloadable as CSV/JSON under CC BY 4.0.
- Chinese-language primary sources treated as first-class, not as a last resort.

### Non-goals
- Not a benchmark leaderboard. Benchmark claims are recorded as *claims by the developer*, never as the tracker's assessment of capability.
- Not a forecast. No projections of when China catches up.
- Not a chip tracker. Layer 2 is a cross-link.
- Not a news feed. Entries are durable objects, not events.

### Anti-goals (failure even if it technically works)
- **Reading as promotional material for China's AI industry.** The applications layer in particular draws on 人民日报 and 证券时报 relaying company claims. If the site presents "90% prediction accuracy" and "60% efficiency gain" as facts, it becomes a laundering service for state-adjacent PR and destroys the credibility the other layers earn. The evidence grade exists primarily to prevent this.
- **Reading as a China-threat dossier.** The opposite failure. Uncited capability inflation serves a different agenda equally badly.
- **Stale entries presented as current.** Better to show an old `last_verified` date prominently than to imply freshness.

---

## 4. Constraints

- Solo maintainer; all edits made through Claude Code. Maintenance cost per change must stay near zero.
- No paid data sources. Everything must be reachable from a browser.
- Chinese-language sourcing required; much of the best evidence has no English equivalent.
- Quarto + R + GitHub Pages, matching china-semicon, so one skill set covers all three trackers.
- Data flow from china-semicon is one-directional: this repo consumes its published JSON and never writes to it. Adding genuinely missing design firms to that repo's `design.yml` is an allowed and separate work item, committed there on its own.
- British/Indian English; Takshashila framing conventions (see `~/.claude/rules/takshashila-language.md`).

---

## 5. Approaches considered

Three ways to share code with china-semicon, which supplies the generators, validator, social cards, SCSS and digest workflow this project needs.

**A. Fork and diverge (chosen).** Copy `R/`, `scripts/`, SCSS and workflows; let the repos drift independently.
*Trades off:* a shared fix must be applied in up to three repos.
*Why chosen:* the history shows the shared code does change (`helpers.R` touched in 19 of 73 commits, `weekly_digest.py` in 11), but with one contributor and Claude making the edits, the cost of a three-repo change is minutes, not afternoons. Mitigation: keep file paths and function names identical across repos, so `diff -r ../china-semicon/R R/` reports drift in one command.

**B. Fork now, extract a shared package later.** Write generators against a dataset config from day one, lift the common R into a package once both sites work.
*Rejected because:* deferred refactors usually don't happen once a site is live and data work starts paying off. If the extraction never lands, this is strictly worse than A — the indirection cost is paid, the sharing benefit never collected, and page-rendering bugs become harder to trace. The datasets also diverge more than fabs and design firms did (models need release-date charts; factories need MW and accelerator counts), so the config would be fought rather than used.

**C. Build a shared package first, port china-semicon onto it, then build this.**
*Rejected because:* it modifies a working, published site before the new one exists, and pushes the first visible output weeks out.

**Revisit trigger for A → B:** the first time the same bug is fixed by hand in both repos, lift the shared code then.

---

## 6. The evidence grade

Every claim-bearing field carries a grade. This is the central design decision and the main thing distinguishing this tracker from the semiconductor one, where sourcing strength was uniform enough to leave implicit.

```yaml
evidence_grade: filing | official | operator | press | inferred
```

| Grade | Meaning | Example |
|---|---|---|
| `filing` | Exchange filing, prospectus, audited report, Federal Register | Cambricon revenue from annual report |
| `official` | Government body stating a fact it administers | NDRC on cluster commissioning; MIIT scenario counts |
| `operator` | The operator or developer stating a fact about itself | Huawei on Ascend 960 performance; a lab's model card |
| `press` | Credible journalism, not traceable to a primary document | Reuters on Tencent budget reallocation |
| `inferred` | Derived by this tracker from other figures | MW estimated from rack count |

Rules:
- Grades are **not** quality scores and are never averaged into a composite.
- `operator` and `press` claims are rendered in the claimant's voice on profile pages ("Huawei says…", "Reuters reported…"), never in the tracker's voice.
- `inferred` requires an `inference_note` stating the derivation; the validator rejects `inferred` without one.
- Each entry gets a derived **entry grade** = the weakest grade among its *key facts*, shown as a badge on its profile page and sortable in listing tables. Key facts are enumerated per dataset:
  - **factories**: `status`, `compute`, `accelerators`, `investment`
  - **accelerators**: `specs`, `fabrication`, `mass_production_date`
  - **models**: `weights`, `params_total`, `trained_on`, `release_date`
  - **labs**: funding/valuation, `compute_disclosed`
  - **applications**: the claimed effect
  `power` and `utilisation` are deliberately **excluded** from the factory key-fact set. Both are near-always `inferred` or `press`, so including them would drive almost every factory badge to the same grade and the badge would stop discriminating between a well-evidenced entry and a thin one. They keep their own inline grades on the page.
- A block that states no value does not count towards the entry grade: one with `value: null`, or, where the block has no `value` key, one holding nothing but `evidence_grade`, `inference_note`, `claimant` and `note`. Blocks such as `specs`, `fabrication` and `compute` carry their facts under other keys, so they count.
- The About page explains the ladder, with a plain statement that a page full of `operator` claims is a page about what a company says, not about what is true.

This is also the field that, if it reads well, justifies backporting to china-semicon.

---

## 7. Datasets

Shared conventions across all files, inherited from china-semicon: stable `id`; `name_en` / `name_zh` / `name_pinyin`; `location` with `lat`/`lon`; `status` where applicable; `last_verified` date; `sources` list with `url`, `title`, `date`; `narrative` block with a `significance` paragraph; investment in `total_rmb_100m` (¥亿) and/or `total_usd_million`.

### 7.1 `factories.yml` — Layer 3 (the `facilities.yml` analogue)

```yaml
factories:
  - id: <slug>
    name_en / name_zh / name_pinyin
    operator_en / operator_zh         # China Mobile, Alibaba Cloud, a provincial SOE
    partners: []
    location: {city, province, lat, lon}
    type: "Intelligent Computing Centre" | "Hyperscale Cloud AI" | "National Hub Node"
                                      | "Enterprise Captive" | "Research"
    category: "State-Backed" | "Private" | "JV" | "Foreign-Invested"
    hub: <id in energy.yml, or null>  # 东数西算 national hub node
    status:                           # a key fact, so it carries a grade
      value: "Announced" | "Approved" | "Under Construction" | "Operational"
             | "On Hold" | "Cancelled" | "Idle"
      evidence_grade: ...
    phases: []                        # per-phase status, as in facilities.yml;
                                      # each phase may carry a `note` holding
                                      # sourced per-phase figures
    compute:
      claimed_flops_p: <float>        # PFLOPS as claimed
      precision: "FP16" | "FP8" | "INT8" | "unspecified"
      evidence_grade: ...
    accelerators:                     # the cross-layer link
      - sku_id: <id in accelerators.yml>
        count: <int or null>
        evidence_grade: ...
    power:
      capacity_mw: <float or null>
      pue: <float or null>
      evidence_grade: ...
    investment: {total_rmb_100m, total_usd_million, source, evidence_grade}
    utilisation:                      # see note below
      state: "Reported operating" | "Reported idle" | "Unknown"
      evidence_grade: ...
    last_verified: <date>
    narrative: {significance, what_it_runs}
    sources: []
```

Three fields refine the blocks above, and the validator enforces each:

- `claimant`: who made the claim. Required on every `operator` and `press` block that states a value, in every dataset (a block with an explicit `value: null` states none). Pages print it as "<claimant> says…" or "<claimant> reported…". Name the publication or body that made the claim, not a portal that reposted it.
- `investment.basis`: `planned` | `committed` | `spent`. Only `committed` and `spent` figures enter the investment total; `planned` figures, and figures with no basis, are totalled separately.
- `compute.qualifier` and `power.pue_qualifier`: optional wording kept from the source, one of `about`, `at least`, `more than`, `up to`, `as low as`, `below`. Each needs its figure.

Compute is likewise totalled in two parts, operational sites and announced or target figures, which are never added together.

`Idle` as a status and the `utilisation` block exist because a meaningful share of the 2023–24 智算中心 wave was reportedly never built out or sits underused. That is among the most policy-relevant facts in the dataset and also the hardest to source. Handling: `Unknown` is the default and is shown as such; a non-`Unknown` state requires a cited source and will usually be graded `press`.

Cancelled and idle projects stay on record but are excluded from investment and compute totals — announced compute that was never installed is not capacity.

### 7.2 `accelerators.yml` — Layer 2b (the join table)

```yaml
accelerators:
  - id: ascend-910c
    name_en: "Ascend 910C"
    name_zh: "昇腾910C"
    maker_id: hisilicon              # Chinese maker: MUST resolve in china-semicon design.yml
    maker_external: null             # foreign maker: "Nvidia" | "AMD"; exactly one of the two is set
    maker_name_en: "HiSilicon"       # denormalised for offline rendering
    origin: "Domestic" | "Foreign"   # derived, used to shade the model-cadence chart
    generation / announced_date / mass_production_date
    specs:
      peak_flops_p / precision / memory_gb / memory_type / interconnect
      evidence_grade: ...
    fabrication:
      foundry: "SMIC" | "TSMC" | "Samsung" | "unknown"
      node: "N+2 (7nm-class)"
      evidence_grade: ...
    workload: "Training" | "Inference" | "Both" | "Edge" | "Automotive"
    export_control_status:            # relevant where a SKU was redesigned under thresholds
      value / evidence_grade / claimant / note / inference_note   # no other keys accepted
      section_title: <string>         # optional page heading; default "Export Control"
    last_verified / narrative / sources
```

The validator fetches china-semicon's published `downloads/design-firms.json` and fails the build on an unresolvable `maker_id`. It also rejects an entry that sets both `maker_id` and `maker_external`, or neither. A `--offline` flag skips the network check for local work.

Some domestic makers are missing from china-semicon's `design.yml` — Alibaba T-Head / 平头哥 (Hanguang 800, PPU) most importantly, and Huawei as an entity distinct from HiSilicon. These get added there as a separate commit in that repo, rather than being worked around with a null maker here. See the amended constraint in section 4.

### 7.3 `labs.yml` and `models.yml` — Layer 4

`labs.yml`: one entry per model developer — DeepSeek, Moonshot, Z.ai, ModelBest, StepFun, MiniMax, 01.AI, plus the in-house programmes (Alibaba Qwen, ByteDance Seed, Baidu ERNIE, Tencent Hunyuan, Huawei Pangu, Meituan LongCat, Xiaomi MiMo, JD). Fields: `category` (Independent Lab | Tech-Giant Programme | Industry Incumbent | Academic/Institute), funding and valuation where disclosed, parent org, listing status, headcount where filed, `compute_disclosed` (which factories/accelerators it is known to use).

**Epoch AI is the spine for model specs.** Epoch publishes a keyless CSV at `https://epoch.ai/data/notable_ai_models.csv`, updated daily, with no official API. As of 28 December 2026 it holds 106 Chinese-organisation models published since January 2024, with `Parameters` filled on 82, `Active parameters` on 78, `Training compute (FLOP)` on 51, and `Open model weights?` and a per-row `Confidence` on all 106. Its organisation list maps almost exactly onto `labs.yml` (Alibaba 31, DeepSeek 11, ByteDance 11, Z.ai 8, Moonshot 8, Tencent 7). Epoch rows are cited and independently compiled, so they sit on the independent-technical-analysis rung and are graded `press`.

Epoch does **not** cover two things this tracker needs. Its `Training hardware` field — the `trained_on` join — is filled on only 15 of those 106 rows, so `trained_on` stays hand-researched from lab technical reports and remains the field most often empty. And Epoch tracks no adoption data at all, so download counts still come from Hugging Face. Three sources, three jobs: Epoch for specs, lab technical reports for silicon, Hugging Face for adoption.

Each model entry carries `epoch_model_name` (Epoch's exact `Model` string) as the join key where a matching row exists, and `null` where it does not — Epoch's notability bar excludes many releases this tracker wants.

`models.yml`: one entry per release. `developer_id` → `labs.yml`; `release_date`; `weights` (Open | Open-with-restrictions | Closed) with licence; `params_total` / `params_active`; `architecture` (Dense | MoE | Hybrid); `modality`; `trained_on` (list of `accelerator.sku_id` where disclosed — this is the export-controls-relevant field); `benchmark_claims` as a list of claimed scores each with claimant and grade, never presented as verified; `distribution` (ModelScope / Hugging Face / API-only) with download counts and their as-of date.

The chart worth building from this: **open-weight release cadence by lab over time, shaded by the silicon each was trained on.** That does not exist maintained anywhere.

### 7.4 `energy.yml` — Layer 1

Cluster-level, not per-plant. One entry per 东数西算 national hub node or major AI-power cluster: location, designated role, total approved compute capacity, grid and generation mix where published, dedicated generation projects, relevant NDRC/provincial policy instruments. Per-facility MW lives on the factory entry and is usually `inferred`.

### 7.5 `applications.yml` — Layer 5

One entry per deployed use: sector, deploying organisation, AI supplier, what it does, claimed effect, and the grade (nearly always `operator` or `press`). Plus a counted register of MIIT-designated application scenarios by industry, which is `official` and verifiable, so the layer is not only anecdotes.

### 7.6 `policy.yml` (supporting, not a layer)

Instruments that act across layers — MIIT's three-year compute-access plan, NDRC commissioning notices, export-control responses. Each links to the layers it touches.

---

## 8. Site structure

Quarto site, mirroring china-semicon's conventions and visual language.

- `index.qmd` — the five-layer cake as the navigation device, with counts per layer and the stack diagram
- `factories.qmd` — Leaflet map + sortable DT table (the flagship page, analogous to the fabs map)
- `accelerators.qmd` — SKU table, cross-linked to china-semicon firm pages
- `models.qmd` — release timeline chart + table
- `labs.qmd` — developer directory
- `energy.qmd` — hub nodes
- `applications.qmd` — sector register
- `evidence.qmd` — the grading ladder explained; how to challenge an entry
- `changes.qmd` — what changed, from git history
- `about.qmd` — scope, method, sourcing standard, Huang framing attribution, CC BY 4.0 downloads
- Generated profile pages per entry: `factories/`, `accelerators/`, `models/`, `labs/`

---

## 9. Build pipeline

Mirrors china-semicon exactly, same filenames:

```bash
python3 scripts/fetch_model_stats.py      # refreshes download counts; see note below
python3 scripts/validate_data.py          # always first after any hand edit; CI stops on errors
Rscript R/generate_factory_pages.R
Rscript R/generate_accelerator_pages.R
Rscript R/generate_model_pages.R
Rscript R/generate_lab_pages.R
Rscript R/export_data.R
Rscript R/write_boundary_files.R
Rscript R/generate_social_cards.R
quarto render
```

Validator checks: allowed enum values; parseable dates; coordinates inside mainland China; at least one source per entry; `evidence_grade` present on every graded field; `inference_note` present wherever grade is `inferred`; exactly one of `maker_id` / `maker_external` set, with `maker_id` resolving against china-semicon's `downloads/design-firms.json`; `sku_id` and `developer_id` resolve internally; no model release dated in the future.

`scripts/fetch_model_stats.py` writes the generated `data/model_stats.yml` (never hand-edited), following the `fetch_financials.py` → `financials.yml` pattern. It pulls two things: Epoch AI's notable-models CSV, filtered to Chinese-organisation rows and joined on `epoch_model_name`, for parameters, active parameters, training compute, training hardware and Epoch's own `Confidence`; and Hugging Face download counts through the official HF API. Both are stamped with an as-of date. ModelScope has no comparable open API and would need scraping, so those counts stay hand-entered. Refresh runs alongside the fortnightly digest.

Where Epoch and a hand-entered value disagree, the hand-entered value wins and the divergence is surfaced in the digest rather than silently overwritten — Epoch is a strong source, not an authority over a filing or a lab's own technical report.

Automation (copied and adapted):
- `deploy.yml` — validate → generate → render → GitHub Pages
- `weekly-digest.yml` — fortnightly Chinese + English news trawl on alternate weeks to china-semicon's, so the two digests do not land the same morning. Queries built from the YAML, one per factory, lab and accelerator SKU, plus enumeration queries for new 智算中心 approvals and new model releases.

---

## 10. Phase one scope

| Dataset | Phase one | Full target |
|---|---|---|
| `factories.yml` | 25 | 60+ |
| `accelerators.yml` | 30 | 45 |
| `labs.yml` | 15 | 25 |
| `models.yml` | 60 | 150+ |
| `energy.yml` | 8 hub nodes | 8–10 |
| `applications.yml` | 12 + MIIT register | 40+ |

**Phase one delivers the machinery, not the full dataset.** Schemas, generators, validator, workflows and every site page, seeded with roughly five entries per dataset — enough that each page renders with real content and every cross-layer link resolves end to end (a factory to an accelerator SKU to a china-semicon firm page to a model trained on it). Seed entries are real and fully sourced, not placeholders.

The counts in the table above become the fill-in target, reached through later sessions and digest sweeps rather than before launch. This keeps the first visible output days away rather than weeks, and surfaces schema problems while they are still cheap to fix — if the evidence grade reads badly on a rendered page, better to find out at five entries than at 150.

---

## 11. Sourcing standard

Inherited from china-semicon, extended for AI-specific sources. Strongest first:

1. **Exchange filings** — 招股说明书, annual/interim reports on 巨潮资讯, SSE/SZSE/BSE, HKEXnews
2. **Government instruments** — NDRC commissioning notices, MIIT plans and scenario lists, provincial 发改委 approvals, National Data Administration publications
3. **Official/state media** — 科技日报 (check before trusting any technical-breakthrough claim), 新华社, 人民日报
4. **Operator primary** — model cards on ModelScope/Hugging Face, technical reports, official launch materials (always graded `operator`)
5. **Financial/industry press** — 财联社, 第一财经, 21世纪经济报道, 界面, 量子位, 机器之心; Reuters, Bloomberg, Nikkei Asia, Caixin, SCMP
6. **Independent technical analysis** — TechInsights, Epoch AI, SemiAnalysis, OpenRouter usage data, Carnegie/CSIS research

Replaced when found: Wikipedia, Baidu Baike, Zhihu, 网易号/搜狐号 reposts, content farms. Unverified "first/only/largest" claims dropped unless a filing or named ranking supports them.

---

## 12. Decisions made by Claude, flagged for review

- Cluster-level rather than per-plant energy entries, because per-facility power disclosure is rare and per-plant entries would be mostly `inferred`.
- `Idle` added as a factory status alongside `Cancelled`, with `Unknown` as the utilisation default.
- Entry grade derived as the *weakest* key-fact grade rather than an average, so one unsupported headline claim cannot hide behind well-sourced detail.
- Digest runs on odd ISO weeks, alternating with china-semicon's even weeks.
- Benchmark claims stored as a list with per-claim attribution rather than as scalar fields.
- `policy.yml` kept as a supporting dataset rather than promoted to a sixth layer, to keep the Huang frame intact.
- Epoch AI adopted as the model-specs spine, graded `press`, joined on `epoch_model_name`, with hand-entered values winning any conflict.
- `power` and `utilisation` excluded from the factory key-fact set (section 6), so the entry badge keeps discriminating.
- Hugging Face download counts fetched by script; ModelScope counts hand-entered, since it has no open API.
- Validator points at china-semicon's real published artefact, `downloads/design-firms.json`; its firm pages live at `/design-firms/<id>.html`.
- This repo starts on `main`; china-semicon deploys from `master`, so the copied workflow's branch trigger is adjusted.

---

## 13. Left to the builder

- Exact Leaflet marker encoding for factories (size by compute? colour by status? by accelerator origin?) — resolve visually once there is data.
- Whether `models.yml` profile pages are generated per model or models are rendered as sections inside their lab's page, given 150+ eventual entries.
- Social card layout for model and accelerator entries.
- Domain name (`ai-china.pranaykotas.com` suggested, matching `fabs-china.pranaykotas.com`).

---

## 14. Questions resolved in the builder-check pass

1. **Foreign accelerator SKUs are in scope** (section 7.2). `maker_id` or `maker_external`, exactly one set.
2. **Phase one is machinery plus seed data**, roughly five entries per dataset (section 10).
3. **Missing domestic makers are added to china-semicon's `design.yml`** as a separate commit there, starting with Alibaba T-Head (section 7.2, constraint amended in section 4).

## 15. Setup steps that are not Claude's to do

To get from a built site to a live one, these need Pranay:

- **DNS record** for the chosen subdomain (`ai-china.pranaykotas.com` suggested), pointing at GitHub Pages.
- **Repo secrets** for the digest workflow: `ANTHROPIC_API_KEY`, `SMTP_SERVER`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `NOTIFICATION_EMAIL`, plus `CARTO_API_KEY` for the map render step.
- **Confirming the domain name** itself.

Creating the GitHub repo under `pranaykotas`, pushing, and enabling Pages with a CNAME file are Claude's to do. Everything up to "deployed but DNS not yet pointed" is in the plan; the live cutover is a hand-off.
