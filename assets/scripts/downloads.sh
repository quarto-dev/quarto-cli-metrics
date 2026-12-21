#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=assets/scripts/_lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

OWNER='quarto-dev'

SCRIPT='downloads.sh'
REPO=$(require_repo "${SCRIPT}" "${1:-}")
OUTPUT_DIR="data/${REPO}/downloads"
RELEASES_FILE="data/${REPO}/releases.csv"

mkdir -p "data/${REPO}"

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

# Pre-1.0 quarto-cli releases are left out, because neither tidy_downloads.py
# nor index.qmd analyses them. q2 keeps its v0.* releases, which are the
# early part of its 2.0 line. The field names are those of the GraphQL payload
# that earlier snapshots and tidy_downloads.py use.
RESULTS=$(echo "${RELEASES}" | jq --arg repo "${REPO}" '[.[] | select($repo != "quarto-cli" or (.tag_name | startswith("v0.") | not)) | {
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

# Each run writes the snapshot of yesterday (UTC), unless the newest snapshot
# is already that recent. A repository with no snapshot yet
# starts with yesterday's.
# ISO dates compare as strings, and jq dates the same on Linux and macOS.
current_date=$(jq -rn 'now - 86400 | strftime("%Y-%m-%d")')
last_json_file=$(find "${OUTPUT_DIR}/json" -name "*.json" -type f | sort -r | head -n 1)
last_date=$(basename "${last_json_file:-none}" .json)

if [ -n "${last_json_file}" ] && [[ ! "${last_date}" < "${current_date}" ]]; then
  echo "Today's data already exists."
  exit 0
fi

OUTPUT_JSON="${OUTPUT_DIR}/json/${current_date}.json"

echo "Writing JSON to ${OUTPUT_JSON}"
echo "${RESULTS}" >"${OUTPUT_JSON}"
echo "Successfully wrote $(echo "${RESULTS}" | jq 'length') releases to ${OUTPUT_JSON}"
