#!/usr/bin/env bash

set -euo pipefail

# Fetch a q2 release binary and render the dashboard, or a single document,
# with it. Production stays on Quarto 1; this only writes to _site-q2/.
#
#   assets/scripts/q2-check.sh fetch
#   assets/scripts/q2-check.sh [render [file.qmd] [-- q2 render options...]]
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

  if ! release=$(gh release view "${Q2_TAG}" --repo "${Q2_REPO}" --json name,assets 2>&1); then
    if [ "${release}" = 'release not found' ]; then
      die "No q2 release for tag ${Q2_TAG}. Check Q2_VERSION."
    fi
    die "Could not read q2 release ${Q2_TAG} from ${Q2_REPO} with gh: ${release}"
  fi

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

log_header() {
  local input="$1"
  echo "q2: ${Q2_RELEASE_NAME}"
  echo "platform: $(platform)"
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "input: ${input}"
  echo "options: ${*:2}"
  echo
}

# Render index.qmd into _site-q2/, or a single document into
# _site-q2/probes/<name>/, keeping the full q2 output in a log. Arguments
# after the input go to `q2 render` as they are, for example `-M key:value`.
render() {
  local input="${1:-index.qmd}"
  shift || true
  local root output_dir log binary status
  root=$(git rev-parse --show-toplevel)
  [ -f "${input}" ] || die "No input file ${input}."

  # Use the path from the repository root, so that ./index.qmd is the
  # dashboard and a probe is never the root folder, which would copy the
  # whole repository.
  input="$(cd "$(dirname "${input}")" && pwd -P)/$(basename "${input}")"
  case "${input}" in
  "$(cd "${root}" && pwd -P)"/*) input="${input#"$(cd "${root}" && pwd -P)"/}" ;;
  *) die "Input ${input} is outside the repository ${root}." ;;
  esac
  if [ "${input}" != 'index.qmd' ] && [ "$(dirname "${input}")" = '.' ]; then
    die "Probe ${input} is at the repository root. Put probes in their own folder, such as .claude/q2-migration/probes/."
  fi

  if [ "${input}" = 'index.qmd' ]; then
    output_dir="${root}/_site-q2"
    log="${output_dir}/q2-render.log"
  else
    local name
    name=$(basename "${input}" .qmd)
    output_dir="${root}/_site-q2/probes/${name}"
    log="${root}/_site-q2/probes/${name}.log"
  fi
  mkdir -p "${output_dir}"

  resolve_release
  binary=$(fetch_q2)
  log_header "${input}" "$@" >"${log}"

  # q2 renders in a scratch folder, never in the repository: its
  # --output-dir does not move the project's allowed output root, so writing
  # straight to _site-q2/ fails, and the default would overwrite _site/.
  # Sources are copied, not linked, because q2 follows a link to its real
  # path, which falls outside the folder. data/ is only read by Python, so a
  # link is enough there.
  local workdir rendered
  workdir=$(mktemp -d)
  cp -R "${root}/_brand.yml" "${root}/assets" "${workdir}/"
  if [ "${input}" = 'index.qmd' ]; then
    cp "${root}/_quarto.yml" "${root}/index.qmd" "${workdir}/"
    ln -s "${root}/data" "${workdir}/data"
    rendered="${workdir}/_site"
  else
    # A probe lives under .claude/, which q2 excludes from the project. Its
    # whole folder is copied so that files it includes come with it.
    cp -R "${root}/$(dirname "${input}")/." "${workdir}/"
    rendered="${workdir}"
  fi

  status=0
  (cd "${workdir}" && unset VIRTUAL_ENV &&
    uv run --frozen --project "${root}" "${binary}" render "$(basename "${input}")" "$@") >>"${log}" 2>&1 ||
    status=$?
  if [ -d "${rendered}" ]; then
    rsync -a --exclude '/assets' --exclude '/_brand.yml' --exclude '/data' --exclude '/_site' \
      --exclude '*.qmd' --exclude '/_quarto.yml' "${rendered}/" "${output_dir}/"
  fi
  echo "exit: ${status}" >>"${log}"
  echo "q2 render of ${input} exited with ${status}. Log: ${log#"${root}"/}"
  return "${status}"
}

main() {
  local command="${1:-}"
  case "${command}" in
  '' | render)
    shift || true
    local input='index.qmd'
    if [ "$#" -gt 0 ] && [ "$1" != '--' ]; then
      input="$1"
      shift
    fi
    [ "${1:-}" = '--' ] && shift
    render "${input}" "$@"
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
    die "Usage: $0 fetch | render [file.qmd] [-- q2 render options...]"
    ;;
  esac
}

main "$@"
