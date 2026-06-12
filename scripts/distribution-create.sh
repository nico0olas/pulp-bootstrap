#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd pulp

usage() {
  cat <<EOF
Usage:
  $0 <distribution> --repo <repository-name> --publication <publication-href>

Examples:
  $0 baseos-valid \\
    --repo rpm-rocky-9-baseos-x86_64 \\
    --publication /pulp/api/v3/publications/rpm/rpm/<publication-id>/
EOF
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

DISTRIBUTION="${1:-}"
[[ -n "${DISTRIBUTION}" ]] || { usage >&2; exit 1; }
shift

REPO_NAME=""
PUBLICATION_HREF=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)
      [[ -n "${2:-}" ]] || die "--repo requires a repository name"
      REPO_NAME="$2"
      shift 2
      ;;
    --publication)
      [[ -n "${2:-}" ]] || die "--publication requires a publication href"
      PUBLICATION_HREF="$2"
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

[[ -n "${REPO_NAME}" ]] || die "Missing --repo"
[[ -n "${PUBLICATION_HREF}" ]] || die "Missing --publication"

row="$(find_repository "${REPO_NAME}")" || die "Repository ${REPO_NAME} was not found in ${REPOSITORIES_CONFIG}"
IFS=$'\t' read -r kind name base_path _url _meta _extra <<< "${row}"

dist_name="${name}-${DISTRIBUTION}"
full_base_path="${base_path}/${DISTRIBUTION}"

if pulp_cmd "${kind}" distribution show --name "${dist_name}" >/dev/null 2>&1; then
  pulp_cmd "${kind}" distribution update --name "${dist_name}" --publication "${PUBLICATION_HREF}"
else
  pulp_cmd "${kind}" distribution create \
    --name "${dist_name}" \
    --base-path "${full_base_path}" \
    --publication "${PUBLICATION_HREF}"
fi

echo "Distribution: ${dist_name}"
echo "Publication: ${PUBLICATION_HREF}"
echo "URL: ${PULP_CONTENT_ORIGIN}/pulp/content/${full_base_path}/"
