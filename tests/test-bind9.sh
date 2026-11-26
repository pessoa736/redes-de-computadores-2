#!/usr/bin/env bash
# Fase 2 — valida o BIND9 (ns2): configuração, estabilidade, restart e
# replicação a partir do dnsmasq (ns1). Cria um lease DHCP descartável.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
fail=0

"${COMPOSE[@]}" --profile test build lab-client >/dev/null

echo "== named-checkconf dentro do container =="
if "${COMPOSE[@]}" exec -T bind9 named-checkconf /etc/bind/named.conf; then
    echo "OK: configuração do BIND válida"
else
    echo "FALHA: named-checkconf" >&2; fail=$((fail + 1))
fi

check_stable() {
    local cid restarts running
    cid=$("${COMPOSE[@]}" ps -q bind9)
    restarts=$(docker inspect -f '{{.RestartCount}}' "$cid")
    running=$(docker inspect -f '{{.State.Running}}' "$cid")
    if [ "$running" = true ] && [ "$restarts" = 0 ]; then
        echo "OK: bind9 rodando sem loop de restart ($1)"
    else
        echo "FALHA: bind9 running=$running restarts=$restarts ($1)" >&2
        fail=$((fail + 1))
    fi
}

check_stable "antes do teste"

echo "== replicação ns1 -> ns2 =="
"${COMPOSE[@]}" --profile test run --rm -T --cap-add NET_ADMIN \
    lab-client bash /tests/bind9.sh || fail=$((fail + 1))

echo "== restart do BIND9 =="
"${COMPOSE[@]}" restart bind9 >/dev/null
sleep 8
check_stable "após restart"
"${COMPOSE[@]}" --profile test run --rm -T lab-client bash -c '
    s1=$(dig @172.20.0.100 +short DomainExpansion.com SOA | cut -d" " -f3)
    s2=$(dig @172.20.0.101 +short DomainExpansion.com SOA | cut -d" " -f3)
    a=$(dig @172.20.0.101 +short app-super-fodastico-1.DomainExpansion.com A)
    echo "serial ns1=$s1 ns2=$s2 app1@ns2=$a"
    [ -n "$a" ] && [ "$s1" = "$s2" ]' \
    && echo "OK: ns2 responde a zona após restart" \
    || { echo "FALHA: ns2 não respondeu após restart" >&2; fail=$((fail + 1)); }

exit "$fail"
