#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
RESULTS="$ROOT/state/test-results"
mkdir -p "$RESULTS"

lease_ip() {
    local service=$1
    local addresses='' ip='' attempt

    # depends_on ordena containers, mas não garante que o DHCP esteja pronto.
    # Aguarde convergência real, sem transformar uma demora em falso PASS.
    for ((attempt = 1; attempt <= 45; attempt++)); do
        if addresses=$("${COMPOSE[@]}" exec -T "$service" \
            ip -4 -o addr show dev eth0 2>/dev/null); then
            ip=$(printf '%s\n' "$addresses" | awk '
                {
                    split($4, address, "/")
                    split(address[1], octet, ".")
                    if (octet[1] == 172 && octet[2] == 20 && octet[3] == 0 &&
                        octet[4] >= 110 && octet[4] <= 150 && !found) {
                        print address[1]
                        found = 1
                    }
                }')

            if [ -n "$ip" ] && "${COMPOSE[@]}" exec -T "$service" \
                test -s /var/lib/dhcp/dhclient.leases 2>/dev/null; then
                printf '%s\n' "$addresses" >&2
                printf 'Lease de %s observado após %d tentativa(s).\n' \
                    "$service" "$attempt" >&2
                printf '%s\n' "$ip"
                return 0
            fi
        fi
        sleep 1
    done

    printf '%s\n' "$addresses" >&2
    printf 'ERRO: %s não obteve IP no pool DHCP e arquivo de lease após 45s.\n' \
        "$service" >&2
    return 1
}

printf '%s\n' '--- app1: endereços de eth0 ---'
APP1_IP=$(lease_ip app1)
printf '%s\n' '--- app2: endereços de eth0 ---'
APP2_IP=$(lease_ip app2)

printf 'APP1_IP=%s\nAPP2_IP=%s\n' "$APP1_IP" "$APP2_IP" > "$RESULTS/dhcp.env"
printf 'OK: app1 recebeu %s e possui arquivo de lease.\n' "$APP1_IP"
printf 'OK: app2 recebeu %s e possui arquivo de lease.\n' "$APP2_IP"
printf 'Resultados legíveis pelos próximos testes: %s\n' "$RESULTS/dhcp.env"
