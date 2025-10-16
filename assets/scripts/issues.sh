#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

OUTPUT_FILE="data/issues.csv"

mkdir -p data

echo "number,created,closed,state,label,milestone,reactions" > "${OUTPUT_FILE}"

# Run gh issue list and capture output
if ! gh issue list \
  --repo ${OWNER}/${REPO} \
  --state all \
  --limit ${LIMIT} \
  --json number,createdAt,closedAt,state,labels,milestone,reactionGroups \
  --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none"),\(.reactionGroups | map(select(.content == "THUMBS_UP") | .users.totalCount) | add // 0)"' \
  | tr '[:upper:]' '[:lower:]' >> "${OUTPUT_FILE}"; then
  echo "::error file=assets/scripts/issues.sh,title=GitHub API Error::Failed to fetch issues from GitHub."
  exit 1
fi

# Validate output has more than just the header
line_count=$(wc -l < "${OUTPUT_FILE}")
if [ "${line_count}" -le 1 ]; then
  echo "::error file=assets/scripts/issues.sh,title=Invalid Output::Output file ${OUTPUT_FILE} has only ${line_count} line(s). Expected more than 1 (header + data)."
  exit 1
fi

echo "Successfully wrote ${line_count} lines to ${OUTPUT_FILE}"
