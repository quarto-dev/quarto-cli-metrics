#!/usr/bin/env bash

set -euo pipefail

# Fetch a q2 release binary and render the dashboard, or a single document,
# with it. Production stays on Quarto 1; this only writes to _site-q2/.
#
#   assets/scripts/q2-check.sh fetch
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

platform() {
  local os arch
  os=$(uname -s)
  arch=$(uname -m)
  case "${os}" in
  Darwin) os='darwin' ;;
  Linux) os='linux' ;;
  *) die "Unsupported platform: ${os}/${arch}. q2 releases cover darwin and linux on amd64 and arm64." ;;
  esac
  case "${arch}" in
  x86_64) arch='amd64' ;;
  arm64 | aarch64) arch='arm64' ;;
  *) die "Unsupported platform: ${os}/${arch}. q2 releases cover darwin and linux on amd64 and arm64." ;;
  esac
  echo "${os}_${arch}"
}

# Set Q2_TAG, Q2_RELEASE_NAME, Q2_ASSET and Q2_RESOLVED for this platform.
resolve_release() {
  local plat release
  plat=$(platform)
  if [ "${Q2_VERSION}" = 'nightly' ]; then
    Q2_TAG='nightly'
  else
    Q2_TAG="v${Q2_VERSION#v}"
  fi

  release=$(gh release view "${Q2_TAG}" --repo "${Q2_REPO}" --json name,assets 2>/dev/null) ||
    die "No q2 release for tag ${Q2_TAG}. Check Q2_VERSION."

  Q2_RELEASE_NAME=$(jq -r '.name' <<<"${release}")
  Q2_ASSET=$(jq -r --arg suffix "-${plat}.tar.gz" \
    '[.assets[].name | select(startswith("q2-") and endswith($suffix))] | first // empty' <<<"${release}")
  [ -n "${Q2_ASSET}" ] || die "Release ${Q2_TAG} has no q2 asset for ${plat}."

  Q2_RESOLVED="${Q2_ASSET#q2-}"
  Q2_RESOLVED="${Q2_RESOLVED%-"${plat}".tar.gz}"
}

# Echo the path of a verified q2 binary, downloading it when not cached.
fetch_q2() {
  local dir="${Q2_CACHE}/${Q2_RESOLVED}"
  local binary="${dir}/bin/q2"

  if [ ! -f "${dir}/${Q2_ASSET}" ]; then
    mkdir -p "${dir}"
    echo "Downloading ${Q2_ASSET} from ${Q2_REPO} ${Q2_TAG}..." >&2
    gh release download "${Q2_TAG}" --repo "${Q2_REPO}" --dir "${dir}" --clobber \
      --pattern "${Q2_ASSET}" --pattern "${Q2_ASSET}.sha256" >&2 ||
      die "Download of ${Q2_ASSET} failed."
  fi

  if ! (cd "${dir}" && shasum -a 256 -c "${Q2_ASSET}.sha256" >/dev/null 2>&1); then
    rm -f "${dir}/${Q2_ASSET}"
    die "Checksum mismatch for ${Q2_ASSET}. Delete ${dir} and retry."
  fi

  if [ ! -x "${binary}" ]; then
    mkdir -p "${dir}/bin"
    tar -xzf "${dir}/${Q2_ASSET}" -C "${dir}/bin" --strip-components "$(tar_depth "${dir}/${Q2_ASSET}")"
    [ -x "${binary}" ] || die "No q2 executable in ${Q2_ASSET}."
  fi

  echo "${binary}"
}

# The number of leading folders above the q2 executable in the tarball.
tar_depth() {
  local entry
  entry=$(tar -tzf "$1" | grep -E '(^|/)q2$' | head -n 1)
  [ -n "${entry}" ] || die "No q2 executable in $1."
  awk -F'/' '{ print NF - 1 }' <<<"${entry}"
}

main() {
  local command="${1:-}"
  case "${command}" in
  fetch)
    local binary
    resolve_release
    binary=$(fetch_q2)
    echo "${Q2_RELEASE_NAME}"
    echo "q2 ${Q2_RESOLVED} at ${binary}"
    "${binary}" --version
    ;;
  *)
    die "Usage: $0 fetch"
    ;;
  esac
}

main "$@"
