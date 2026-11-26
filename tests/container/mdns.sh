#!/usr/bin/env bash
# Fase 3 — descoberta mDNS/DNS-SD a partir de um cliente da rede do lab.
# Usa as ferramentas do Avahi (avahi-browse/avahi-resolve), que precisam de
# um avahi-daemon local + D-Bus no próprio cliente.
set -euo pipefail

: "${EXPECT_HOSTS:=app-super-fodastico-1 app-super-fodastico-2}"
: "${ABSENT_HOSTS:=}"
fail=0
ok()  { printf 'OK: %s\n' "$*"; }
bad() { printf 'FALHA: %s\n' "$*" >&2; fail=$((fail + 1)); }

# Prova de independência: este cliente NÃO usa ns1/ns2 para .local.
# (O resolv.conf aponta para o DNS embutido do Docker; mDNS vai por multicast.)
mkdir -p /run/dbus
rm -f /run/dbus/pid /run/avahi-daemon/pid
dbus-daemon --system --fork
avahi-daemon --daemonize --no-chroot --no-rlimits
sleep 2

# 1. DNS-SD: navegar _http._tcp e resolver nome, endereço e porta.
browse=$(timeout 15 avahi-browse --resolve --parsable --terminate _http._tcp 2>/dev/null | grep '^=' || true)
printf '%s\n' "$browse" | awk -F';' 'NF {printf "  descoberto: %s -> %s %s:%s %s\n", $4, $7, $8, $9, $10}'

for host in $EXPECT_HOSTS; do
    line=$(printf '%s\n' "$browse" | awk -F';' -v h="$host.local" '$7 == h {print; exit}')
    if [ -z "$line" ]; then bad "$host não apareceu em _http._tcp"; continue; fi
    addr=$(printf '%s' "$line" | cut -d';' -f8)
    port=$(printf '%s' "$line" | cut -d';' -f9)
    [ "$port" = 90 ] && ok "$host anuncia _http._tcp em $addr:$port" || bad "$host porta=$port (esperado 90)"

    # 2. Resolução .local por multicast.
    resolved=$(timeout 10 avahi-resolve --name -4 "$host.local" 2>/dev/null | awk '{print $2}')
    [ -n "$resolved" ] && ok "avahi-resolve $host.local -> $resolved" || bad "avahi-resolve $host.local falhou"

    # 3. Acessar o endpoint descoberto (endereço + porta vindos do mDNS).
    marker="<h1>app${host##*-}</h1>"
    if curl -fsS --max-time 5 "http://$addr:$port/" | grep -qF "$marker"; then
        ok "GET http://$addr:$port/ (descoberto via mDNS) contém $marker"
    else
        bad "endpoint descoberto http://$addr:$port/ não respondeu $marker"
    fi
done

# 4. Serviços que devem ter sumido (teste de desaparecimento).
for host in $ABSENT_HOSTS; do
    if printf '%s\n' "$browse" | awk -F';' -v h="$host.local" '$7 == h {found=1} END {exit !found}'; then
        bad "$host ainda anunciado depois de parado"
    else
        ok "$host não é mais anunciado (serviço parado)"
    fi
done

exit "$fail"
