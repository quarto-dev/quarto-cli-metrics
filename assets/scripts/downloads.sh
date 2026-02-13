#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_DIR="data/downloads"

# Function to check for API errors (returns 1 if rate limited, 2 for other errors, 0 for success)
check_api_response() {
  local response="$1"
  if echo "${response}" | jq -e '.errors' > /dev/null 2>&1; then
    error_message=$(echo "${response}" | jq -r '.errors[].message' 2>/dev/null || echo "Unknown error")
    if echo "${error_message}" | grep -qi "resource.*limit.*exceeded\|rate.*limit\|abuse\|secondary"; then
      echo "::warning file=assets/scripts/downloads.sh,title=Rate Limited::${error_message}"
      return 1
    fi
    echo "::error file=assets/scripts/downloads.sh,title=GitHub API Error::${error_message}"
    return 2
  fi
  return 0
}

# Function to make API call with retry and exponential backoff
make_api_call() {
  local max_retries=5
  local retry=0
  local delay=15
  local response

  while [ $retry -lt $max_retries ]; do
    response=$(gh api graphql "$@" 2>&1)
    check_api_response "${response}"
    local status=$?

    if [ $status -eq 0 ]; then
      echo "${response}"
      return 0
    elif [ $status -eq 1 ]; then
      retry=$((retry + 1))
      echo "::notice::Rate limited. Retry ${retry}/${max_retries} after ${delay}s..." >&2
      sleep "${delay}"
      delay=$((delay * 2))
    else
      echo "${response}"
      return 1
    fi
  done

  echo "::error file=assets/scripts/downloads.sh,title=Max Retries::Exceeded maximum retries (${max_retries}) due to rate limiting."
  return 1
}

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    releases(first: 50, after: $cursor) {
      nodes {
        tagName
        createdAt
        isPrerelease
        releaseAssets(first: 20) {
          nodes {
            name
            downloadCount
          }
        }
      }
      pageInfo {
        hasNextPage
        endCursor
      }
    }
  }
}
'

# Check current rate limit status
echo "Checking GraphQL API rate limit status..."
gh api rate_limit --jq '.resources.graphql | "Remaining: \(.remaining)/\(.limit), Resets: \(.reset | strftime("%Y-%m-%d %H:%M:%S UTC"))"' || true

RESULTS='[]'

PAGE=0
echo "Fetching page ${PAGE}..."
RESPONSE=$(make_api_call -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}") || exit 1
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')

CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
while [ -n "${CURSOR}" ]; do
  sleep 15
  PAGE=$((PAGE + 1))
  echo "Fetching page ${PAGE} (cursor: ${CURSOR:0:10}...)..."
  RESPONSE=$(make_api_call -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}") || exit 1
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
done

mkdir -p "${OUTPUT_DIR}/json"

sorted_json_files=$(find "${OUTPUT_DIR}/json" -name "*.json" -type f | sort -r)
last_json_file=$(head -n 1 <<< "${sorted_json_files}")
last_date=$(basename "${last_json_file}" .json)
next_date=$(date -d "${last_date} +1 day" "+%Y-%m-%d")
current_date=$(date "+%Y-%m-%d" -d "-1 day")

if [ "$(date -d "${current_date}" "+%s")" -gt "$(date -d "${next_date}" "+%s")" ]; then
  next_date="${current_date}"
fi

next_date_epoch=$(date -d "${next_date}" "+%s")
current_date_epoch=$(date -d "${current_date}" "+%s")

if [ "${next_date_epoch}" -gt "${current_date_epoch}" ]; then
  echo "Today's data already exists."
else
  OUTPUT_JSON="${OUTPUT_DIR}/json/${next_date}.json"
  if [ ! -f "${OUTPUT_JSON}" ]; then
    echo "Writing JSON to ${OUTPUT_JSON}"
    echo "${RESULTS}" > "${OUTPUT_JSON}"

    # Validate output has data
    result_count=$(echo "${RESULTS}" | jq '. | length')
    if [ "${result_count}" -le 0 ]; then
      echo "::error file=assets/scripts/downloads.sh,title=Invalid Output::Output file ${OUTPUT_JSON} has no data."
      exit 1
    fi
    echo "Successfully wrote ${result_count} releases to ${OUTPUT_JSON}"
  else
    echo "JSON already exists."
  fi
fi
