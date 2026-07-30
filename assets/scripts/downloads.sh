#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=assets/scripts/_lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

OWNER='quarto-dev'
REPO='quarto-cli'

SCRIPT='downloads.sh'
OUTPUT_DIR="data/downloads"
RELEASES_FILE="data/releases.csv"

mkdir -p data

# Page size stays at 50: GitHub caps the nodes a single query may request, and
# 100 releases x 20 assets exceeds it with "Resource limits for this query
# exceeded". Pagination is cheap now that it is not artificially delayed.
# shellcheck disable=SC2016  # $owner, $repo and $endCursor are GraphQL variables, not shell ones.
QUERY='
query ($owner: String!, $repo: String!, $endCursor: String) {
  repository(name: $repo, owner: $owner) {
    releases(first: 50, after: $endCursor) {
      totalCount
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

rate_limit_status graphql

echo "Fetching releases..."
RESPONSES=$(gh_graphql_paginate "${SCRIPT}" "${QUERY}" -f owner="${OWNER}" -f repo="${REPO}") || exit 1

RESULTS=$(echo "${RESPONSES}" | jq '[.[].data.repository.releases.nodes[]]')

# A third of the snapshots committed before this script used `gh api
# --paginate` are truncated at a page boundary: the hand-rolled cursor loop
# could stop early and still write a partial file, because the only check was
# that the result was non-empty. Compare against the connection's own
# totalCount so a short read fails loudly instead of entering the dataset.
fetched_count=$(echo "${RESULTS}" | jq 'length')
total_count=$(echo "${RESPONSES}" | jq '.[0].data.repository.releases.totalCount')

if [ "${fetched_count}" -ne "${total_count}" ]; then
  echo "::error file=assets/scripts/${SCRIPT},title=Incomplete Fetch::Fetched ${fetched_count} releases but the API reports ${total_count}. Refusing to write truncated data."
  exit 1
fi

echo "Fetched ${fetched_count} releases (API reports ${total_count})."

# data/releases.csv is a snapshot of the current download counts, so it is
# rewritten on every run from the same payload as the daily JSON below.
echo "created,name,is_prerelease,download_count" >"${RELEASES_FILE}"
echo "${RESULTS}" |
  jq -r '.[] | .createdAt as $date | .isPrerelease as $isPrerelease | .releaseAssets.nodes[] | [$date, .name, $isPrerelease, .downloadCount] | @csv' \
    >>"${RELEASES_FILE}"

require_nonempty_csv "${SCRIPT}" "${RELEASES_FILE}"

mkdir -p "${OUTPUT_DIR}/json"

sorted_json_files=$(find "${OUTPUT_DIR}/json" -name "*.json" -type f | sort -r)
last_json_file=$(head -n 1 <<<"${sorted_json_files}")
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
  exit 0
fi

OUTPUT_JSON="${OUTPUT_DIR}/json/${next_date}.json"
if [ -f "${OUTPUT_JSON}" ]; then
  echo "JSON already exists."
  exit 0
fi

echo "Writing JSON to ${OUTPUT_JSON}"
echo "${RESULTS}" >"${OUTPUT_JSON}"
echo "Successfully wrote ${fetched_count} releases to ${OUTPUT_JSON}"
