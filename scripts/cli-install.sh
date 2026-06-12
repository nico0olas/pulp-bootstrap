#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_env
need_cmd python3

if [[ ! -x "${PULP_VENV_DIR}/bin/python" ]]; then
  python3 -m venv "${PULP_VENV_DIR}"
fi

"${PULP_VENV_DIR}/bin/python" -m pip install --upgrade pip
"${PULP_VENV_DIR}/bin/python" -m pip install --upgrade "urllib3<2" "pulp-cli[pygments]" pulp-cli-deb

export PATH="${PULP_VENV_DIR}/bin:${PATH}"
need_cmd pulp
mkdir -p "$(dirname "${PULP_CLI_CONFIG}")"

verify_ssl_flag="--no-verify-ssl"
if [[ "${PULP_CLI_VERIFY_SSL:-false}" == "true" ]]; then
  verify_ssl_flag="--verify-ssl"
fi

pulp config create \
  --base-url "${PULP_CONTENT_ORIGIN:-https://pulp.internal}" \
  --username admin \
  --password "${PULP_DEFAULT_ADMIN_PASSWORD}" \
  "${verify_ssl_flag}" \
  --location "${PULP_CLI_CONFIG}" \
  --overwrite

pulp --config "${PULP_CLI_CONFIG}" status
