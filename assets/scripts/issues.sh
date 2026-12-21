#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=assets/scripts/_lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

OWNER='quarto-dev'
LIMIT=50000

SCRIPT='issues.sh'
REPO=$(require_repo "${SCRIPT}" "${1:-}")
OUTPUT_FILE="data/${REPO}/issues.csv"

mkdir -p "data/${REPO}"

# gh issue list already paginates internally at 100 per page, so there is no
# pagination to hand-roll here; only the rate limit retry is ours.
make_api_call() {
  local max_retries=5
  local retry=0
  local delay=15
  local response

  while [ "${retry}" -lt "${max_retries}" ]; do
    if response=$(gh issue list \
      --repo "${OWNER}/${REPO}" \
      --state all \
      --limit ${LIMIT} \
      --json number,createdAt,closedAt,state,labels,milestone,reactionGroups \
      --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none"),\(.reactionGroups | map(select(.content == "THUMBS_UP") | .users.totalCount) | add // 0)"' \
      2>&1); then
      echo "${response}"
      return 0
    fi

    if grep -qi "rate.*limit\|abuse\|secondary\|resource.*limit.*exceeded" <<<"${response}"; then
      retry=$((retry + 1))
      echo "::notice::Rate limited. Retry ${retry}/${max_retries} after ${delay}s..." >&2
      sleep "${delay}"
      delay=$((delay * 2))
    else
      echo "::error file=assets/scripts/${SCRIPT},title=GitHub API Error::${response}" >&2
      return 1
    fi
  done

  echo "::error file=assets/scripts/${SCRIPT},title=Max Retries::Exceeded maximum retries (${max_retries}) due to rate limiting." >&2
  return 1
}

rate_limit_status core

echo "number,created,closed,state,label,milestone,reactions" >"${OUTPUT_FILE}"

if ! make_api_call | tr '[:upper:]' '[:lower:]' >>"${OUTPUT_FILE}"; then
  echo "::error file=assets/scripts/${SCRIPT},title=GitHub API Error::Failed to fetch issues from GitHub."
  exit 1
fi

require_nonempty_csv "${SCRIPT}" "${OUTPUT_FILE}"
