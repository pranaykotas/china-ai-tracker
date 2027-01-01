# China AI Tracker

An open, sourced reference map of China's AI sector above the silicon layer: AI data centres, accelerator chips, model developers, model releases, energy hubs and deployed applications.

**Status:** early build.

Maintained by [Pranay Kotasthane](https://pranaykotas.com) at the [Takshashila Institution](https://takshashila.org.in). Sibling project: [China Semiconductor Tracker](https://github.com/pranaykotas/china-semiconductor-tracker).

## Why

Evidence about China's AI buildout is scattered across provincial notices, NDRC announcements, MIIT plans, exchange filings, model release pages and the Chinese industry press. Much of it is in Chinese, often contradicted and rarely corrected once published. This tracker sets out the facts, with a source and an evidence grade for each, so that arguments about China's AI, export controls and India's compute policy have something to stand on.

## How entries enter the data

A fortnightly digest scans the news against the tracked data and files what it finds into [`candidates.yml`](candidates.yml), a committed backlog of entries seen in the news but not yet verified. Every item in it is a lead, not a fact: nothing there has been read past its headline. Working an item — opening its source, grading the evidence, entering it in `data/*.yml` — is how the tracker grows, and a good place to start a contribution.

## The five layers

The site follows Jensen Huang's ["five-layer cake"](https://blogs.nvidia.com/blog/ai-5-layer-cake) (NVIDIA, March 2026). It is a chip vendor's map of a market it sells into: useful, not endorsed.

1. **Energy**: power provisioning for AI-factory clusters.
2. **Chips**: not tracked in this repository. See [fabs-china.pranaykotas.com](https://fabs-china.pranaykotas.com).
3. **Infrastructure** ("AI factories"): intelligent computing centres and AI data centres.
4. **Models**: developers and releases.
5. **Applications**: deployed uses.

A list of accelerator chips, both Chinese and foreign, links the infrastructure and model layers to chip makers.

## Building locally

Validate first, regenerate the profile pages and downloads, then render. A hand
edit to any `data/*.yml` needs the whole sequence; `quarto render` alone leaves
the generated pages and the CSV/JSON downloads behind the data.

```bash
.venv/bin/python scripts/validate_data.py   # --offline skips the cross-repo maker_id check
Rscript R/generate_factory_pages.R
Rscript R/generate_accelerator_pages.R
Rscript R/generate_model_pages.R
Rscript R/generate_lab_pages.R
Rscript R/export_data.R
Rscript R/write_boundary_files.R
Rscript R/generate_social_cards.R
quarto render
```

## Licence

The tracker's own data is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). You are free to use, share and adapt it with attribution. Two things in `data/model_stats.yml` are not the tracker's own.

The Epoch AI rows in that file, and figures attributed to Epoch AI elsewhere on this site, are Epoch AI's, under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/):

> Epoch AI, 'Data on AI models'. Published online at epoch.ai. Retrieved from 'https://epoch.ai/data/ai-models' [online resource]. Accessed [date retrieved, below].

Date retrieved: the `as_of` date at the top of `data/model_stats.yml`. Changes made: the rows are filtered to Chinese organisations and selected columns, and joined to this tracker's model entries; parameter counts are converted to billions where the model pages show them.

The download counts are Hugging Face's own figures, taken from its public model API. This tracker does not license them.
