#!/usr/bin/env bash
# Fase 3 — mDNS: descoberta, resolução .local, acesso ao endpoint,
# desaparecimento/recuperação do anúncio e independência de ns1/ns2.
#
# ATENÇÃO: para app2 e depois dnsmasq+bind9 temporariamente. Um trap
# religa tudo mesmo se uma asserção falhar.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
fail=0

restore() {
    "${COMPOSE[@]}" start dnsmasq bind9 app2 >/dev/null 2>&1 || true
    "${COMPOSE[@]}" --profile lan-sim rm -sf mdns-reflector >/dev/null 2>&1 || true
}
trap restore EXIT

client() { "${COMPOSE[@]}" --profile test run --rm -T "$@" lab-client bash /tests/mdns.sh; }

"${COMPOSE[@]}" --profile test build lab-client >/dev/null

echo "== 1. descoberta com tudo no ar =="
client || fail=$((fail + 1))

echo "== 2. desaparecimento: app2 parado =="
"${COMPOSE[@]}" stop app2 >/dev/null
client -e EXPECT_HOSTS=app-super-fodastico-1 -e ABSENT_HOSTS=app-super-fodastico-2 \
    || fail=$((fail + 1))

echo "== 3. recuperação: app2 de volta =="
"${COMPOSE[@]}" start app2 >/dev/null
# No restart o dhclient (INIT-REBOOT) + probing do Avahi levam ~15-20 s.
# Espera ativa pelo próprio status mDNS do app2 em vez de um sleep fixo.
t0=$(date +%s)
for _ in $(seq 1 30); do
    # python3 em vez de curl: o host (ex.: Ubuntu do lab) pode não ter curl.
    state=$(python3 -c 'import json, urllib.request
print(json.load(urllib.request.urlopen("http://localhost:8082/status", timeout=4))["checks"]["mdns"]["state"])' \
        2>/dev/null || true)
    [ "$state" = READY ] && break
    sleep 2
done
echo "app2 voltou a anunciar por mDNS em $(( $(date +%s) - t0 ))s (estado=$state)"
client || fail=$((fail + 1))

echo "== 4. independência: ns1 (dnsmasq) e ns2 (bind9) parados =="
"${COMPOSE[@]}" stop dnsmasq bind9 >/dev/null
client || fail=$((fail + 1))
"${COMPOSE[@]}" start dnsmasq bind9 >/dev/null
echo "OK: ns1 e ns2 religados"

echo "== 5. outro segmento: cliente na lan-simulada, via refletor mDNS =="
LAN=("${COMPOSE[@]}" --profile lan-sim)
lan_client() { "${LAN[@]}" run --rm -T "$@" lan-client bash /tests/mdns.sh; }
echo "-- 5a. sem refletor: o multicast não atravessa de uma rede para a outra"
"${LAN[@]}" rm -sf mdns-reflector >/dev/null 2>&1 || true
if lan_client -e SKIP_HTTP=1 -e EXPECT_HOSTS= \
        -e ABSENT_HOSTS="app-super-fodastico-1 app-super-fodastico-2"; then
    echo "OK: sem refletor, a lan-simulada não vê os apps"
else
    fail=$((fail + 1))
fi
echo "-- 5b. com refletor: descoberta e resolução atravessam"
"${LAN[@]}" up -d mdns-reflector >/dev/null 2>&1
sleep 5
lan_client -e SKIP_HTTP=1 || fail=$((fail + 1))
"${LAN[@]}" rm -sf mdns-reflector >/dev/null 2>&1 || true

exit "$fail"
