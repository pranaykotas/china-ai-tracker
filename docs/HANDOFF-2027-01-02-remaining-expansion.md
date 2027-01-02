# Handoff: remaining expansion work, China AI Tracker

Written 2027-01-02, at commit `4ad1da4`. Everything below is *unfinished work*,
plus the things that cost the most time to learn.

This file is for whoever picks the work up next, human or machine. Read the
"Method" section before the task lists: the tasks look like data entry and are
not.

---

## 1. Method — read this first

### Leads are not facts

The entries below came from a batch of research agents. **Roughly half of the
claims I checked in detail were wrong or imprecise**, and the wrong ones looked
exactly like the right ones. Examples from this session:

| Agent claim | What the source actually said |
|---|---|
| "The MetaX C600 entry is wrong" | The value was right by the file's own rule; only the note was stale |
| "Qingyang's first 1,000 MW connected" | 首批机组 — the first *batch of units*; no source gives that batch's capacity |
| "The Hohhot entry overstates compute" | The entry already said so, named both figures, and quantified its own error |
| "A PUE of 1.15 is available for Hohhot" | The cited page mentions PUE zero times; the figure was in an IT之家注, the aggregator's own unsourced editorial note |
| "DeepSeek raised ¥105.5bn at ¥615.5bn" | True, but it is The Information's reporting, not a filing, and the agent gave no provenance at all |

**Open every source yourself. Grade what you actually read.** A figure with no
openable source does not go in, however plausible.

### Go to the filing, not the repost

The single highest-value move this session: the agents pointed at 腾讯新闻 and
网易号 reposts of Z.ai's 100,000-chip claim. The claim was in the interim
results filed the same day. That turned a repost the sourcing standard says to
replace into `filing`-grade evidence. Check HKEX and 巨潮资讯 before accepting
any press claim about a listed company.

### Absence is a claim

Never write that a source carries no row or names no part on the strength of a
search that returned nothing. Name what the source *does* say instead. Epoch AI
names rows with spaces (`DeepSeek V4.1 Flash`), not hyphens — a query that
missed because of a naming convention looks exactly like a real absence.

### Grading traps that bit me

- **Entry grade = the weakest grade among key facts.** Labs: funding,
  valuation, `compute_disclosed`.
- **A block with `value: null` is SKIPPED when computing the entry grade.**
  This is load-bearing. An `inferred` Z.ai valuation would have dragged the
  whole entry *below* where it started, on strictly better evidence. A graded
  null instead made Z.ai the file's first `filing`-grade lab.
- **A block that states no value takes no claimant.** The validator enforces it.
- A null block still needs its `note` — that is usually where the substance is.

### Standing sentences go stale silently

Entries make claims *about the dataset*: counts, "the only", "the largest",
recency rankings. New data falsifies them without touching them. **Grep both
`data/models.yml` and `data/labs.yml`** — a superlative is usually written
twice, once per file, and fixing the copy you opened leaves its twin live on a
published page.

Sentences that moved this session, for calibration: the Kling "one entry whose
effect is money" pair, Meituan's "largest domestic-silicon claim", the
valuation count (three times in four commits), and a Z.ai→DeepSeek
cross-reference. The last two were sentences written earlier in the same
session.

### Tests assert the dataset, and they shouldn't

Seven hard-coded counts were converted to derived assertions this session
because they broke on every correct new entry while testing nothing about the
code. **Expect more.** When a count fails, ask whether the test is about the
function or about the data; if it is about the data, derive it from the same
seed the function reads. Known remaining one:

```
tests/testthat/test-models.R:103   expect_equal(nrow(seed_labs), 12)
```

This **will** break on the first new lab. It is a count of the dataset.

---

## 2. Build, test, push

```bash
.venv/bin/python scripts/validate_data.py --offline   # always first; --offline skips the cross-repo maker_id check
.venv/bin/python -m pytest -q                          # 278 passing at 4ad1da4
Rscript -e 'testthat::test_dir("tests/testthat", stop_on_failure=FALSE)'   # 1298 passing, FAIL 0

# after editing data/*.yml, re-run the matching generator:
Rscript R/generate_factory_pages.R
Rscript R/generate_accelerator_pages.R
Rscript R/generate_model_pages.R
Rscript R/generate_lab_pages.R
Rscript R/export_data.R
Rscript R/write_boundary_files.R
quarto render
Rscript R/generate_social_cards.R

git add -A && git commit    # then:
bash scripts/check_generated_pages.sh    # compares against HEAD, so it only passes AFTER committing
```

