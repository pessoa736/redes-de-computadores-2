#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")

"${COMPOSE[@]}" --profile test build lab-client >/dev/null
"${COMPOSE[@]}" --profile test run --rm \
    -e REQUESTS="${REQUESTS:-20}" \
    lab-client bash /tests/balance.sh
