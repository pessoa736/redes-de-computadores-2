#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")

cleanup() {
    # Mesmo em falha, não deixamos o backend parado pelo experimento.
    "${COMPOSE[@]}" start app1 >/dev/null 2>&1 || true
}
trap cleanup EXIT

printf '%s\n' '--- status inicial e detalhes reais ---'
python3 "$ROOT/tests/status_checks.py" baseline

printf '%s\n' '--- parando somente app1; proxy e app2 permanecem ativos ---'
"${COMPOSE[@]}" stop app1
python3 "$ROOT/tests/status_checks.py" degraded

printf '%s\n' '--- recuperando app1 e verificando histórico ---'
"${COMPOSE[@]}" start app1
python3 "$ROOT/tests/status_checks.py" recovered

printf '%s\n' 'OK: transições de status foram verificadas em runtime.'
