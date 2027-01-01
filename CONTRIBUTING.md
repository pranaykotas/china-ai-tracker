# Contributing to the China AI Tracker

Corrections and new entries are welcome from researchers, industry analysts and anyone who reads Chinese-language sources closely.

## Quickest route

[Open an issue](https://github.com/pranaykotas/china-ai-tracker/issues/new/choose). Say which entry, what changed, who said so, and give the source and an evidence grade.

Chips, fabs and chip design firms belong to the [China Semiconductor Tracker](https://github.com/pranaykotas/china-semiconductor-tracker). This tracker lists AI accelerator products only.

## Working the intake backlog

[`candidates.yml`](candidates.yml) lists entries the fortnightly digest saw in the news but that the data does not track yet. Every item is an unverified lead: no source there has been opened, and every figure and grade in it is provisional. To turn one into an entry, open the source, grade it against the tables below, and add it to the right `data/*.yml` — the next digest drops the lead automatically once the dataset carries its name. If you decide a lead is not worth tracking, set `status: closed` with a `closed_reason` in the file rather than deleting it; a deleted lead comes back with the next digest that names it.

## Evidence grades

State a grade for each claim you submit.

| Grade | Meaning |
|---|---|
| `filing` | Exchange filing, prospectus, audited report, Federal Register |
| `official` | Government body stating a fact it administers |
| `operator` | The operator or developer stating a fact about itself |
| `press` | Credible journalism, not traceable to a primary document |
| `inferred` | Derived from other figures |

- `inferred` needs an `inference_note` showing the derivation.
- `operator` and `press` claims need a `claimant` and are written in the claimant's voice ("Huawei says", "Reuters reported"). Name the publication or body that reported it, not a portal that reposted it: read the byline, not the masthead.
- A block that states nothing names no `claimant`: there is nothing to credit anyone with, and a page or a CSV row would otherwise compose "<claimant> reported" over an empty field. That covers both shapes — `value: null`, and a named-key block such as `specs` or `compute` whose every figure is empty. The validator rejects a claimant on either, and requires one on neither. Keep the grade, which grades the evidence on the question, and say in the `note` what the sources do give in place of a figure. A block with one figure present and another empty still states something and needs its claimant as usual.
- An investment figure says whether it is `planned`, `committed` or `spent` (`investment.basis`). Only committed and spent money enters the investment total; a figure with no basis counts as planned.
- An investment figure also says what it covers (`investment.scope`): `site`, `phase` or `contract`. Only a `site` figure enters an investment total. A figure with no scope is rejected rather than assumed.
- A published ceiling on what a site's halls could carry goes in `compute.carrying_capacity_flops_p`, never in `compute.claimed_flops_p`. It is totalled on its own and added to no compute total.
- Grades are not quality scores and are never averaged. An entry's grade is the weakest grade among its key facts.
- Epoch AI rows are graded `press`.

## Sourcing standard

Every claim cites a source that you have opened and read. No uncited numbers and no placeholder entries. In order of preference:

1. **Exchange filings**: 招股说明书, annual and interim reports on 巨潮资讯, SSE, SZSE, BSE, HKEXnews.
2. **Government instruments**: NDRC commissioning notices, MIIT plans and scenario lists, provincial 发改委 approvals, National Data Administration publications.
3. **Official and state media**: 科技日报 (check before trusting any claim of a technical breakthrough), 新华社, 人民日报.
4. **Operator primary sources**: model cards on ModelScope and Hugging Face, technical reports, launch materials (always `operator`).
5. **Financial and industry press**: 财联社, 第一财经, 21世纪经济报道, 界面, 量子位, 机器之心; Reuters, Bloomberg, Nikkei Asia, Caixin, SCMP.
6. **Independent technical analysis**: TechInsights, Epoch AI, SemiAnalysis, OpenRouter usage data, Carnegie and CSIS research.

Do not use Wikipedia, Baidu Baike, Zhihu, 网易号 or 搜狐号 reposts, or content farms as the source for a claim. If that is all there is, say so in an issue. "First", "only" and "largest" claims are dropped unless a filing or a named ranking supports them.

## Editing the data directly

1. Edit the relevant file in `data/`, following the existing entries. Never edit `data/model_stats.yml` or the pages in `factories/`, `accelerators/`, `models/` and `labs/`: all of these are generated.
2. Set up Python once: `uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python pyyaml requests pytest`.
3. Run `.venv/bin/python scripts/validate_data.py` and fix any errors.
4. Re-run the matching `Rscript R/generate_*_pages.R`. For a new, renamed or changed entry, also run `Rscript R/generate_social_cards.R`.
5. Commit the data, the pages and the cards. Then run `scripts/check_generated_pages.sh`, which confirms that nothing is stale. The same check runs on every pull request.
6. Open a pull request saying what changed, against which source, at which grade.

A coordinate that the validator rejects as too close to another is a question about
the map's dimensions, which live in one place: `config/map-geometry.yml` holds the
zoom ceiling, the Web Mercator constants and the radius each map draws its pins at.
Both the renderer (`R/helpers.R`, and the map pages through `map_radius_px()`) and
the validator (`scripts/validate_data.py`) read that file and carry no defaults, so
changing a number there changes what is drawn and what is checked together. Never
nudge a coordinate to clear the check.

## Licence

Data contributions are published under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Figures drawn from Epoch AI remain Epoch AI's, under CC BY 4.0, and are cited in its own wording:

> Epoch AI, 'Data on AI models'. Published online at epoch.ai. Retrieved from 'https://epoch.ai/data/ai-models' [online resource]. Accessed [date].
