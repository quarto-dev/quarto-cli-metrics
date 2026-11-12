#!/usr/bin/env bash

set -euo pipefail

# Fetch a q2 release binary and render the dashboard with it into _site-q2/.
# Production stays on Quarto 1. q2 bugs are left to show as failures.
#
#   assets/scripts/q2-check.sh fetch
#   assets/scripts/q2-check.sh [render] [-- q2 render options...]
#
# Q2_VERSION selects the release: "nightly" (default) or a version such as
# 0.42.0, which maps to tag v0.42.0.

Q2_REPO='quarto-dev/q2'
Q2_VERSION="${Q2_VERSION:-nightly}"
Q2_CACHE="${HOME}/.cache/q2"

die() {
  echo "Error: $*" >&2
  exit 1
}

# Set Q2_PLATFORM to <os>_<arch> as used in q2 release asset names.
detect_platform() {
  local os arch
  os=$(uname -s)
  arch=$(uname -m)
  case "${os}/${arch}" in
  Darwin/x86_64) Q2_PLATFORM='darwin_amd64' ;;
  Darwin/arm64) Q2_PLATFORM='darwin_arm64' ;;
  Linux/x86_64) Q2_PLATFORM='linux_amd64' ;;
  Linux/arm64 | Linux/aarch64) Q2_PLATFORM='linux_arm64' ;;
  *) die "Unsupported platform: ${os}/${arch}. q2 releases cover darwin and linux on amd64 and arm64." ;;
  esac
}

# Set Q2_TAG, Q2_RELEASE_NAME, Q2_ASSET and Q2_RESOLVED for this platform.
resolve_release() {
  local release err
  detect_platform
  if [ "${Q2_VERSION}" = 'nightly' ]; then
    Q2_TAG='nightly'
  else
    Q2_TAG="v${Q2_VERSION#v}"
  fi

  # stderr is kept apart so that stdout stays pure JSON for jq.
  err=$(mktemp)
  if ! release=$(gh release view "${Q2_TAG}" --repo "${Q2_REPO}" --json name,assets 2>"${err}"); then
    local message
    message=$(cat "${err}")
    rm -f "${err}"
    if [ "${message}" = 'release not found' ]; then
      die "No q2 release for tag ${Q2_TAG}. Check Q2_VERSION."
    fi
    die "Could not read q2 release ${Q2_TAG} from ${Q2_REPO} with gh: ${message}"
  fi
  rm -f "${err}"

  Q2_RELEASE_NAME=$(jq -r '.name' <<<"${release}")
  Q2_ASSET=$(jq -r --arg suffix "-${Q2_PLATFORM}.tar.gz" \
    '[.assets[].name | select(startswith("q2-") and endswith($suffix))] | first // empty' <<<"${release}")
  [ -n "${Q2_ASSET}" ] || die "Release ${Q2_TAG} has no q2 asset for ${Q2_PLATFORM}."

  Q2_RESOLVED="${Q2_ASSET#q2-}"
  Q2_RESOLVED="${Q2_RESOLVED%-"${Q2_PLATFORM}".tar.gz}"
}

# Echo the path of a verified q2 binary, downloading it when not cached.
fetch_q2() {
  local dir="${Q2_CACHE}/${Q2_RESOLVED}"
  local binary="${dir}/bin/q2"
  local stamp="${dir}/release-name"

  # A rolling tag such as nightly can be rebuilt under the same asset name.
  # The stamp records which build is cached, so a new one replaces it.
  if [ -f "${stamp}" ] && [ "$(cat "${stamp}")" != "${Q2_RELEASE_NAME}" ]; then
    rm -f "${dir}/${Q2_ASSET}" "${dir}/${Q2_ASSET}.sha256" "${binary}"
  fi

  if [ ! -f "${dir}/${Q2_ASSET}" ] || [ ! -f "${dir}/${Q2_ASSET}.sha256" ]; then
    mkdir -p "${dir}"
    echo "Downloading ${Q2_ASSET} from ${Q2_REPO} ${Q2_TAG}..." >&2
    gh release download "${Q2_TAG}" --repo "${Q2_REPO}" --dir "${dir}" --clobber \
      --pattern "${Q2_ASSET}" --pattern "${Q2_ASSET}.sha256" >&2 ||
      die "Download of ${Q2_ASSET} failed."
  fi

  [ -f "${dir}/${Q2_ASSET}.sha256" ] ||
    die "No checksum file ${Q2_ASSET}.sha256 in release ${Q2_TAG}, so ${Q2_ASSET} cannot be verified. Delete ${dir} and retry."
  local checker check
  if command -v shasum >/dev/null 2>&1; then
    checker=(shasum -a 256 -c)
  elif command -v sha256sum >/dev/null 2>&1; then
    checker=(sha256sum -c)
  else
    die "Neither shasum nor sha256sum is installed, so ${Q2_ASSET} cannot be verified."
  fi
  if ! check=$(cd "${dir}" && "${checker[@]}" "${Q2_ASSET}.sha256" 2>&1); then
    if [[ "${check}" == *"${Q2_ASSET}: FAILED"* ]]; then
      rm -f "${dir}/${Q2_ASSET}"
      die "Checksum mismatch for ${Q2_ASSET}. Removed the bad download; run again."
    fi
    die "Could not verify ${Q2_ASSET} in ${dir}: ${check}"
  fi

  # Extract next to bin/ and move q2 in only once it is complete, so an
  # interrupted extraction never leaves a binary that looks usable.
  if [ ! -x "${binary}" ]; then
    local staging="${dir}/extract"
    mkdir -p "${staging}" "${dir}/bin"
    tar -xzf "${dir}/${Q2_ASSET}" -C "${staging}"
    [ -x "${staging}/q2" ] || die "No q2 executable at the top of ${Q2_ASSET}."
    mv "${staging}/q2" "${binary}"
    rm -rf -- "${staging:?}"
  fi

  printf '%s\n' "${Q2_RELEASE_NAME}" >"${stamp}"
  echo "${binary}"
}

log_header() {
  echo "q2: ${Q2_RELEASE_NAME}"
  echo "platform: ${Q2_PLATFORM}"
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "options: $*"
  echo
}

# Render index.qmd into _site-q2/ and keep the full q2 output in
# _site-q2/q2-render.log. Arguments go to `q2 render` as they are.
render() {
  local root binary log status=0
  root=$(git rev-parse --show-toplevel 2>/dev/null) ||
    die "Not in a git repository. Run the script from the dashboard repository."

  resolve_release
  binary=$(fetch_q2)

  mkdir -p "${root}/_site-q2"
  log="${root}/_site-q2/q2-render.log"
  log_header "$@" >"${log}"
  (cd "${root}" && unset VIRTUAL_ENV &&
    uv run --frozen "${binary}" render index.qmd --output-dir _site-q2 "$@") >>"${log}" 2>&1 ||
    status=$?
  echo "exit: ${status}" >>"${log}"
  echo "q2 render of index.qmd exited with ${status}. Log: _site-q2/q2-render.log"
  return "${status}"
}

main() {
  local command="${1:-}"
  case "${command}" in
  '' | render)
    shift || true
    [ "${1:-}" = '--' ] && shift
    render "$@"
    ;;
  fetch)
    local binary
    resolve_release
    binary=$(fetch_q2)
    echo "${Q2_RELEASE_NAME}"
    echo "q2 ${Q2_RESOLVED} at ${binary}"
    "${binary}" --version
    ;;
  *)
    die "Usage: $0 fetch | [render] [-- q2 render options...]"
    ;;
  esac
}

main "$@"
