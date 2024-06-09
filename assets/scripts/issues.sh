#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

OUTPUT_FILE="data/issues.csv"

mkdir -p data

echo "number,created,closed,state,label,milestone" > "${OUTPUT_FILE}"
gh issue list \
  --repo ${OWNER}/${REPO} \
  --state all \
  --limit ${LIMIT} \
  --json number,createdAt,closedAt,state,labels,milestone \
  --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none")"' \
  | tr '[:upper:]' '[:lower:]' >> "${OUTPUT_FILE}"
