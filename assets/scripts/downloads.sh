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

last_json_file=$(ls -t "${OUTPUT_DIR}/json/"*.json | head -n 1)
last_date=$(basename "$last_json_file" .json)
next_date=$(date -j -f "%Y-%m-%d" -v+1d "${last_date}" "+%Y-%m-%d")
next_date_epoch=$(date -j -f "%Y-%m-%d" "${next_date}" "+%s")
current_date_epoch=$(date -j -f "%Y-%m-%d" "$(date "+%Y-%m-%d")" "+%s")

if [ "${next_date_epoch}" -gt "${current_date_epoch}" ]; then
  echo "Today's data already exists."
  exit 0
fi

next_date=$(date -d "yesterday" "+%Y-%m-%d")

mkdir -p "${OUTPUT_DIR}/json"
OUTPUT_JSON="${OUTPUT_DIR}/json/${next_date}.json"
if [ ! -f "${OUTPUT_JSON}" ]; then
  echo "${RESULTS}" > "${OUTPUT_JSON}"
else
  echo "JSON already exists."
fi

mkdir -p "${OUTPUT_DIR}/csv"
OUTPUT_CSV="${OUTPUT_DIR}/csv/${next_date}.csv"
if [ ! -f "${OUTPUT_CSV}" ]; then
  echo "date,version,name,is_prerelease,download_count" > "${OUTPUT_CSV}"
  echo "${RESULTS}" | jq --arg date "${next_date}" -r '.[] | $date as $date | .tagName as $version | .isPrerelease as $isPrerelease | .releaseAssets.nodes[] | [$date, $version, .name, $isPrerelease, .downloadCount] | @csv' >> "${OUTPUT_CSV}"
else
  echo "CSV already exists."
fi

exit 0
