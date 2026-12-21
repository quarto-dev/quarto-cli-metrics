#!/usr/bin/env bash

set -euo pipefail

# shellcheck source=assets/scripts/_lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

OWNER='quarto-dev'

SCRIPT='discussions.sh'
REPO=$(require_repo "${SCRIPT}" "${1:-}")
OUTPUT_FILE="data/${REPO}/discussions.csv"

mkdir -p "data/${REPO}"

# shellcheck disable=SC2016  # $owner, $repo and $endCursor are GraphQL variables, not shell ones.
QUERY='
query ($owner: String!, $repo: String!, $endCursor: String) {
  repository(name: $repo, owner: $owner) {
    discussions(first: 100, after: $endCursor) {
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

rate_limit_status graphql

echo "Fetching discussions..."
RESPONSES=$(gh_graphql_paginate "${SCRIPT}" "${QUERY}" -f owner="${OWNER}" -f repo="${REPO}") || exit 1

echo "number,createdAt,closed,isAnswered,answerChosenAt,category,repliedAt" >"${OUTPUT_FILE}"
echo "${RESPONSES}" |
  jq -r '[.[].data.repository.discussions.nodes[]] | .[] | "\(.number),\(.createdAt),\(.closed),\(.isAnswered),\(.answerChosenAt),\(.category[]),\(.comments.nodes | if length > 0 then .[].createdAt else null end)"' \
    >>"${OUTPUT_FILE}"

require_nonempty_csv "${SCRIPT}" "${OUTPUT_FILE}"
