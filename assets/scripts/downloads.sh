#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_DIR="data/downloads"

# Function to check for API errors
check_api_response() {
  local response="$1"
  if echo "${response}" | jq -e '.errors' > /dev/null 2>&1; then
    error_message=$(echo "${response}" | jq -r '.errors[].message' 2>/dev/null || echo "Unknown error")
    echo "::error file=assets/scripts/downloads.sh,title=GitHub API Error::${error_message}"
    if echo "${error_message}" | grep -qi "resource.*limit.*exceeded\|rate.*limit"; then
      echo "::error file=assets/scripts/downloads.sh,title=Resource Limit Exceeded::Resource limits for this query exceeded."
    fi
    exit 1
  fi
}

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    releases(first: 25, after: $cursor) {
      nodes {
        tagName
        createdAt
        isPrerelease
        releaseAssets(first: 50) {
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

RESULTS='[]'

PAGE=0
RESPONSE=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}")
check_api_response "${RESPONSE}"
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')

CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
while true; do
  sleep 2
  echo "Cursor: ${CURSOR}"
  PAGE=$((PAGE + 1))
  echo "Fetching page $PAGE"
  RESPONSE=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}")
  check_api_response "${RESPONSE}"
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
  if [ "${CURSOR}" = "" ]; then
    break
  fi
done

mkdir -p "${OUTPUT_DIR}/json"

last_json_file=$(find "${OUTPUT_DIR}/json" -name "*.json" -type f | sort -r | head -n 1)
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
