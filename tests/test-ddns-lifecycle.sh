#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
RESULTS="$ROOT/state/test-results/ddns"
IMAGE=rc2-lab-client:latest
DNS_IP=172.20.0.100
BASE="ddns-fase1-$(date -u +%s)-$$"
HOST_A="$BASE-a"
HOST_B="$BASE-b"
HOST_D="$BASE-valid"
NAME_A="$HOST_A.DomainExpansion.com"
NAME_B="$HOST_B.DomainExpansion.com"
NAME_D="$HOST_D.DomainExpansion.com"
PREFIX="rc2-ddns-$$"
mkdir -p "$RESULTS"
rm -f "$RESULTS"/{A,B,C,D}.env

"${COMPOSE[@]}" --profile test build lab-client >/dev/null
DNS_CONTAINER=$("${COMPOSE[@]}" ps -q dnsmasq)
test -n "$DNS_CONTAINER"
NETWORK=$(docker inspect --format '{{range $name, $_ := .NetworkSettings.Networks}}{{println $name}}{{end}}' \
    "$DNS_CONTAINER" | sed -n '1p')
test -n "$NETWORK"

client_name() { printf '%s-%s\n' "$PREFIX" "$1"; }

cleanup() {
    local slot name
    for slot in A B C D; do
        name=$(client_name "$slot")
        if docker container inspect "$name" >/dev/null 2>&1; then
            docker exec "$name" dhclient -r -cf /etc/dhcp/dhclient.conf eth0 \
                >/dev/null 2>&1 || true
            docker rm -f "$name" >/dev/null 2>&1 || true
        fi
    done
}
trap cleanup EXIT

# Containers distintos recebem MACs distintos do Docker; não fixamos MACs para
# evitar colisões entre execuções de teste no mesmo laboratório.
start_client() {
    local slot=$1 host=$2 supplied=${3:-}
    docker run -d \
        --name "$(client_name "$slot")" \
        --hostname "$host" \
        --network "$NETWORK" \
        --cap-add NET_ADMIN \
        -e SLOT="$slot" \
        -e SUPPLIED_HOSTNAME="$supplied" \
        -e RESULTS_DIR=/results \
        -v "$ROOT/tests/container:/tests:ro" \
        -v "$RESULTS:/results" \
        --entrypoint bash \
        "$IMAGE" /tests/ddns-client.sh >/dev/null
}

wait_client() {
    local slot=$1 attempt name
    name=$(client_name "$slot")
    for ((attempt = 1; attempt <= 45; attempt++)); do
        if [ -s "$RESULTS/$slot.env" ]; then
            printf 'Cliente %s pronto após %d tentativa(s).\n' "$slot" "$attempt"
            return 0
        fi
        if [ "$(docker inspect --format '{{.State.Running}}' "$name" 2>/dev/null)" != true ]; then
            docker logs "$name" >&2 || true
            printf 'ERRO: cliente %s terminou antes de obter lease.\n' "$slot" >&2
            return 1
        fi
        sleep 1
    done
    docker logs "$name" >&2 || true
    printf 'ERRO: cliente %s não produziu resultado em 45s.\n' "$slot" >&2
    return 1
}

client_ip() {
    awk -F= '$1 == "LEASE_IP" {print $2}' "$RESULTS/$1.env"
}

dns_short() {
    docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
        @"$DNS_IP" +time=2 +tries=1 +short "$1" A 2>/dev/null | sort -u
}

wait_dns() {
    local name=$1 expected=$2 actual='' attempt
    for ((attempt = 1; attempt <= 20; attempt++)); do
        actual=$(dns_short "$name")
        if [ "$actual" = "$expected" ]; then
            printf 'DNS convergiu: %s -> %s (%d tentativa(s)).\n' \
                "$name" "${expected:-<sem A>}" "$attempt"
            return 0
        fi
        sleep 1
    done
    printf 'ERRO: %s esperado=%s observado=%s.\n' \
        "$name" "${expected:-<sem A>}" "${actual:-<vazio>}" >&2
    return 1
}

