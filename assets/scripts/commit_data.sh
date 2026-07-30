#!/usr/bin/env bash

# Commit whatever changed under data/ and push it to main.
#
#   commit_data.sh "<commit message>"
#
# The data workflows no longer open a pull request per update, so they push
# straight to the default branch. They can overlap, so a push that loses the
# race is rebased onto the new tip and retried rather than failing the run.

set -euo pipefail

COMMIT_MESSAGE="${1:?commit message required}"
BRANCH="${2:-main}"
MAX_RETRIES=5

git config --local user.name "github-actions[bot]"
git config --local user.email "41898282+github-actions[bot]@users.noreply.github.com"

git add data/ || true

if git diff --cached --quiet; then
  echo "No changes to commit"
  exit 0
fi

git commit -m "${COMMIT_MESSAGE}"

retry=0
while [ "${retry}" -lt "${MAX_RETRIES}" ]; do
  if git push origin "HEAD:${BRANCH}"; then
    echo "Pushed to ${BRANCH}"
    exit 0
  fi

  retry=$((retry + 1))
  echo "::notice::Push rejected, rebasing onto ${BRANCH} and retrying (${retry}/${MAX_RETRIES})..."
  git fetch origin "${BRANCH}"
  if ! git rebase "origin/${BRANCH}"; then
    git rebase --abort || true
    echo "::error file=assets/scripts/commit_data.sh,title=Rebase Failed::Could not rebase onto ${BRANCH}."
    exit 1
  fi
done

echo "::error file=assets/scripts/commit_data.sh,title=Push Failed::Exceeded ${MAX_RETRIES} attempts pushing to ${BRANCH}."
exit 1
