#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENV_FILE="${ENV_FILE:-${REPO_ROOT}/.env}"

if [[ -f "${ENV_FILE}" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "${ENV_FILE}"
  set +a
fi

PULP_BASE_URL="${PULP_CONTENT_ORIGIN:-https://pulp.internal}"
PULP_DATA_ROOT="${PULP_DATA_ROOT:-/srv/pulp}"
PULP_VENV_DIR="${PULP_VENV_DIR:-${REPO_ROOT}/.venv}"
PULP_CLI_CONFIG="${PULP_CLI_CONFIG:-${REPO_ROOT}/.pulp/cli.toml}"
REPOSITORIES_CONFIG="${REPOSITORIES_CONFIG:-${REPO_ROOT}/config/repositories.yaml}"

case "${PULP_VENV_DIR}" in
  /*) ;;
  *) PULP_VENV_DIR="${REPO_ROOT}/${PULP_VENV_DIR}" ;;
esac

case "${PULP_CLI_CONFIG}" in
  /*) ;;
  *) PULP_CLI_CONFIG="${REPO_ROOT}/${PULP_CLI_CONFIG}" ;;
esac

case "${REPOSITORIES_CONFIG}" in
  /*) ;;
  *) REPOSITORIES_CONFIG="${REPO_ROOT}/${REPOSITORIES_CONFIG}" ;;
esac

if [[ -d "${PULP_VENV_DIR}/bin" ]]; then
  export PATH="${PULP_VENV_DIR}/bin:${PATH}"
fi

die() {
  echo "ERROR: $*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Missing required command: $1"
}

require_yq() {
  need_cmd yq
  yq --version 2>/dev/null | grep -q 'version v4' || die "yq v4 is required. Install mikefarah/yq, not the Python yq wrapper."
}

require_env() {
  [[ -f "${ENV_FILE}" ]] || die "Missing ${ENV_FILE}. Copy .env.example to .env and fill the required values."
}

require_repositories_config() {
  require_yq
  [[ -f "${REPOSITORIES_CONFIG}" ]] || die "Missing repositories config: ${REPOSITORIES_CONFIG}"
}

pulp_cmd() {
  pulp --config "${PULP_CLI_CONFIG}" "$@"
}

pulp_json() {
  pulp_cmd --format json "$@"
}

wait_for_pulp() {
  local attempts="${1:-60}"
  local delay="${2:-5}"

  for _ in $(seq 1 "${attempts}"); do
    if pulp_cmd status >/dev/null 2>&1; then
      return 0
    fi
    sleep "${delay}"
  done

  return 1
}

split_csv_flags() {
  local flag="$1"
  local csv="$2"
  local item
  IFS=',' read -ra items <<< "${csv}"
  for item in "${items[@]}"; do
    printf '%s\n%s\n' "${flag}" "${item}"
  done
}

deb_repositories() {
  require_repositories_config
  yq -r '.repositories.deb[] | [.name, .base_path, .remote.url, .remote.distribution, .remote.architecture, (.remote.components | join(","))] | @tsv' "${REPOSITORIES_CONFIG}"
}

rpm_repositories() {
  require_repositories_config
  yq -r '.repositories.rpm[] | [.name, .base_path, .remote.url, (.remote.sync_policy // "mirror_content_only")] | @tsv' "${REPOSITORIES_CONFIG}"
}

find_repository() {
  local repo="$1"

  while IFS=$'\t' read -r name base_path url distribution architecture components; do
    if [[ "${name}" == "${repo}" ]]; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "deb" "${name}" "${base_path}" "${url}" "${distribution}" "${architecture}:${components}"
      return 0
    fi
  done < <(deb_repositories)

  while IFS=$'\t' read -r name base_path url sync_policy; do
    if [[ "${name}" == "${repo}" ]]; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "rpm" "${name}" "${base_path}" "${url}" "${sync_policy}" "" ""
      return 0
    fi
  done < <(rpm_repositories)

  return 1
}
