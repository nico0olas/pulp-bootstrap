#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd pulp
need_cmd jq

usage() {
  cat <<EOF
Usage:
  $0 --repo <repository-name> [--version <repository-version>]

Examples:
  $0 --repo rpm-rocky-9-baseos-x86_64
  $0 --repo rpm-rocky-9-baseos-x86_64 --version 1
  $0 --repo deb-debian-12-bookworm-amd64
EOF
}

REPO_NAME=""
VERSION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ -n "${2:-}" ]] || die "--repo requires a repository name"
      REPO_NAME="$2"
      shift 2
      ;;
    --version)
      [[ -n "${2:-}" ]] || die "--version requires a repository version number"
      VERSION="$2"
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

[[ -n "${REPO_NAME}" ]] || { usage >&2; exit 1; }

row="$(find_repository "${REPO_NAME}")" || die "Repository ${REPO_NAME} was not found in ${REPOSITORIES_CONFIG}"
IFS=$'\t' read -r kind name _base_path _url _meta _extra <<< "${row}"

args=(publication create --repository "${name}")
if [[ -n "${VERSION}" ]]; then
  args+=(--version "${VERSION}")
fi

output="$(pulp_json "${kind}" "${args[@]}" 2>&1 || true)"
publication_href="$(printf '%s\n' "${output}" | jq -r '.pulp_href // .created_resources[0] // empty' 2>/dev/null || true)"

if [[ -z "${publication_href}" ]]; then
  task_href="$(printf '%s\n' "${output}" | grep -Eo '/pulp/api/v3/tasks/[^ ]+/' | head -n1 || true)"
  if [[ -n "${task_href}" ]]; then
    publication_href="$(pulp_json show --href "${task_href}" | jq -r '.created_resources[0] // empty')"
  fi
fi

[[ -n "${publication_href}" ]] || {
  printf '%s\n' "${output}" >&2
  die "Could not determine publication href for ${REPO_NAME}"
}

echo "Repository:  ${REPO_NAME}"
echo "Type:        ${kind}"
if [[ -n "${VERSION}" ]]; then
  echo "Version:     ${VERSION}"
else
  echo "Version:     latest"
fi
echo "Publication: ${publication_href}"

