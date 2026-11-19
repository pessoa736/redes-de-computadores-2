#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS="$ROOT/state/test-results"
mkdir -p "$RESULTS"
rm -f "$RESULTS/dhcp.env"
rm -rf "$RESULTS/ddns"
mkdir -p "$RESULTS/ddns"
LOG="$RESULTS/fase-1-$(date -u +%Y%m%dT%H%M%SZ).txt"
: > "$LOG"
failures=0

{
    printf 'Relatório executável da Fase 1 — DDNS funcional\n'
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
run_step 'DHCP inicial nos aplicativos' "$ROOT/tests/test-dhcp.sh"
if [ -s "$RESULTS/dhcp.env" ]; then
    run_step 'DNS inicial com os leases reais' "$ROOT/tests/test-dns.sh"
else
    printf 'RESULTADO: SKIP (DNS inicial sem dhcp.env)\n' | tee -a "$LOG"
    failures=$((failures + 1))
fi
run_step 'Ciclo de vida DDNS com clientes descartáveis' \
    "$ROOT/tests/test-ddns-lifecycle.sh"
run_step 'Expiração por tempo em rede isolada' \
    "$ROOT/tests/test-ddns-expiry.sh"
run_step 'Mudança real de IP, proxy e restart do dnsmasq' \
    "$ROOT/tests/test-ddns-proxy.sh"

cp "$LOG" "$RESULTS/fase-1-latest.txt"
printf '\nRelatório completo: %s\n' "$LOG" | tee -a "$RESULTS/fase-1-latest.txt"
printf 'Falhas: %d\n' "$failures" | tee -a "$RESULTS/fase-1-latest.txt"
[ "$failures" -eq 0 ]
