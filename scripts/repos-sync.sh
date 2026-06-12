#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd pulp

while IFS=$'\t' read -r name _base_path _url _distribution _architecture _components; do
  echo "Sync deb ${name}"
  pulp_cmd deb repository sync --name "${name}"
done < <(deb_repositories)

while IFS=$'\t' read -r name _base_path _url sync_policy; do
  echo "Sync rpm ${name}"
  pulp_cmd rpm repository sync --name "${name}" --sync-policy "${sync_policy}"
done < <(rpm_repositories)
