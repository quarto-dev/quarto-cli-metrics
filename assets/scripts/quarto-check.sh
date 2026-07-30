#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

ISSUES_JSON=$(mktemp)
trap 'rm -f "${ISSUES_JSON}"' EXIT

echo "Fetching issue bodies once for all windows..."
gh issue list \
  --repo "${OWNER}/${REPO}" \
  --state all \
  --limit ${LIMIT} \
  --json body,createdAt \
  >"${ISSUES_JSON}"

calculate_ratio() {
  local date_start=""
  local date_end="$1"
  if [ "$#" -eq 2 ]; then
    date_start="$1"
    date_end="$2"
  fi
  result=$(
    jq -r \
      --arg start "${date_start}" \
      --arg end "${date_end}" \
      '.[]
       | select(.createdAt >= $start)
       | select(.createdAt < $end)
       | select(.body | startswith("### Bug description\n"))
       | if (.body | contains("Checking versions of quarto binary dependencies")) then 1 else 0 end' \
      "${ISSUES_JSON}"
  )
  total=$(echo "${result}" | wc -l)
  count=$(echo "${result}" | grep -c '^1$')
  ratio=$(echo "scale=4; ${count} / ${total} * 100" | bc)
  echo "With 'quarto check': ${ratio}%"
}

calculate_ratio "2023-05-22"
# With 'quarto check': 10.9100%

calculate_ratio "2023-05-22T00:00:00Z" "2024-06-18T00:00:00Z"
# Introduction of the first issue template with "quarto check" section
# With 'quarto check': 78.8000%

calculate_ratio "2024-06-18T00:00:00Z" "2025-03-01T00:00:00Z"
# Setting the "quarto check" section as mandatory
# With 'quarto check': 93.5600%
