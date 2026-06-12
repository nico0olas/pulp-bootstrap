#!/usr/bin/env bash
set -euo pipefail

if [[ "${container:-}" == "podman" ]]; then
  NAMESERVER="$(awk '/^nameserver/ { print $2; exit }' /etc/resolv.conf)"
else
  NAMESERVER="$(awk '/^nameserver/ { printf "%s ", $2 }' /etc/resolv.conf)"
fi

export NAMESERVER
echo "Nameserver is: ${NAMESERVER}"

envsubst '$NAMESERVER' < /etc/nginx/nginx.conf.template > /etc/nginx/nginx.conf

for file in /etc/nginx/pulp/*.conf; do
  [ -f "$file" ] || continue
  sed -i 's/pulp-api/$pulp_api:24817/' "$file"
  sed -i 's/pulp-content/$pulp_content:24816/' "$file"
done

exec nginx -g "daemon off;"

