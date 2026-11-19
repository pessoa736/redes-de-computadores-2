#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")

"${COMPOSE[@]}" --profile test build lab-client >/dev/null
"${COMPOSE[@]}" --profile test run --rm lab-client bash /tests/http.sh

# Portas publicadas precisam ser testadas a partir do namespace do host.
# Reutilizamos a mesma imagem, sem depender de curl instalado no host.
docker run --rm \
    --network host \
    -e PUBLISHED_ONLY=1 \
    -v "$ROOT/tests/container:/tests:ro" \
    rc2-lab-client:latest bash /tests/http.sh
