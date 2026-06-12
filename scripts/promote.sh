#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd pulp
need_cmd jq

REPO_NAME="${1:-}"
SOURCE_DISTRIBUTION="${2:-}"
TARGET_DISTRIBUTION="${3:-}"

[[ -n "${REPO_NAME}" && -n "${SOURCE_DISTRIBUTION}" && -n "${TARGET_DISTRIBUTION}" ]] || die "Usage: $0 <repo> <source-distribution> <target-distribution>"

row="$(find_repository "${REPO_NAME}")" || die "Repository ${REPO_NAME} not found in ${REPOSITORIES_CONFIG}"
IFS=$'\t' read -r kind name base_path _url _meta _extra <<< "${row}"

resolve_distribution_name() {
  local input="$1"

  if pulp_cmd "${kind}" distribution show --name "${input}" >/dev/null 2>&1; then
    printf '%s\n' "${input}"
    return 0
  fi

  if [[ "${input}" == "${name}-"* ]]; then
    printf '%s\n' "${input}"
    return 0
  fi

  printf '%s-%s\n' "${name}" "${input}"
}

distribution_suffix() {
  local input="$1"
  local prefix="${name}-"

  case "${input}" in
    "${prefix}"*) printf '%s\n' "${input#${prefix}}" ;;
    *) printf '%s\n' "${input}" ;;
  esac
}

source_dist_name="$(resolve_distribution_name "${SOURCE_DISTRIBUTION}")"
publication_href="$(pulp_json "${kind}" distribution show --name "${source_dist_name}" | jq -r '.publication // empty')"

[[ -n "${publication_href}" ]] || die "Distribution ${source_dist_name} does not point to a publication"

target_suffix="$(distribution_suffix "${TARGET_DISTRIBUTION}")"
dist_name="${name}-${target_suffix}"
target_base_path="${base_path}/${target_suffix}"

if pulp_cmd "${kind}" distribution show --name "${dist_name}" >/dev/null 2>&1; then
  pulp_cmd "${kind}" distribution update --name "${dist_name}" --publication "${publication_href}"
else
  pulp_cmd "${kind}" distribution create \
    --name "${dist_name}" \
    --base-path "${target_base_path}" \
    --publication "${publication_href}"
fi

echo "Promoted ${name}"
echo "Source distribution: ${source_dist_name}"
echo "Target distribution: ${dist_name}"
echo "Publication: ${publication_href}"
echo "URL: ${PULP_CONTENT_ORIGIN}/pulp/content/${target_base_path}/"
