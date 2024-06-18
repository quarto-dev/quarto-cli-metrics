#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

gh issue list \
  --repo ${OWNER}/${REPO} \
  --state all \
  --limit ${LIMIT} \
  --json body,createdAt \
  --jq '.[] | select(.createdAt > "2023-05-22T00:00:00Z") | select(.body | startswith("### Bug description\n")) | if (.body | contains("Checking versions of quarto binary dependencies")) then 1 else 0 end' |
  tee >(grep -c '^1$') >(grep -c '^0$') >/dev/null
  
# 2024-06-18
# With `quarto check`: 662 / 581 (after "text area" issue template)
# Without `quarto check`: 817 / 156 (after "text area" issue template)
