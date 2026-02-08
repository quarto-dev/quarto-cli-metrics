#!/usr/bin/env bash

set -euo pipefail

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_FILE="data/discussions.csv"

mkdir -p data

# Function to check for API errors (returns 1 if rate limited, 2 for other errors, 0 for success)
check_api_response() {
  local response="$1"
  if echo "${response}" | jq -e '.errors' > /dev/null 2>&1; then
    error_message=$(echo "${response}" | jq -r '.errors[].message' 2>/dev/null || echo "Unknown error")
    if echo "${error_message}" | grep -qi "resource.*limit.*exceeded\|rate.*limit\|abuse\|secondary"; then
      echo "::warning file=assets/scripts/discussions.sh,title=Rate Limited::${error_message}"
      return 1
    fi
    echo "::error file=assets/scripts/discussions.sh,title=GitHub API Error::${error_message}"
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

  echo "::error file=assets/scripts/discussions.sh,title=Max Retries::Exceeded maximum retries (${max_retries}) due to rate limiting."
  return 1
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

# Check current rate limit status
echo "Checking GraphQL API rate limit status..."
gh api rate_limit --jq '.resources.graphql | "Remaining: \(.remaining)/\(.limit), Resets: \(.reset | strftime("%Y-%m-%d %H:%M:%S UTC"))"' || true

RESULTS='[]'

PAGE=0
echo "Fetching page ${PAGE}..."
RESPONSE=$(make_api_call -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}") || exit 1
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')

CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
while [ -n "${CURSOR}" ]; do
  sleep 15
  PAGE=$((PAGE + 1))
  echo "Fetching page ${PAGE} (cursor: ${CURSOR:0:10}...)..."
  RESPONSE=$(make_api_call -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}") || exit 1
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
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
