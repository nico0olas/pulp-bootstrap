#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd pulp

create_deb_repo() {
  local name="$1" base_path="$2" url="$3" distribution="$4" architecture="$5" components_csv="$6"
  local component_flags=()
  local component

  IFS=',' read -ra components <<< "${components_csv}"
  for component in "${components[@]}"; do
    component_flags+=(--component "${component}")
  done

  if pulp_cmd deb remote show --name "${name}" >/dev/null 2>&1; then
    pulp_cmd deb remote update \
      --name "${name}" \
      --url "${url}" \
      --policy immediate \
      --distribution "${distribution}" \
      --architecture "${architecture}" \
      "${component_flags[@]}"
  else
    pulp_cmd deb remote create \
      --name "${name}" \
      --url "${url}" \
      --policy immediate \
      --distribution "${distribution}" \
      --architecture "${architecture}" \
      "${component_flags[@]}"
  fi

  if pulp_cmd deb repository show --name "${name}" >/dev/null 2>&1; then
    pulp_cmd deb repository update --name "${name}" --remote "${name}"
  else
    pulp_cmd deb repository create --name "${name}" --remote "${name}"
  fi

  echo "Prepared deb repo ${name} -> ${base_path}"
}

create_rpm_repo() {
  local name="$1" base_path="$2" url="$3"

  if pulp_cmd rpm remote show --name "${name}" >/dev/null 2>&1; then
    pulp_cmd rpm remote update --name "${name}" --url "${url}" --policy immediate
  else
    pulp_cmd rpm remote create --name "${name}" --url "${url}" --policy immediate
  fi

  if pulp_cmd rpm repository show --name "${name}" >/dev/null 2>&1; then
    pulp_cmd rpm repository update --name "${name}" --remote "${name}"
  else
    pulp_cmd rpm repository create --name "${name}" --remote "${name}"
  fi

  echo "Prepared rpm repo ${name} -> ${base_path}"
}

while IFS=$'\t' read -r name base_path url distribution architecture components; do
  create_deb_repo "${name}" "${base_path}" "${url}" "${distribution}" "${architecture}" "${components}"
done < <(deb_repositories)

while IFS=$'\t' read -r name base_path url _sync_policy; do
  create_rpm_repo "${name}" "${base_path}" "${url}"
done < <(rpm_repositories)
