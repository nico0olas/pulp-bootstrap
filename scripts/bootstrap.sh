#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
ENV_FILE="${ENV_FILE:-${REPO_ROOT}/.env}"

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "ERROR: Missing required command: $1" >&2
    exit 1
  }
}

need_cmd docker

if ! docker compose version >/dev/null 2>&1; then
  echo "ERROR: docker compose plugin is required." >&2
  exit 1
fi

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "ERROR: Missing ${ENV_FILE}."
  echo "Copy .env.example to .env and fill the required values before running bootstrap."
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

required_vars=(
  PULP_FQDN
  PULP_CONTENT_ORIGIN
  PULP_DATA_ROOT
  PULP_STORAGE_DIR
  PULP_POSTGRES_DIR
  PULP_REDIS_DIR
  PULP_CERTS_DIR
  PULP_SECRET_KEY
  POSTGRES_USER
  POSTGRES_PASSWORD
  POSTGRES_DB
  PULP_DEFAULT_ADMIN_PASSWORD
)

missing_vars=()
for var in "${required_vars[@]}"; do
  if [[ -z "${!var:-}" ]]; then
    missing_vars+=("${var}")
  fi
done

if (( ${#missing_vars[@]} > 0 )); then
  echo "ERROR: Missing required variables in ${ENV_FILE}:"
  printf '  - %s\n' "${missing_vars[@]}"
  exit 1
fi

prepare_bind_mount() {
  local source="$1"
  local owner="$2"
  local allow_chown_failure="${3:-false}"

  # Compose manages named volumes. Only bind mounts need host preparation.
  case "${source}" in
    /*|./*|../*|.|..)
      if [[ "${host_os}" == Darwin ]]; then
        mkdir -p "${source}"
        return
      fi
      sudo mkdir -p "${source}"
      sudo chown -R "${owner}" "${source}" || [[ "${allow_chown_failure}" == true ]]
      ;;
  esac
}

host_os="$(uname -s)"
if [[ "${host_os}" == Darwin ]]; then
  # Docker Desktop shares files using the macOS account running it.
  mkdir -p "${PULP_DATA_ROOT}" "${PULP_CERTS_DIR}"
else
  sudo mkdir -p "${PULP_DATA_ROOT}" "${PULP_CERTS_DIR}"
fi
# The storage bind mount hides the upload directory created in the Pulp image.
prepare_bind_mount "${PULP_STORAGE_DIR}/tmp" 700:700
prepare_bind_mount "${PULP_STORAGE_DIR}" 700:700
prepare_bind_mount "${PULP_POSTGRES_DIR}" 26:26
prepare_bind_mount "${PULP_REDIS_DIR}" 999:999 true

if [[ ! -f "${PULP_CERTS_DIR}/tls.crt" || ! -f "${PULP_CERTS_DIR}/tls.key" ]]; then
  echo "ERROR: Missing TLS files:"
  echo "  ${PULP_CERTS_DIR}/tls.crt"
  echo "  ${PULP_CERTS_DIR}/tls.key"
  echo
  echo "For a local test, you can generate a temporary self-signed certificate with:"
  echo
  cat <<EOF
mkdir -p "${PULP_CERTS_DIR}"

openssl req -x509 -nodes -newkey rsa:4096 -days 3000 \\
  -keyout "${PULP_CERTS_DIR}/tls.key" \\
  -out "${PULP_CERTS_DIR}/tls.crt" \\
  -subj "/CN=${PULP_FQDN}" \\
  -addext "subjectAltName=DNS:${PULP_FQDN}"
EOF
  echo
  echo "For production, use a certificate signed by your internal CA."
  exit 1
fi

if [[ ! -f "${PULP_CERTS_DIR}/database_fields.symmetric.key" ]]; then
  echo "ERROR: Missing Pulp database encryption key:"
  echo "  ${PULP_CERTS_DIR}/database_fields.symmetric.key"
  echo
  echo "For a local test, generate it with:"
  echo
  cat <<EOF
openssl rand -base64 32 > "${PULP_CERTS_DIR}/database_fields.symmetric.key"
chmod 600 "${PULP_CERTS_DIR}/database_fields.symmetric.key"
EOF
  echo
  echo "Keep this key. If it changes later, Pulp may not be able to decrypt stored secrets."
  exit 1
fi

chmod +x "${REPO_ROOT}/config/nginx/nginx.sh" "${REPO_ROOT}"/scripts/*.sh

docker compose --env-file "${ENV_FILE}" -f "${REPO_ROOT}/compose.yaml" config >/dev/null
docker compose --env-file "${ENV_FILE}" -f "${REPO_ROOT}/compose.yaml" up -d \
  --scale "pulp_api=${PULP_API_REPLICAS:-1}" \
  --scale "pulp_content=${PULP_CONTENT_REPLICAS:-1}" \
  --scale "pulp_worker=${PULP_WORKER_REPLICAS:-2}"

echo "Pulp is starting. Check status with:"
echo "  curl -k ${PULP_CONTENT_ORIGIN}/pulp/api/v3/status/"
