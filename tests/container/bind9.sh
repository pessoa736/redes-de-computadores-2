#!/usr/bin/env bash
# Fase 2 — BIND9 (ns2) como secundário do dnsmasq (ns1).
# Roda dentro do lab-client com NET_ADMIN (precisa pegar um lease DHCP).
set -euo pipefail

: "${DNS1:=172.20.0.100}"
: "${DNS2:=172.20.0.101}"
: "${DOMAIN:=DomainExpansion.com}"
: "${CONVERGE_MAX:=40}"
fail=0

ok()  { printf 'OK: %s\n' "$*"; }
bad() { printf 'FALHA: %s\n' "$*" >&2; fail=$((fail + 1)); }

serial() { dig @"$1" +time=2 +tries=1 +short "$DOMAIN" SOA | awk '{print $3}'; }
a_of()   { dig @"$1" +time=2 +tries=1 +short "$2" A | grep -E '^[0-9.]+$' | sort | tr '\n' ' ' | sed 's/ $//'; }
# Erro de rede não pode passar por "nome removido": confirma que o servidor
# respondeu (NXDOMAIN/NOERROR) antes de aceitar uma resposta vazia.
answered() { dig @"$1" +time=2 +tries=1 "$2" A | grep -qE 'status: (NXDOMAIN|NOERROR)'; }

# 1. Seriais convergem (o BIND só puxa a zona quando o serial do ns1 muda).
s1='' s2=''
for _ in $(seq 1 20); do
    s1=$(serial "$DNS1"); s2=$(serial "$DNS2")
    [ -n "$s1" ] && [ "$s1" = "$s2" ] && break
    sleep 1
done
if [ -n "$s1" ] && [ "$s1" = "$s2" ]; then ok "serial SOA igual nos dois servidores ($s1)"
else bad "serial SOA divergente: ns1=$s1 ns2=$s2"; fi

# 2. NS da zona e resposta autoritativa (flag aa) no ns2.
ns=$(dig @"$DNS2" +short "$DOMAIN" NS | sort | tr '\n' ' ')
case "$ns" in *ns1.*ns2.*) ok "ns2 publica NS: $ns" ;; *) bad "NS inesperado no ns2: $ns" ;; esac

for host in ns1 ns2 app-super-fodastico-1 app-super-fodastico-2; do
    name="$host.$DOMAIN"
    r1=$(a_of "$DNS1" "$name"); r2=$(a_of "$DNS2" "$name")
    flags=$(dig @"$DNS2" +norec +noall +comments "$name" A | grep -o 'flags:[^;]*' || true)
    if [ -n "$r2" ] && [ "$r1" = "$r2" ] && printf '%s' "$flags" | grep -qw aa; then
        ok "$name -> ns1=[$r1] ns2=[$r2] autoritativo"
    else
        bad "$name -> ns1=[$r1] ns2=[$r2] flags=[$flags]"
    fi
done

# 3. Os registros falsos do antigo $GENERATE não podem existir.
if [ -z "$(a_of "$DNS2" "app-hyper-fodastico-120.$DOMAIN")" ]; then
    ok "sem registros simulados (app-hyper-fodastico-* não existe)"
else
    bad "ns2 ainda responde registros simulados do \$GENERATE"
fi

# 4. PTR pelo ns2 (zona reversa encaminhada ao ns1).
ip1=$(dig @"$DNS1" +short "app-super-fodastico-1.$DOMAIN" A | head -1)
ptr=$(dig @"$DNS2" +short -x "$ip1" | head -1)
if [ "$ptr" = "app-super-fodastico-1.$DOMAIN." ]; then ok "PTR $ip1 -> $ptr via ns2"
else bad "PTR de $ip1 via ns2 = '$ptr'"; fi

# 5. Convergência: cliente DHCP novo deve aparecer no ns2 sem intervenção.
# Guarda o IP do Docker: o dhclient -r remove todos os IPv4 da eth0 e o
# cliente ficaria sem rede para observar a remoção.
docker_cidr=$(ip -4 -o addr show dev eth0 | awk '{print $4; exit}')
probe="bindprobe-$RANDOM"
printf 'send host-name = "%s";\n' "$probe" > /etc/dhcp/dhclient.conf
dhclient -1 -cf /etc/dhcp/dhclient.conf eth0 2>/dev/null
lease=$(awk '/fixed-address/ {gsub(/;/,"",$2); ip=$2} END {print ip}' /var/lib/dhcp/dhclient.leases)
fqdn="$probe.$DOMAIN"
t0=$(date +%s); t_ns1='' t_ns2=''
for _ in $(seq 1 "$CONVERGE_MAX"); do
    [ -z "$t_ns1" ] && [ "$(a_of "$DNS1" "$fqdn")" = "$lease" ] && t_ns1=$(( $(date +%s) - t0 ))
    if [ "$(a_of "$DNS2" "$fqdn")" = "$lease" ]; then t_ns2=$(( $(date +%s) - t0 )); break; fi
    sleep 1
done
if [ -n "$t_ns2" ]; then
    ok "novo lease $fqdn=$lease apareceu no ns1 em ${t_ns1:-?}s e no ns2 em ${t_ns2}s"
else
    bad "novo lease $fqdn=$lease não chegou ao ns2 em ${CONVERGE_MAX}s (ns1 em ${t_ns1:-nunca}s)"
fi

# 6. Liberação: o nome some dos dois servidores.
dhclient -r -cf /etc/dhcp/dhclient.conf eth0 2>/dev/null || true
ip -4 -o addr show dev eth0 | grep -qF "inet $docker_cidr " || ip address add "$docker_cidr" dev eth0
t0=$(date +%s); gone=''
for _ in $(seq 1 "$CONVERGE_MAX"); do
    if answered "$DNS1" "$fqdn" && answered "$DNS2" "$fqdn" &&
       [ -z "$(a_of "$DNS1" "$fqdn")" ] && [ -z "$(a_of "$DNS2" "$fqdn")" ]; then
        gone=$(( $(date +%s) - t0 )); break
    fi
    sleep 1
done
if [ -n "$gone" ]; then ok "após DHCPRELEASE $fqdn sumiu do ns1 e do ns2 em ${gone}s"
else bad "$fqdn continua publicado após DHCPRELEASE"; fi

[ "$fail" -eq 0 ] && printf 'OK: BIND9 secundário consistente com o dnsmasq.\n'
exit "$fail"