Push as `pranaykotas`, then switch back:

```bash
gh auth switch -u pranaykotas && gh auth setup-git \
  && git -c http.version=HTTP/1.1 -c http.postBuffer=524288000 push \
  && gh auth switch -u TakshashilaInst
```

Python is the repo-local venv only; **no system Python has pyyaml**.

---

## 3. Network access, learned the hard way

**Works:** `www1.hkexnews.hk`, `static.cninfo.com.cn`, `pdf.dfcfw.com`,
`huggingface.co/api`, `epoch.ai/data/all_ai_models.csv`, `stcn.com`,
`news.cn` / `gs.news.cn` / `nmg.xinhuanet.com`, `cww.net.cn`, `ithome.com`,
`cls.cn`, `guancha.cn`, `news.pedaily.cn`, `metax-tech.com`, `scmp.com`,
`nominatim.openstreetmap.org`.

**Blocked or useless:**

| Host | Failure |
|---|---|
| `www.reuters.com` | permanent block, "unable to fetch" |
| `finance.sina.com.cn` | SSL failure |
| `ir.kuaishou.com` | Akamai 403 |
| `bloomberg.com` | 200 but body paywalled — browser only |
| `sec.gov` | refuses undeclared automated tools; **the declared form wants a contact address, which is not ours to publish — do not work around this** |
| `gansu.gansudaily.com.cn` | GBK mojibake |
| `euronews.com` | 406 |

**HKEX JSON API** (this is the highest-value endpoint in the list):

```
# ticker lookup
https://www1.hkexnews.hk/search/prefix.do?callback=cb&lang=EN&type=A&name=<NAME>&market=SEHK

# filing list — narrow t1code/t2code filters return EMPTY; use -2 for all
https://www1.hkexnews.hk/search/titleSearchServlet.do?sortDir=0&sortByOptions=DateTime&category=0&market=SEHK&stockId=<ID>&documentType=-1&fromDate=20260101&toDate=20261231&title=&searchType=0&t1code=-2&t2Gcode=-2&t2code=-2&rowRange=100&lang=EN
```

Known stockIds: Z.ai `1000286748` (2513.HK), MiniMax `1000286746` (00100.HK).

`pdftotext` is at `/opt/homebrew/bin/pdftotext`. **The `-layout` flag is
essential** for tables — plain extraction interleaves columns and produces
unattributable numbers. This nearly put a wrong wattage into the Biren entry.

---

## 4. Task A — COMPLETED: eight labs and eight models

Completed on 2027-01-02 after opening the model cards, technical reports and
developer announcements. The register now has **20 labs and 43 models**. New
developers: `xiaomi-mimo`, `ant-inclusionai`, `huawei-openpangu`, `rednote-dots`,
`shanghai-ai-lab`, `iflytek-spark`, `kuaishou-kwaikat` and
`sensetime-sensenova`. New releases: `mimo-v2-6-pro`, `ling-3-3-flash`,
`openpangu-2-0-pro`, `dots3-note-prev`, `intern-s2-397b`, `spark-x2-6`,
`kat-coder-v2-5-dev` and `sensenova-decision-4b`.

Corrections to the provisional leads, now reflected in the data:

- **Huawei does not support a 910C training join.** Its training section names
  Ascend NPUs and CloudMatrix 384, while Ascend 910C appears in the inference
  results. `trained_on` is empty with `unresolved_origins: [Domestic]`.
- openPangu's licence prohibits use in the EU, so its weights are
  `Open-with-restrictions`, not permissively open.
- iFlytek's entry is the **293B/30B closed cloud Spark-X2.6**, not the separate
  Apache-licensed 4B on-device companion. It is the register's first closed
  release and also carries a domestic, unresolved training origin.
- SenseTime's selected release is SenseNova-Decision-4B, announced 2026-12-23.
- Only seven of the eight lab leads were actually in `candidates.yml`; SenseTime
  was absent. All seven candidate rows are now closed with reasons.