assert_one_answer() {
    local name=$1 count
    count=$(docker run --rm --network "$NETWORK" --entrypoint dig "$IMAGE" \
        @"$DNS_IP" +time=2 +tries=1 +noall +answer "$name" A 2>/dev/null |
        awk '$4 == "A" {count++} END {print count + 0}')
    if [ "$count" -ne 1 ]; then
        printf 'ERRO: %s retornou %s registros A; esperado exatamente 1.\n' \
            "$name" "$count" >&2
        return 1
    fi
    printf 'Sem duplicidade: %s possui exatamente um registro A.\n' "$name"
}

release_client() {
    local slot=$1 name
    name=$(client_name "$slot")
    printf 'Liberando lease do cliente %s.\n' "$slot"
    docker exec "$name" dhclient -r -cf /etc/dhcp/dhclient.conf eth0
    docker rm -f "$name" >/dev/null
}

printf 'Cenário: clientes concorrentes %s e %s.\n' "$HOST_A" "$HOST_B"
start_client A "$HOST_A" &
pid_a=$!
start_client B "$HOST_B" &
pid_b=$!
wait "$pid_a"
wait "$pid_b"
wait_client A
wait_client B
IP_A=$(client_ip A)
IP_B=$(client_ip B)
[ "$IP_A" != "$IP_B" ]
wait_dns "$NAME_A" "$IP_A"
wait_dns "$NAME_B" "$IP_B"
assert_one_answer "$NAME_A"
assert_one_answer "$NAME_B"

printf 'Renovando/revalidando o cliente A sem alterar o endereço esperado.\n'
docker exec "$(client_name A)" dhclient -v -1 \
    -cf /etc/dhcp/dhclient.conf \
    -pf /run/dhclient-renew.pid \
    -lf /tmp/ddns-renew.leases eth0
wait_dns "$NAME_A" "$IP_A"
assert_one_answer "$NAME_A"

printf 'Cliente C assume o hostname de A enquanto A e B continuam ativos.\n'
start_client C "$HOST_A"
wait_client C
IP_C=$(client_ip C)
[ "$IP_C" != "$IP_A" ]
[ "$IP_C" != "$IP_B" ]
wait_dns "$NAME_A" "$IP_C"
wait_dns "$NAME_B" "$IP_B"
assert_one_answer "$NAME_A"
assert_one_answer "$NAME_B"

# Um DELETE atrasado do lease antigo não pode apagar o registro do novo lease.
release_client A
wait_dns "$NAME_A" "$IP_C"
wait_dns "$NAME_B" "$IP_B"

release_client B
release_client C
wait_dns "$NAME_A" ""
wait_dns "$NAME_B" ""

printf 'Enviando hostname inválido com espaço; o hostname Docker válido não deve vazar para o DNS.\n'
start_client D "$HOST_D" "bad host"
wait_client D
IP_D=$(client_ip D)
LEASE_HOST=$(docker exec "$DNS_CONTAINER" awk -v ip="$IP_D" \
    '$3 == ip {print $4}' /var/lib/dnsmasq/dnsmasq.leases)
if [ "$LEASE_HOST" != '*' ]; then
    printf 'ERRO: hostname inválido foi aceito no lease como %s.\n' "$LEASE_HOST" >&2
    exit 1
fi
wait_dns "$NAME_D" ""
printf 'OK: hostname inválido ficou sem nome publicado (marcação * no lease).\n'
release_client D

if docker exec "$DNS_CONTAINER" grep -F "$BASE" \
    /var/lib/dnsmasq/dnsmasq.leases; then
    printf 'ERRO: restaram leases dos clientes de teste no dnsmasq.\n' >&2
    exit 1
fi
printf 'OK: registro, renovação, substituição e remoção convergiram sem resíduos.\n'
