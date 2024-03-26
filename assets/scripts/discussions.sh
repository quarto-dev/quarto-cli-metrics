#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'

OUTPUT_FILE="data/discussions.csv"

mkdir -p data

QUERY='
query ($owner: String!, $repo: String!, $cursor: String) {
  repository(name: $repo, owner: $owner) {
    discussions(first: 100, after: $cursor) {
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
RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')

CURSOR=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
while true; do
  PAGE=$((PAGE + 1))
  echo "Fetching page $PAGE"
  RESPONSE=$(gh api graphql -f query="${QUERY}" -f owner="${OWNER}" -f repo="${REPO}" -f cursor="${CURSOR}")
  RESULTS=$(echo "${RESULTS}" | jq --argjson response "${RESPONSE}" '. + $response.data.repository.discussions.nodes')
  CURSOR=$(echo "${RESPONSE}" | jq -r '.data.repository.discussions.pageInfo | select(.hasNextPage == true) | .endCursor')
  echo "Cursor: ${CURSOR}"
  if [ "${CURSOR}" = "" ]; then
    break
  fi
done

echo "number,createdAt,closed,isAnswered,answerChosenAt,category,repliedAt" > "${OUTPUT_FILE}"
echo "${RESULTS}" | jq -r '.[] | "\(.number),\(.createdAt),\(.closed),\(.isAnswered),\(.answerChosenAt),\(.category[]),\(.comments.nodes | if length > 0 then .[].createdAt else null end)"' >> "${OUTPUT_FILE}"
