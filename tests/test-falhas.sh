#!/usr/bin/env bash
# Fase 4 — integração e experimentos de falha.
#
# Injeta uma falha por vez, mede com tests/container/probe.sh e compara o
# observado com o esperado para AQUELA falha:
#   0. linha de base
#   1. ns1 (dnsmasq) parado      -> o que só o ns2 sustenta
#   2. ns2 (bind9) parado        -> só as rotas /ns2/ devem cair
#   3. backend app1 parado       -> balanceamento, latência e recuperação
#      (no start o Docker gera outro MAC -> lease novo: cadeia
#       DHCP -> DDNS ns1 -> AXFR ns2 -> proxy)
#   4. restart total da stack    -> tempo até READY, IPs e leases
#   5. subida limpa (sem state/) -> mesma medição, para comparar com 4
#
# ATENÇÃO: para e religa serviços; o cenário 5 apaga state/dnsmasq e
# state/bind9 (preserva state/test-results). Um trap religa tudo.
set -uo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
fail=0
OUT="$ROOT/state/test-results"
mkdir -p "$OUT"
SUMMARY="$OUT/falhas-resumo.tsv"
printf 'cenario\tverificacao\tesperado\tobservado\tresultado\n' > "$SUMMARY"

restore() { "${COMPOSE[@]}" start dnsmasq bind9 app1 app2 proxy-rev >/dev/null 2>&1 || true; }
trap restore EXIT

"${COMPOSE[@]}" --profile test build lab-client >/dev/null

# ---- utilidades -------------------------------------------------------
# probe <arquivo>: roda a sonda e grava "chave=valor".
probe() {
    timeout 300 "${COMPOSE[@]}" --profile test run --rm -T lab-client bash /tests/probe.sh \
        2>/dev/null | grep -E '^[a-z_0-9]+=' > "$1"
}
val() { sed -n "s/^$2=//p" "$1"; }          # val <arquivo> <chave>
field() { cut -d: -f"$2" <<<"$1"; }          # field <valor> <n>

# check <cenário> <descrição> <esperado> <observado> <regex do esperado>
check() {
    if [[ $4 =~ $5 ]]; then r=PASS; else r=FAIL; fail=$((fail + 1)); fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$r" >> "$SUMMARY"
    printf '  [%s] %s — esperado: %s | observado: %s\n' "$r" "$2" "$3" "$4"
}

lab_json() { timeout 120 python3 "$ROOT/scripts/lab_status.py" --details 2>/dev/null; }
lab_state() {  # lab_state <campo python sobre o JSON>
    lab_json | python3 -c "import json,sys; d=json.load(sys.stdin); print($1)" 2>/dev/null || echo "?"
}

# Espera o agregado ficar GLOBAL READY; devolve os segundos gastos.
wait_ready() {
    local t0=$(date +%s) state
    for _ in $(seq 1 60); do
        state=$(lab_state 'd["global_state"]')
        [ "$state" = READY ] && break
        sleep 3
    done
    echo "$(( $(date +%s) - t0 ))"
}

pool_ip() {
    "${COMPOSE[@]}" exec -T "$1" ip -4 -o addr show dev eth0 2>/dev/null | awk '
        { split($4, a, "/"); split(a[1], o, ".")
          if (o[1] == 172 && o[2] == 20 && o[3] == 0 && o[4] >= 110 && o[4] <= 150) { print a[1]; exit } }'
}
leases() { wc -l < "$ROOT/state/dnsmasq/dnsmasq.leases" 2>/dev/null || echo 0; }
orphans() { awk '$4 == "*"' "$ROOT/state/dnsmasq/dnsmasq.leases" 2>/dev/null | wc -l; }

# Tudo funcionando: usado na base e depois de cada recuperação.
expect_all_ok() {
    local c=$1 f=$2 b
    for r in app1 app2 ns1_app1 ns1_app2 ns2_app1 ns2_app2; do
        check "$c" "http /$r" "200 do app certo" "$(val "$f" "http_$r")" "^200:app${r: -1}:"
    done
    b=$(val "$f" balance)
    check "$c" "balanceamento" "os dois apps, 0 falhas" "$b" "app1:[1-9][0-9]*,app2:[1-9][0-9]*,falhas:0,"
    local s1 s2 eq=diferentes
    s1=$(val "$f" serial_ns1); s2=$(val "$f" serial_ns2)
    [ -n "$s1" ] && [ "$s1" = "$s2" ] && eq=iguais
    check "$c" "serial ns1 = ns2" "iguais" "$eq ($s1/$s2)" '^iguais '
}

# ---- 0. linha de base ---------------------------------------------------
echo "== 0. linha de base =="
wait_ready >/dev/null
probe "$OUT/falhas-0-base.txt"
expect_all_ok base "$OUT/falhas-0-base.txt"
BASE_APP1=$(field "$(val "$OUT/falhas-0-base.txt" dns_ns1_app1)" 3)

