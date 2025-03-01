#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_DIR="data/downloads"

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    releases(first: 100, after: $cursor) {
      nodes {
        tagName
        createdAt
        isPrerelease
        releaseAssets(first: 100) {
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
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')

CURSOR=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
while true; do
  PAGE=$((PAGE + 1))
  echo "Fetching page $PAGE"
  RESPONSE=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}")
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.releases.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.releases.pageInfo | select(.hasNextPage == true) | .endCursor')
  echo "Cursor: ${CURSOR}"
  if [ "${CURSOR}" = "" ]; then
    break
  fi
done

mkdir -p "${OUTPUT_DIR}/json"

last_json_file=$(ls -t "${OUTPUT_DIR}/json/"*.json | head -n 1)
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
  else
    echo "JSON already exists."
  fi
fi
