#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_FILE="data/discussions.csv"

mkdir -p data

# Function to check for API errors
check_api_response() {
  local response="$1"
  if echo "${response}" | jq -e '.errors' > /dev/null 2>&1; then
    error_message=$(echo "${response}" | jq -r '.errors[].message' 2>/dev/null || echo "Unknown error")
    echo "::error file=assets/scripts/discussions.sh,title=GitHub API Error::${error_message}"
    if echo "${error_message}" | grep -qi "resource.*limit.*exceeded\|rate.*limit"; then
      echo "::error file=assets/scripts/discussions.sh,title=Resource Limit Exceeded::Resource limits for this query exceeded."
    fi
    exit 1
  fi
}

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    discussions(first: 50, after: $cursor) {
      nodes {
        number
        createdAt
        closed
        isAnswered
        answerChosenAt,
        category {
          name
        }
        comments(first: 1) {
          nodes {
            createdAt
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
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')

CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
while true; do
  sleep 5
  echo "Cursor: ${CURSOR}"
  PAGE=$((PAGE + 1))
  echo "Fetching page $PAGE"
  RESPONSE=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}")
  check_api_response "${RESPONSE}"
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
  if [ "${CURSOR}" = "" ]; then
    break
  fi
done

echo "number,createdAt,closed,isAnswered,answerChosenAt,category,repliedAt" > "${OUTPUT_FILE}"
echo "${RESULTS}" | jq -r '.[] | "\(.number),\(.createdAt),\(.closed),\(.isAnswered),\(.answerChosenAt),\(.category[]),\(.comments.nodes | if length > 0 then .[].createdAt else null end)"' >> "${OUTPUT_FILE}"

# Validate output has more than just the header
line_count=$(wc -l < "${OUTPUT_FILE}")
if [ "${line_count}" -le 1 ]; then
  echo "::error file=assets/scripts/discussions.sh,title=Invalid Output::Output file ${OUTPUT_FILE} has only ${line_count} line(s). Expected more than 1 (header + data)."
  exit 1
fi

echo "Successfully wrote ${line_count} lines to ${OUTPUT_FILE}"