# ---- 1. ns1 parado ------------------------------------------------------
echo "== 1. ns1 (dnsmasq) parado =="
"${COMPOSE[@]}" stop dnsmasq >/dev/null 2>&1
sleep 6   # > resolver valid=5s do Nginx: o cache de DNS do proxy expira
f="$OUT/falhas-1-ns1.txt"; probe "$f"
check ns1-parado "dig @ns1" "sem resposta" "$(val "$f" dns_ns1_app1)" '^TIMEOUT$'
check ns1-parado "dig @ns2 app1" "autoritativo, mesmo IP da base" "$(val "$f" dns_ns2_app1)" "^NOERROR:aa:${BASE_APP1}\$"
for r in app1 app2 ns1_app1 ns1_app2; do
    check ns1-parado "http /$r (resolve pelo ns1)" "falha (502)" "$(val "$f" "http_$r")" '^(502|504|000):'
done
for r in ns2_app1 ns2_app2; do
    check ns1-parado "http /$r (resolve pelo ns2)" "200 do app certo" "$(val "$f" "http_$r")" "^200:app${r: -1}:"
done
check ns1-parado "balanceamento /aleatorio/" "continua (upstream mantém os IPs já resolvidos)" \
    "$(val "$f" balance)" "app1:[1-9][0-9]*,app2:[1-9][0-9]*,falhas:0,"
check ns1-parado "status dnsmasq" DOWN "$(lab_state 'd["services"]["dnsmasq"]["state"]')" '^DOWN$'
check ns1-parado "status bind9" "READY (serve a cópia)" "$(lab_state 'd["services"]["bind9"]["state"]')" '^READY$'
check ns1-parado "status proxy" "DEGRADED (rotas /ns2/ vivas)" "$(lab_state 'd["services"]["proxy-rev"]["state"]')" '^DEGRADED$'
"${COMPOSE[@]}" start dnsmasq >/dev/null 2>&1
echo "  recuperação: GLOBAL READY em $(wait_ready)s"
probe "$OUT/falhas-1b-ns1-volta.txt"; expect_all_ok ns1-recuperado "$OUT/falhas-1b-ns1-volta.txt"

# ---- 2. ns2 parado ------------------------------------------------------
echo "== 2. ns2 (bind9) parado =="
"${COMPOSE[@]}" stop bind9 >/dev/null 2>&1
sleep 6
f="$OUT/falhas-2-ns2.txt"; probe "$f"
check ns2-parado "dig @ns2" "sem resposta" "$(val "$f" dns_ns2_app1)" '^TIMEOUT$'
for r in app1 app2 ns1_app1 ns1_app2; do
    check ns2-parado "http /$r" "200 do app certo" "$(val "$f" "http_$r")" "^200:app${r: -1}:"
done
for r in ns2_app1 ns2_app2; do
    check ns2-parado "http /$r" "falha (502)" "$(val "$f" "http_$r")" '^(502|504|000):'
done
check ns2-parado "balanceamento" "intacto" "$(val "$f" balance)" "app1:[1-9][0-9]*,app2:[1-9][0-9]*,falhas:0,"
check ns2-parado "status core/global" "READY/DEGRADED" \
    "$(lab_state 'd["core_state"] + "/" + d["global_state"]')" '^READY/DEGRADED$'
"${COMPOSE[@]}" start bind9 >/dev/null 2>&1
echo "  recuperação: GLOBAL READY em $(wait_ready)s"
probe "$OUT/falhas-2b-ns2-volta.txt"; expect_all_ok ns2-recuperado "$OUT/falhas-2b-ns2-volta.txt"

# ---- 3. backend parado --------------------------------------------------
echo "== 3. backend app1 parado =="
APP1_IP_BEFORE=$(pool_ip app1)
"${COMPOSE[@]}" stop app1 >/dev/null 2>&1
# O ns2 só percebe a remoção no próximo refresh (≤10 s, sem NOTIFY).
t0=$(date +%s)
for _ in $(seq 1 20); do
    [ -z "$("${COMPOSE[@]}" exec -T proxy-rev dig @172.20.0.101 +short +time=1 +tries=1 \
        app-super-fodastico-1.DomainExpansion.com 2>/dev/null)" ] && break
    sleep 1
done
echo "  remoção do app1 chegou ao ns2 em $(( $(date +%s) - t0 ))s"
f="$OUT/falhas-3-app1.txt"; probe "$f"
check app1-parado "dig @ns1 app1 (DHCPRELEASE no stop)" "NXDOMAIN: nome removido" \
    "$(val "$f" dns_ns1_app1)" '^NXDOMAIN:'
check app1-parado "dig @ns2 app1 (AXFR da remoção)" "NXDOMAIN" "$(val "$f" dns_ns2_app1)" '^NXDOMAIN:'
for r in app1 ns1_app1 ns2_app1; do
    check app1-parado "http /$r" "falha" "$(val "$f" "http_$r")" '^(502|504|000):'
