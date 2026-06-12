#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

usage() {
  cat <<EOF
Usage:
  $0

Lists all Pulp publications for DEB and RPM repositories.
EOF
}

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  usage
  exit 0
fi

[[ $# -eq 0 ]] || die "Unexpected argument: $1"

require_env
need_cmd pulp
need_cmd jq

repo_map_file="$(mktemp)"
trap 'rm -f "${repo_map_file}"' EXIT

{
  pulp_json deb repository list --limit 1000 \
    | jq -r '.[] | [.pulp_href, .name] | @tsv'
  pulp_json rpm repository list --limit 1000 \
    | jq -r '.[] | [.pulp_href, .name] | @tsv'
} > "${repo_map_file}"

repo_name_from_href() {
  local href="$1"
  awk -F '\t' -v href="${href}" '$1 == href { print $2; found = 1; exit } END { exit(found ? 0 : 1) }' "${repo_map_file}" || true
}

version_number_from_href() {
  local href="$1"
  case "${href}" in
    */versions/*/)
      printf '%s\n' "${href}" | sed -E 's#.*/versions/([0-9]+)/$#\1#'
      ;;
    *)
      printf ''
      ;;
  esac
}

list_kind() {
  local kind="$1"

  pulp_json "${kind}" publication list --limit 1000 \
    | jq -r --arg kind "${kind}" '
        .[]
        | [
            $kind,
            .pulp_created,
            .repository,
            .repository_version,
            .pulp_href
          ]
        | @tsv
      '
}

{
  list_kind deb
  list_kind rpm
} | sort -k2 | while IFS=$'\t' read -r kind created repository_href repository_version publication_href; do
  [[ -n "${publication_href}" ]] || continue
  repository_name="$(repo_name_from_href "${repository_href}")"
  version_number="$(version_number_from_href "${repository_version}")"
  cat <<EOF
Type:               ${kind}
Repository:         ${repository_name:-unknown}
Version:            ${version_number:-unknown}
Created:            ${created}
Repository version: ${repository_version}
Publication:        ${publication_href}
---
EOF
done
