#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

gh issue list \
  --repo ${OWNER}/${REPO} \
  --state all \
  --limit ${LIMIT} \
  --json body,createdAt \
  --jq '.[] | select(.body | startswith("### Bug description\n")) | if (.body | contains("Checking versions of quarto binary dependencies")) then 1 else 0 end' |
  tee >(grep -c '^1$') >/dev/null
  
# 2024-06-18
# With `quarto check`: 662
# Without `quarto check`: 817
