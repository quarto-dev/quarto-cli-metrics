#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_FILE="data/releases.csv"

# Function to check for API errors
check_api_response() {
  local response="$1"
  if echo "${response}" | jq -e '.errors' > /dev/null 2>&1; then
    error_message=$(echo "${response}" | jq -r '.errors[].message' 2>/dev/null || echo "Unknown error")
    echo "::error file=assets/scripts/releases.sh,title=GitHub API Error::${error_message}"
    if echo "${error_message}" | grep -qi "resource.*limit.*exceeded\|rate.*limit"; then
      echo "::error file=assets/scripts/releases.sh,title=Resource Limit Exceeded::Resource limits for this query exceeded."
    fi
    exit 1
  fi
}

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    releases(first: 50, after: $cursor) {
      nodes {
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
  echo "Cursor: ${CURSOR}"
  if [ "${CURSOR}" = "" ]; then
    break
  fi
done

echo "created,name,is_prerelease,download_count" > "${OUTPUT_FILE}"
echo "${RESULTS}" | jq -r '.[] | .createdAt as $date | .isPrerelease as $isPrerelease | .releaseAssets.nodes[] | [$date, .name, $isPrerelease, .downloadCount] | @csv' >> "${OUTPUT_FILE}"

# Validate output has more than just the header
line_count=$(wc -l < "${OUTPUT_FILE}")
if [ "${line_count}" -le 1 ]; then
  echo "::error file=assets/scripts/releases.sh,title=Invalid Output::Output file ${OUTPUT_FILE} has only ${line_count} line(s). Expected more than 1 (header + data)."
  exit 1
fi

echo "Successfully wrote ${line_count} lines to ${OUTPUT_FILE}"
