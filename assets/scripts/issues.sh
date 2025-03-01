#!/usr/bin/env bash

OWNER='quarto-dev'
REPO='quarto-cli'
LIMIT=50000

OUTPUT_FILE="data/issues.csv"

mkdir -p data

echo "number,created,closed,state,label,milestone,reactions,replied" > "${OUTPUT_FILE}"
gh issue list \
  --repo ${OWNER}/${REPO} \
  --state all \
  --limit ${LIMIT} \
  --json number,createdAt,closedAt,state,labels,milestone,reactionGroups,comments \
  --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none"),\(.reactionGroups | map(select(.content == "THUMBS_UP") | .users.totalCount) | add // 0),\(.comments | if length == 0 then "none" else .[0].createdAt end)"' \
  | tr '[:upper:]' '[:lower:]' >> "${OUTPUT_FILE}"

# --jq '.[] | "\(.number),\(.createdAt),\(.closedAt),\(.state),\(.labels | if length > 0 then .[].name else "none" end),\(.milestone.title // "none"),\(.comments | if length == 0 then "none" else map(select(.authorAssociation == "COLLABORATOR")) | if length > 0 then .[0].createdAt else "none" end)"' \