- Empty `trained_on` blocks take **no claimant**, including where
  `unresolved_origins` is present. The validator rejected the first attempt to
  attach one.

Verification after regeneration and a full Quarto render: **278 Python tests,
1,348 R tests, FAIL 0**, and the offline data validator reports no errors. The
hard-coded lab count in `tests/testthat/test-models.R` is now a lower bound.
Stale release/lab counts and hardware superlatives in both YAML files were
updated, including the older Xing4.1 and GLM-5.4 prose that the additions
exposed.

---

## 5. Task B — COMPLETED: four named accelerators

Completed on 2027-01-02. The register now has **19 accelerator SKUs**, adding
`ascend-950pr`, `mtt-s5000`, `siyuan-690` and `zhenwu-m890`.

- **Ascend 950PR:** Huawei's architecture whitepaper supplies the processor's
  two variants, up to 1,784 TFLOPS MXFP4 and 128 GB. The Atlas 350 is the lower
  1,561/112 GB/600 W card configuration; its figures are kept separate. Official
  launch 2026-03-20, with no fabricated production date. SMIC N+3 remains Epoch
  AI's press-grade assessment.
- **MTT S5000:** up to 1,000 dense FP8 TFLOPS, 80 GB and 784 GB/s MTLink, stated
  by Moore Threads on its investor-interaction platform. Its exchange filing
  attests 20,000 cards delivered and powered on for one unnamed customer cluster,
  the company's largest single-cluster batch. That is a delivery, not a production
  date or a factory join.
- **Siyuan 690:** 国海证券's >700 FP16 TFLOPS, 196 GB HBM3 and >890 Gbps figures
  are press grade. Its early-2026 production claim conflicts with September
  Reuters reporting that the part was unreleased; both are recorded. Cambricon's
  own operating update names no individual product, so nothing is promoted to
  operator or filing evidence.
- **Zhenwu M890:** T-Head gives 144 GB HBM, 800 GB/s ICN and FP32 through FP4,
  but no absolute compute rate. Alibaba Cloud distinguishes the 144 GB M890P from
  the 96 GB M890L. The three-times-810E claim is not converted into PFLOPS.

The same Huawei whitepaper falsified the old 950DT roadmap-only prose. That entry
now carries the published maximum 1,034 FP8 TFLOPS and its three variants, with
`as_announced` removed. `MXFP4` was added to the validator's precision enum.

Verification after regeneration and full Quarto render: **278 Python tests,
1,349 R tests, FAIL 0**, and offline validation reports no errors.

**Still untracked:** Enflame, Iluvatar, Hygon, Loongson, Tencent and AMD. These
are broader gaps, not part of the four-target batch. **Nvidia H200 remains
excluded** because the only route found was an SEC 10-Q and sec.gov refuses
automated tools without a contact address we will not publish.

---

## 6. Carried-over items, none user-requested

- `serves_factories` is empty on **every** energy entry, including the new
  Ulanqab one. The load side of the energy layer is unlinked.
- The rendered-payload test skips in CI (it needs `_site/`).
- `FACTORY_STATUS` and `location.precision` are duplicated between the R and
  Python validators.
- A `v1.0-data` tag decision is still open.
- Five Ulanqab operators are named in sources but not entered for want of a
  second source: Huawei Cloud (~20,000 servers, ten years on site), UCloud,
  BDx, and a city PUE below 1.2. They are recorded as leads in the Envision
  entry's `what_it_runs`.

---

## 7. What was completed, for context

Commits `5215329` through `4ad1da4`. Five models; the MetaX C600 note and a
filing-grade Biren BR166; three filing-grade deployments in `applications.yml`;
eight leads into `candidates.yml`; Qingyang corrected to `partially_operating`;
all six stale labs given current money (Z.ai, MiniMax, DeepSeek, Moonshot,
ModelBest, StepFun); a renderer fix where a null compute block silently dropped
its note; and Ulanqab entered as a factory and a power project.

Cluster figures on record, useful for sanity-checking any new claim: **Z.ai
100,000 chips, Meituan 50,000, Baidu 30,000, Xingchen 8,192, DeepSeek 2,048.**
