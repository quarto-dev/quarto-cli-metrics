#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

OUTPUT_FILE="data/releases-dates.csv"

mkdir -p data

echo "published,version" > "${OUTPUT_FILE}"
gh release list \
  --repo ${OWNER}/${REPO} \
  --exclude-drafts \
  --exclude-pre-releases \
  --limit ${LIMIT} \
  --json publishedAt,tagName \
  --jq '.[] | select(.publishedAt >= "2022-07-08T17:48:29Z") | [.publishedAt, .tagName] | @csv' >> "${OUTPUT_FILE}"
