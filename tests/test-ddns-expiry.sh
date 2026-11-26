#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
RESULTS="$ROOT/state/test-results/ddns/expiry"
IMAGE=rc2-lab-client:latest
DNS_IMAGE=jpillora/dnsmasq:latest
NETWORK="rc2-ddns-expiry-$$"
DNS_NAME="rc2-ddns-expiry-dns-$$"
CLIENT_NAME="rc2-ddns-expiry-client-$$"
CLIENT_HOST=cliente-expira
FQDN="$CLIENT_HOST.DomainExpansion.test"
mkdir -p "$RESULTS"
rm -f "$RESULTS/A.env"

cleanup() {
    docker logs --timestamps "$DNS_NAME" > "$RESULTS/dnsmasq.log" 2>&1 || true
    docker exec "$DNS_NAME" cat /tmp/dnsmasq.leases \
        > "$RESULTS/dnsmasq.leases" 2>/dev/null || true
    docker rm -f "$CLIENT_NAME" "$DNS_NAME" >/dev/null 2>&1 || true
    docker network rm "$NETWORK" >/dev/null 2>&1 || true
}
trap cleanup EXIT

cat > "$RESULTS/dnsmasq.conf" <<'EOF'
no-resolv
no-hosts
domain=DomainExpansion.test
local=/DomainExpansion.test/
auth-zone=DomainExpansion.test,172.31.250.0/24
auth-server=ns.DomainExpansion.test,172.31.250.2
host-record=ns.DomainExpansion.test,172.31.250.2
expand-hosts
interface=eth0
# O dnsmasq 2.80 impõe um mínimo de dois minutos para o lease.
dhcp-range=172.31.250.100,172.31.250.110,255.255.255.0,2m
dhcp-option=option:router,172.31.250.1
dhcp-option=option:dns-server,172.31.250.2
dhcp-leasefile=/tmp/dnsmasq.leases
log-facility=-
log-dhcp
EOF

docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml" \
    --profile test build lab-client >/dev/null
docker network create --driver bridge --subnet 172.31.250.0/24 "$NETWORK" >/dev/null
docker run -d \
    --name "$DNS_NAME" \
    --network "$NETWORK" \
    --ip 172.31.250.2 \
    --cap-add NET_ADMIN \
    -v "$RESULTS/dnsmasq.conf:/etc/dnsmasq.conf:ro" \
    --entrypoint /usr/sbin/dnsmasq \
    "$DNS_IMAGE" --keep-in-foreground --conf-file=/etc/dnsmasq.conf >/dev/null

# O daemon precisa estar pronto antes do DHCPDISCOVER do cliente.
for ((attempt = 1; attempt <= 20; attempt++)); do
    if [ "$(docker inspect --format '{{.State.Running}}' "$DNS_NAME" 2>/dev/null)" != true ]; then
        docker logs "$DNS_NAME" >&2 || true
        exit 1
    fi
    if docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
        @172.31.250.2 +time=1 +tries=1 +short ns.DomainExpansion.test A 2>/dev/null |
        grep -Fx 172.31.250.2 >/dev/null; then
        break
    fi
    [ "$attempt" -lt 20 ] || {
        printf 'ERRO: dnsmasq da rede de expiração não ficou pronto.\n' >&2
        exit 1
    }
    sleep 1
done

docker run -d \
    --name "$CLIENT_NAME" \
    --hostname "$CLIENT_HOST" \
    --network "$NETWORK" \
    --cap-add NET_ADMIN \
    -e SLOT=A \
    -e RESULTS_DIR=/results \
    -v "$ROOT/tests/container:/tests:ro" \
    -v "$RESULTS:/results" \
    --entrypoint bash \
    "$IMAGE" /tests/ddns-client.sh >/dev/null

for ((attempt = 1; attempt <= 45; attempt++)); do
    [ -s "$RESULTS/A.env" ] && break
    if [ "$(docker inspect --format '{{.State.Running}}' "$CLIENT_NAME" 2>/dev/null)" != true ]; then
        docker logs "$CLIENT_NAME" >&2 || true
        exit 1
    fi
    [ "$attempt" -lt 45 ] || {
        printf 'ERRO: cliente da expiração não obteve lease em 45s.\n' >&2
        exit 1
    }
    sleep 1
done

IP=$(awk -F= '$1 == "LEASE_IP" {print $2}' "$RESULTS/A.env")
test -n "$IP"
actual=$(docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
    @172.31.250.2 +time=2 +tries=1 +short "$FQDN" A | sort -u)
if [ "$actual" != "$IP" ]; then
    printf 'ERRO: registro inicial da expiração esperado=%s observado=%s.\n' \
        "$IP" "${actual:-<vazio>}" >&2
    exit 1
fi
printf 'Lease curto registrado: %s -> %s.\n' "$FQDN" "$IP"

# Com lease de 2m, o dnsmasq anuncia T1=1m. Aguardamos um DHCPREQUEST/ACK
# periódico real antes de desligar o cliente para testar a expiração.
initial_acks=$(docker logs "$DNS_NAME" 2>&1 |
    awk '/DHCPACK\(eth0\)/ {count++} END {print count + 0}')
renew_start=$(date +%s)
renewed=0
for ((attempt = 1; attempt <= 90; attempt++)); do
    current_acks=$(docker logs "$DNS_NAME" 2>&1 |
        awk '/DHCPACK\(eth0\)/ {count++} END {print count + 0}')
    if [ "$current_acks" -gt "$initial_acks" ]; then
        renewed=1
        break
    fi
    sleep 1
done
if [ "$renewed" -ne 1 ]; then
    printf 'ERRO: nenhum ACK de renovação apareceu em 90s (inicial=%s atual=%s).\n' \
        "$initial_acks" "$current_acks" >&2
    exit 1
fi
actual=$(docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
    @172.31.250.2 +time=2 +tries=1 +short "$FQDN" A | sort -u)
if [ "$actual" != "$IP" ]; then
    printf 'ERRO: renovação alterou o nome inesperadamente: esperado=%s observado=%s.\n' \
        "$IP" "${actual:-<vazio>}" >&2
    exit 1
fi
printf 'OK: renovação periódica observada após aproximadamente %ds, mantendo %s.\n' \
    "$(($(date +%s) - renew_start))" "$IP"

# SIGKILL não executa dhclient -r: o registro só pode sumir pela expiração.
docker rm -f "$CLIENT_NAME" >/dev/null
start=$(date +%s)
for ((attempt = 1; attempt <= 180; attempt++)); do
    actual=$(docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
        @172.31.250.2 +time=1 +tries=1 +short "$FQDN" A 2>/dev/null | sort -u)
    if [ -z "$actual" ]; then
        elapsed=$(($(date +%s) - start))
        printf 'OK: registro expirou sem DHCPRELEASE após aproximadamente %ds.\n' "$elapsed"
        exit 0
    fi
    sleep 1
done

printf 'ERRO: %s continuou respondendo %s após 180s sem DHCPRELEASE.\n' \
    "$FQDN" "$actual" >&2
printf '%s\n' '--- leases no momento da falha ---' >&2
docker exec "$DNS_NAME" cat /tmp/dnsmasq.leases >&2 || true
printf '%s\n' '--- resposta DNS completa ---' >&2
docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
    @172.31.250.2 +time=2 +tries=1 "$FQDN" A >&2 || true
printf '%s\n' '--- últimos logs do dnsmasq isolado ---' >&2
docker logs --timestamps --tail 60 "$DNS_NAME" >&2 || true
exit 1
