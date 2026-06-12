#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

usage() {
  cat <<EOF
Usage:
  $0

Lists Pulp distributions for DEB and RPM repositories.
Distributions are the URLs consumed by clients. The short name is the suffix
you can reuse with distribution-create.sh and promote.sh.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

require_env
need_cmd pulp
need_cmd jq

repo_map_file="$(mktemp)"
trap 'rm -f "${repo_map_file}"' EXIT

{
  deb_repositories | awk -F '\t' '{ print "deb\t" $1 }'
  rpm_repositories | awk -F '\t' '{ print "rpm\t" $1 }'
} > "${repo_map_file}"

repository_from_distribution() {
  local kind="$1" distribution_name="$2"

  awk -F '\t' -v kind="${kind}" -v dist="${distribution_name}" '
    $1 == kind && index(dist, $2 "-") == 1 {
      if (length($2) > best_len) {
        best_len = length($2)
        best = $2
      }
    }
    END {
      if (best != "") {
        print best
      }
    }
  ' "${repo_map_file}"
}

short_name_from_distribution() {
  local repository="$1" distribution_name="$2"
  local prefix="${repository}-"

  if [[ -n "${repository}" && "${distribution_name}" == "${prefix}"* ]]; then
    printf '%s\n' "${distribution_name#${prefix}}"
  else
    printf '%s\n' "${distribution_name}"
  fi
}

list_kind() {
  local kind="$1"

  pulp_json "${kind}" distribution list --limit 1000 \
    | jq -r --arg kind "${kind}" '
        .[]
        | [
            $kind,
            .name,
            .base_url,
            (.publication // ""),
            (.pulp_created // "")
          ]
        | @tsv
      '
}

{
  list_kind deb
  list_kind rpm
} | sort -k2 | while IFS=$'\t' read -r kind name base_url publication_href created; do
  [[ -n "${name}" ]] || continue
  repository="$(repository_from_distribution "${kind}" "${name}")"
  short_name="$(short_name_from_distribution "${repository}" "${name}")"
  cat <<EOF
Type:        ${kind}
Repository:  ${repository:-unknown}
Name:        ${name}
Short name:  ${short_name}
URL:         ${base_url}
Publication: ${publication_href}
Created:     ${created}
---
EOF
done
