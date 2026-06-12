#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

usage() {
  cat <<EOF
Usage:
  $0 [--names-only]

Lists repositories declared in config/repositories.yaml.
Use these names with scripts/publication-create.sh, scripts/distribution-create.sh and scripts/promote.sh.
EOF
}

NAMES_ONLY=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --names-only)
      NAMES_ONLY=true
      shift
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

require_repositories_config

if [[ "${NAMES_ONLY}" == "true" ]]; then
  yq -r '.repositories.deb[].name, .repositories.rpm[].name' "${REPOSITORIES_CONFIG}"
  exit 0
fi

printf '%-5s %-45s %s\n' "TYPE" "NAME" "BASE_PATH"

while IFS=$'\t' read -r name base_path _url _distribution _architecture _components; do
  printf '%-5s %-45s %s\n' "deb" "${name}" "${base_path}"
done < <(deb_repositories)

while IFS=$'\t' read -r name base_path _url _sync_policy; do
  printf '%-5s %-45s %s\n' "rpm" "${name}" "${base_path}"
done < <(rpm_repositories)
