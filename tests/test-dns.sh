#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")

# Permite usar este teste isoladamente, sem instalar ferramentas em runtime.
"${COMPOSE[@]}" --profile test build lab-client >/dev/null

# shellcheck source=/dev/null
source "$ROOT/state/test-results/dhcp.env"
: "${APP1_IP:?Execute tests/test-dhcp.sh antes do teste de DNS}"
: "${APP2_IP:?Execute tests/test-dhcp.sh antes do teste de DNS}"

"${COMPOSE[@]}" --profile test run --rm \
    -e APP1_IP="$APP1_IP" \
    -e APP2_IP="$APP2_IP" \
    lab-client bash /tests/dns.sh
