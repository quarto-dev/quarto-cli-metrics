#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

OUTPUT_FILE="data/issues.csv"

mkdir -p data

# Function to make API call with retry and exponential backoff
make_api_call() {
  local max_retries=5
  local retry=0
  local delay=15
  local response

  while [ $retry -lt $max_retries ]; do
    if response=$(gh issue list \
      --repo ${OWNER}/${REPO} \
      --state all \
      --limit ${LIMIT} \
      --json number,createdAt,closedAt,state,labels,milestone,reactionGroups \
      --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none"),\(.reactionGroups | map(select(.content == "THUMBS_UP") | .users.totalCount) | add // 0)"' \
      2>&1); then
      echo "${response}"
      return 0
    fi

    if echo "${response}" | grep -qi "rate.*limit\|abuse\|secondary\|resource.*limit.*exceeded"; then
      retry=$((retry + 1))
      echo "::notice::Rate limited. Retry ${retry}/${max_retries} after ${delay}s..." >&2
      sleep "${delay}"
      delay=$((delay * 2))
    else
      echo "::error file=assets/scripts/issues.sh,title=GitHub API Error::${response}"
      return 1
    fi
  done

  echo "::error file=assets/scripts/issues.sh,title=Max Retries::Exceeded maximum retries (${max_retries}) due to rate limiting."
  return 1
}

# Check current rate limit status
echo "Checking REST API rate limit status..."
gh api rate_limit --jq '.resources.core | "Remaining: \(.remaining)/\(.limit), Resets: \(.reset | strftime("%Y-%m-%d %H:%M:%S UTC"))"' || true

echo "number,created,closed,state,label,milestone,reactions" > "${OUTPUT_FILE}"

if ! make_api_call | tr '[:upper:]' '[:lower:]' >> "${OUTPUT_FILE}"; then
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
