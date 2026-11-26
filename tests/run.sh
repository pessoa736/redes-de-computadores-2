#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS="$ROOT/state/test-results"
mkdir -p "$RESULTS"
# Um lease de uma execução anterior nunca pode validar a execução atual.
rm -f "$RESULTS/dhcp.env"
LOG="$RESULTS/fase-0-$(date -u +%Y%m%dT%H%M%SZ).txt"
: > "$LOG"
failures=0

{
    printf 'Relatório executável da Fase 0\n'
    printf 'Data UTC: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'Commit: %s\n' "$(git -C "$ROOT" rev-parse --short HEAD)"
    printf 'Diretório: %s\n\n' "$ROOT"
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
run_step 'DHCP nos aplicativos' "$ROOT/tests/test-dhcp.sh"

# Sem os IPs do DHCP, o teste de DNS não tem uma referência confiável.
if [ -s "$RESULTS/dhcp.env" ]; then
    run_step 'DNS com os IPs atuais' "$ROOT/tests/test-dns.sh"
else
    printf '\n===== DNS =====\nRESULTADO: SKIP (DHCP não produziu dhcp.env)\n' | tee -a "$LOG"
    failures=$((failures + 1))
fi

run_step 'Rotas HTTP do proxy' "$ROOT/tests/test-http.sh"
run_step 'HTML, CSS e ativos estáticos' "$ROOT/tests/test-static.sh"
run_step 'Amostra de balanceamento' "$ROOT/tests/test-balance.sh"

cp "$LOG" "$RESULTS/fase-0-latest.txt"
printf '\nRelatório completo: %s\n' "$LOG" | tee -a "$RESULTS/fase-0-latest.txt"
printf 'Falhas: %d\n' "$failures" | tee -a "$RESULTS/fase-0-latest.txt"

if [ "$failures" -ne 0 ]; then
    exit 1
fi
