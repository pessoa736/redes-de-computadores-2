#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
RESULTS="$ROOT/state/test-results/ddns"
mkdir -p "$RESULTS"

current_pool_ip() {
    "${COMPOSE[@]}" exec -T "$1" ip -4 -o addr show dev eth0 | awk '
        {
            split($4, address, "/")
            split(address[1], octet, ".")
            if (octet[1] == 172 && octet[2] == 20 && octet[3] == 0 &&
                octet[4] >= 110 && octet[4] <= 150 && !found) {
                print address[1]
                found = 1
            }
        }'
}

PROXY_CONTAINER=$("${COMPOSE[@]}" ps -q proxy-rev)
test -n "$PROXY_CONTAINER"
PROXY_STARTED_BEFORE=$(docker inspect --format '{{.State.StartedAt}}' "$PROXY_CONTAINER")
APP1_BEFORE=$(current_pool_ip app1)
test -n "$APP1_BEFORE"
printf 'Estado inicial: app1 DHCP=%s proxy_started=%s.\n' \
    "$APP1_BEFORE" "$PROXY_STARTED_BEFORE"

# O proxy permanece intacto; somente o backend é recriado para gerar um lease real.
"${COMPOSE[@]}" up -d --no-deps --force-recreate app1
"$ROOT/tests/test-dhcp.sh"
# shellcheck source=/dev/null
source "$ROOT/state/test-results/dhcp.env"
APP1_AFTER=$APP1_IP
APP2_AFTER=$APP2_IP

if [ "$APP1_AFTER" = "$APP1_BEFORE" ]; then
    printf 'ERRO: a recriação não gerou mudança de IP (%s); o teste não comprova re-resolução.\n' \
        "$APP1_AFTER" >&2
    exit 1
fi
printf 'Novo lease observado: app1 %s -> %s; app2=%s.\n' \
    "$APP1_BEFORE" "$APP1_AFTER" "$APP2_AFTER"

"$ROOT/tests/test-dns.sh"
"$ROOT/tests/test-http.sh"
"$ROOT/tests/test-balance.sh"

PROXY_STARTED_AFTER=$(docker inspect --format '{{.State.StartedAt}}' "$PROXY_CONTAINER")
if [ "$PROXY_STARTED_AFTER" != "$PROXY_STARTED_BEFORE" ]; then
    printf 'ERRO: o proxy reiniciou; o teste deixou de provar re-resolução em processo vivo.\n' >&2
    exit 1
fi
printf 'OK: proxy permaneceu no mesmo processo durante a mudança de IP.\n'

printf 'Reiniciando somente o dnsmasq para testar persistência do estado dinâmico.\n'
"${COMPOSE[@]}" restart dnsmasq
"$ROOT/tests/test-dns.sh"
"$ROOT/tests/test-http.sh"

printf 'APP1_BEFORE=%s\nAPP1_AFTER=%s\nAPP2_AFTER=%s\nPROXY_STARTED=%s\n' \
    "$APP1_BEFORE" "$APP1_AFTER" "$APP2_AFTER" "$PROXY_STARTED_AFTER" \
    > "$RESULTS/proxy.env"
printf 'OK: mudança de IP e restart do dnsmasq preservaram DNS e acesso HTTP.\n'