done
for r in app2 ns1_app2 ns2_app2; do
    check app1-parado "http /$r" "200 do app2" "$(val "$f" "http_$r")" '^200:app2:'
done
b=$(val "$f" balance)
check app1-parado "balanceamento" "só app2, 0 falhas (failover do Nginx)" "$b" 'app1:0,app2:[1-9][0-9]*,falhas:0,'
max=$(sed -n 's/.*max_s:\([0-9.]*\).*/\1/p' <<<"$b")
check app1-parado "pior latência da amostra" "≤ 3 s (proxy_connect_timeout 2s)" "${max}s" '^(0|1|2|3)(\.[0-9]+)?s$'
check app1-parado "status proxy" DEGRADED "$(lab_state 'd["services"]["proxy-rev"]["state"]')" '^DEGRADED$'
"${COMPOSE[@]}" start app1 >/dev/null 2>&1
t0=$(date +%s)
for _ in $(seq 1 60); do
    python3 -c 'import sys, urllib.request
bodies = []
for _ in range(2):
    try: bodies.append(urllib.request.urlopen("http://localhost:8080/aleatorio/", timeout=3).read().decode())
    except Exception: pass
sys.exit(0 if any("<h1>app1</h1>" in b for b in bodies) else 1)' && break
    sleep 1
done
echo "  app1 voltou ao balanceamento em $(( $(date +%s) - t0 ))s"
wait_ready >/dev/null
APP1_IP_AFTER=$(pool_ip app1)
echo "  lease do app1: $APP1_IP_BEFORE -> $APP1_IP_AFTER (o Docker gera outro MAC a cada start)"
f="$OUT/falhas-3b-app1-volta.txt"; probe "$f"
check lease-app1 "ns1 aponta para o IP atual da interface" "$APP1_IP_AFTER" \
    "$(field "$(val "$f" dns_ns1_app1)" 3)" "^${APP1_IP_AFTER}\$"
check lease-app1 "ns2 acompanhou (AXFR)" "$APP1_IP_AFTER" \
    "$(field "$(val "$f" dns_ns2_app1)" 3)" "^${APP1_IP_AFTER}\$"
expect_all_ok app1-recuperado "$f"

# ---- 4. restart total ---------------------------------------------------
echo "== 4. restart total (lab.sh restart, state/ preservado) =="
L0=$(leases); IPS0="$(pool_ip app1),$(pool_ip app2)"
t0=$(date +%s)
"$ROOT/scripts/lab.sh" restart >/dev/null 2>&1
wait_ready >/dev/null
rt=$(( $(date +%s) - t0 )); IPS1="$(pool_ip app1),$(pool_ip app2)"
echo "  restart: GLOBAL READY em ${rt}s; IPs $IPS0 -> $IPS1; leases $L0 -> $(leases) (órfãos: $(orphans))"
printf 'restart\tREADY_s=%s\tIPs=%s->%s\tleases=%s->%s\torfaos=%s\n' "$rt" \
    "$IPS0" "$IPS1" "$L0" "$(leases)" "$(orphans)" > "$OUT/falhas-4-5-comparacao.tsv"
check restart-total "leases órfãos após o restart" "0 (DHCPRELEASE no stop)" "$(orphans)" '^0$'
probe "$OUT/falhas-4-restart.txt"; expect_all_ok restart-total "$OUT/falhas-4-restart.txt"

# ---- 5. subida limpa ----------------------------------------------------
echo "== 5. subida limpa (sem state/dnsmasq e state/bind9) =="
"${COMPOSE[@]}" --profile test down -v --remove-orphans >/dev/null 2>&1
rm -rf -- "$ROOT/state/dnsmasq" "$ROOT/state/bind9"
mkdir -p "$ROOT/state/dnsmasq" "$ROOT/state/bind9"
t0=$(date +%s)
"${COMPOSE[@]}" up -d >/dev/null 2>&1
wait_ready >/dev/null
ct=$(( $(date +%s) - t0 )); IPS2="$(pool_ip app1),$(pool_ip app2)"
echo "  subida limpa: GLOBAL READY em ${ct}s; IPs $IPS2; leases $(leases) (órfãos: $(orphans))"
printf 'limpa\tREADY_s=%s\tIPs=%s\tleases=%s\torfaos=%s\n' "$ct" \
    "$IPS2" "$(leases)" "$(orphans)" >> "$OUT/falhas-4-5-comparacao.tsv"
probe "$OUT/falhas-5-limpa.txt"; expect_all_ok subida-limpa "$OUT/falhas-5-limpa.txt"

echo
tr '\t' ' ' < "$OUT/falhas-4-5-comparacao.tsv"
echo "Resumo: $SUMMARY"
echo "Falhas: $fail"
exit "$fail"
