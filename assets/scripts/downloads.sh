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

# The GraphQL releases connection stops paginating after 1000 nodes
# (hasNextPage turns false), so it cannot reach the oldest releases.
# The REST list endpoint has no such limit.
# GraphQL is still the source of totalCount, read before the list so that a
# release published in between cannot fail the check below.
# shellcheck disable=SC2016  # $owner and $repo are GraphQL variables, not shell ones.
COUNT_QUERY='
query ($owner: String!, $repo: String!) {
  repository(name: $repo, owner: $owner) {
    releases {
      totalCount
    }
  }
}
'

rate_limit_status graphql
rate_limit_status core

echo "Counting releases..."
COUNT_RESPONSE=$(gh_graphql_paginate "${SCRIPT}" "${COUNT_QUERY}" -f owner="${OWNER}" -f repo="${REPO}") || exit 1
total_count=$(echo "${COUNT_RESPONSE}" | jq '.[0].data.repository.releases.totalCount')

if ! [[ "${total_count}" =~ ^[0-9]+$ ]]; then
  echo "::error file=assets/scripts/${SCRIPT},title=Invalid Count::Expected an integer release count, got '${total_count}'."
  exit 1
fi

echo "Fetching releases..."
RESPONSES=$(gh_rest_paginate "${SCRIPT}" "repos/${OWNER}/${REPO}/releases?per_page=100") || exit 1

# The list uses offset pagination, so a release published during the fetch
# shifts later pages and returns one release twice.
RELEASES=$(echo "${RESPONSES}" | jq '[.[][]] | unique_by(.tag_name)')
fetched_count=$(echo "${RELEASES}" | jq 'length')

if [ "${fetched_count}" -lt "${total_count}" ]; then
  echo "::error file=assets/scripts/${SCRIPT},title=Incomplete Fetch::Fetched ${fetched_count} releases but the API reports ${total_count}. Refusing to write truncated data."
  exit 1
fi

echo "Fetched ${fetched_count} releases (API reports ${total_count})."

# Pre-1.0 releases are left out, because neither tidy_downloads.py nor
# index.qmd analyses them. The field names are those of the GraphQL payload
# that earlier snapshots and tidy_downloads.py use.
RESULTS=$(echo "${RELEASES}" | jq '[.[] | select(.tag_name | startswith("v0.") | not) | {
  tagName: .tag_name,
  createdAt: .created_at,
  isPrerelease: .prerelease,
  releaseAssets: {nodes: [.assets[] | {name, downloadCount: .download_count}]}
}]')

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
echo "Successfully wrote $(echo "${RESULTS}" | jq 'length') releases to ${OUTPUT_JSON}"
