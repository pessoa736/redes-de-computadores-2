#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS="$ROOT/state/test-results"
mkdir -p "$RESULTS"
LOG="$RESULTS/status-$(date -u +%Y%m%dT%H%M%SZ).txt"
: > "$LOG"
failures=0

{
    printf 'Relatório executável de status e detalhes\n'
    printf 'Data UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'Commit: %s\n' "$(git -C "$ROOT" rev-parse --short HEAD)"
} | tee -a "$LOG"

run_step() {
    local name=$1
    shift
    local output status
    printf '\n===== %s =====\n' "$name" | tee -a "$LOG"
    set +e
    output=$("$@" 2>&1)
    status=$?
    set -e
    printf '%s\n' "$output" | tee -a "$LOG"
    if [ "$status" -eq 0 ]; then
        printf 'RESULTADO: PASS (%s)\n' "$name" | tee -a "$LOG"
    else
        printf 'RESULTADO: FAIL (%s, código %d)\n' "$name" "$status" | tee -a "$LOG"
        failures=$((failures + 1))
    fi
}

run_step 'Configuração e sintaxe' "$ROOT/tests/test-config.sh"
run_step 'Status, detalhes, falha e recuperação' "$ROOT/tests/test-status.sh"

cp "$LOG" "$RESULTS/status-latest.txt"
printf '\nRelatório completo: %s\n' "$LOG" | tee -a "$RESULTS/status-latest.txt"
printf 'Falhas: %d\n' "$failures" | tee -a "$RESULTS/status-latest.txt"
[ "$failures" -eq 0 ]
