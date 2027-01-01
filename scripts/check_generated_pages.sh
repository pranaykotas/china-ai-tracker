#!/usr/bin/env bash
# Fail if a committed profile page no longer matches its data.
#
# Runs the four generators again and compares the result with what is committed.
# The list of page files and of social card files is also compared with the list
# of entries, which catches the page of a removed entry. Cards are not redrawn,
# because their bytes differ between machines. Instead the text each card would
# carry is hashed and compared with images/card-hashes.tsv.
#
# Run from the repo root: scripts/check_generated_pages.sh
# (CI sets PYTHON=python; locally the repo's virtual environment is used.)
set -euo pipefail

PYTHON="${PYTHON:-.venv/bin/python}"

Rscript R/generate_factory_pages.R
Rscript R/generate_accelerator_pages.R
Rscript R/generate_model_pages.R
Rscript R/generate_lab_pages.R

# The "last verified N months ago" note depends on today's date, not on the data,
# so a page that differs only in that note is not stale. The deployed site is
# regenerated at build time and always carries the current note.
without_note() { grep -v -e 'class="staleness-note"' -e '^[[:space:]]*$' || true; }

stale=""
while IFS= read -r line; do
  [ -n "$line" ] || continue
  state="${line:0:2}"
  path="${line:3}"
  if [ "$state" = " M" ] && [[ "$path" == *.qmd ]] &&
     [ "$(git show "HEAD:$path" | without_note)" = "$(without_note < "$path")" ]; then
    git checkout --quiet -- "$path"
    continue
  fi
  stale="$stale  $line"$'\n'
done < <(git status --porcelain --untracked-files=all -- factories accelerators models labs)

mismatched=$("$PYTHON" - <<'PY'
import glob
import yaml

want = set()
for name in ("factories", "accelerators", "labs", "models"):
    with open(f"data/{name}.yml", encoding="utf-8") as f:
        for e in yaml.safe_load(f)[name]:
            want |= {f"{name}/{e['id']}.qmd", f"images/cards/{name}-{e['id']}.png"}
want |= {"images/cards/site.png"}   # the front page's card: no entry to match
# The seven section pages' cards: like the front page's, they match no entry.
# "hubs" is not a layer — it is the 东数西算 siting data, which stood as the energy
# layer until January 2027 — but it has a page, so it has a card.
want |= {f"images/cards/{name}.png" for name in
         ("factories", "accelerators", "labs", "models", "energy", "hubs",
          "applications")}
have = set(glob.glob("images/cards/*.png"))
for name in ("factories", "accelerators", "labs", "models"):
    have |= set(glob.glob(f"{name}/*.qmd"))
for path in sorted(want - have):
    print(f"  missing {path}")
for path in sorted(have - want):
    print(f"  orphan  {path}")
PY
)

hashes=$(mktemp)
Rscript R/generate_social_cards.R --hashes "$hashes" >/dev/null
# A missing or unreadable list must fail too: diff says why on stderr
status=0
changed=$(diff images/card-hashes.tsv "$hashes" 2>&1) || status=$?
if [ "$status" -ne 0 ] && [ -z "$changed" ]; then changed="diff failed with status $status"; fi

failed=0
if [ -n "$changed" ]; then
  echo
  echo "ERROR: social cards are out of date (< committed hash, > hash from the data):"
  echo "$changed"
  echo "Fix: run Rscript R/generate_social_cards.R and commit images/."
  failed=1
fi
if [ -n "$stale" ]; then
  echo
  echo "ERROR: these files are stale (committed copy differs from a fresh generation):"
  printf '%s' "$stale"
  echo "Fix: re-run the generators (R/generate_*_pages.R) and commit the result."
  failed=1
fi
if [ -n "$mismatched" ]; then
  echo
  echo "ERROR: pages or social cards do not match the list of entries:"
  echo "$mismatched"
  echo "Fix: delete each orphan; for a missing file run the page generator or"
  echo "Rscript R/generate_social_cards.R, then commit."
  failed=1
fi
if [ "$failed" -eq 0 ]; then echo "Generated pages and card list match the data."; fi
exit "$failed"
