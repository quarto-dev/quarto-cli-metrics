#!/usr/bin/env bash

# Shared helpers for the data collection scripts.
# Source with: . "$(dirname "${BASH_SOURCE[0]}")/_lib.sh"

# Echo the remaining quota for a GitHub API resource, e.g. core or graphql.
rate_limit_status() {
  local resource="$1"
  echo "Checking ${resource} API rate limit status..."
  gh api rate_limit \
    --jq ".resources.${resource} | \"Remaining: \(.remaining)/\(.limit), Resets: \(.reset | strftime(\"%Y-%m-%d %H:%M:%S UTC\"))\"" ||
    true
}

# Decide whether a failure is worth retrying.
# 0: retryable, 1: fatal.
_is_retryable() {
  local text="$1"

  # A query that is too expensive is rejected permanently, so it must not be
  # retried even though its message also mentions exceeded limits.
  if echo "${text}" | grep -qi "resource limits for this query"; then
    return 1
  fi

  if echo "${text}" | grep -qi "rate.*limit\|abuse\|secondary\|resource.*limit.*exceeded"; then
    return 0
  fi

  # Transient server-side failures. GitHub returns 502/503/504 under load, and
  # a long pagination is exactly when that happens; treating them as fatal
  # fails the whole run over a blip.
  if echo "${text}" | grep -qiE "HTTP (50[0-9]|429)|couldn't respond to your request in time|timed? ?out|connection reset|unexpected EOF|bad gateway|service unavailable"; then
    return 0
  fi

  return 1
}

# Run a paginated `gh api` call and emit a JSON array of page responses.
#
#   _gh_paginate <script-name> <jq-check> <gh api arguments...>
#
# <jq-check> is a jq filter that must hold for the slurped pages.
# Retries the whole pagination with exponential backoff on rate limits; any
# other failure, including a partial or malformed response, fails immediately
# rather than handing bad data to the caller.
_gh_paginate() {
  local script="$1"
  local check="$2"
  shift 2

  local max_retries=5
  local retry=0
  local delay=15
  local response diagnostics gh_status stderr_file

  stderr_file=$(mktemp)
  # shellcheck disable=SC2064  # Expand stderr_file now, not when the trap runs.
  trap "rm -f '${stderr_file}'" RETURN

  while [ "${retry}" -lt "${max_retries}" ]; do
    # stderr is captured separately: gh writes progress and error text there,
    # and merging it into stdout would corrupt the JSON the caller parses.
    response=$(gh api --paginate --slurp "$@" 2>"${stderr_file}")
    gh_status=$?
    diagnostics=$(cat "${stderr_file}")

    if [ "${gh_status}" -eq 0 ] && [ -z "${diagnostics}" ] &&
      echo "${response}" | jq -e "${check}" >/dev/null 2>&1; then
      echo "${response}"
      return 0
    fi

    # Prefer the GraphQL error messages when the payload parsed, and fall back
    # to whatever gh printed when it did not.
    local message
    message=$(echo "${response}" | jq -r '[.. | objects | select(has("errors")) | .errors[].message] | unique | join("; ")' 2>/dev/null)
    if [ -z "${message}" ] || [ "${message}" = "null" ]; then
      message="${diagnostics}"
    fi

    if ! _is_retryable "${message}"; then
      echo "::error file=assets/scripts/${script},title=GitHub API Error::$(echo "${message}" | head -c 500)" >&2
      return 1
    fi

    retry=$((retry + 1))
    echo "::warning file=assets/scripts/${script},title=Rate Limited::$(echo "${message}" | head -c 200)" >&2
    echo "::notice::Rate limited. Retry ${retry}/${max_retries} after ${delay}s..." >&2
    sleep "${delay}"
    delay=$((delay * 2))
  done

  echo "::error file=assets/scripts/${script},title=Max Retries::Exceeded maximum retries (${max_retries}) due to rate limiting." >&2
  return 1
}

# Run a paginated GraphQL query and emit a JSON array of page responses.
#
#   gh_graphql_paginate <script-name> <query> [gh api arguments...]
#
# To get more than one page, the query must accept an $endCursor: String
# variable and select pageInfo { hasNextPage endCursor }, which is what
# --paginate drives.
gh_graphql_paginate() {
  local script="$1"
  local query="$2"
  shift 2

  _gh_paginate "${script}" 'all(.[]; has("errors") | not)' graphql -f query="${query}" "$@"
}

# Run a paginated REST list request and emit a JSON array of pages.
#
#   gh_rest_paginate <script-name> <endpoint> [gh api arguments...]
gh_rest_paginate() {
  local script="$1"
  shift

  _gh_paginate "${script}" 'all(.[]; type == "array")' "$@"
}

# Fail if a CSV holds nothing beyond its header.
require_nonempty_csv() {
  local script="$1"
  local file="$2"
  local line_count

  line_count=$(wc -l <"${file}")
  if [ "${line_count}" -le 1 ]; then
    echo "::error file=assets/scripts/${script},title=Invalid Output::Output file ${file} has only ${line_count} line(s). Expected more than 1 (header + data)."
    return 1
  fi

  echo "Successfully wrote ${line_count} lines to ${file}"
}

# Check the repository argument of a fetch script and print it.
#
#   REPO=$(require_repo <script-name> "${1:-}")
#
# Each repository has its data under data/<repo>/.
require_repo() {
  local script="$1"
  local repo="$2"

  case "${repo}" in
  quarto-cli | q2)
    echo "${repo}"
    ;;
  *)
    echo "::error file=assets/scripts/${script},title=Invalid Repository::Expected 'quarto-cli' or 'q2' as the first argument, got '${repo}'." >&2
    return 1
    ;;
  esac
}
