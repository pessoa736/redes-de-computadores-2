#!/usr/bin/env bash
set -euo pipefail

# Cliente DHCP descartável: o container continua ativo para que o orquestrador
# possa renovar/liberar o lease e observar os eventos reais do dnsmasq.
: "${SLOT:?Defina SLOT para nomear o arquivo de resultado}"
results=${RESULTS_DIR:-/results}
config=/etc/dhcp/dhclient.conf
mkdir -p "$results"

if [ -n "${SUPPLIED_HOSTNAME:-}" ]; then
    # Permite injetar entradas inválidas no teste sem mudar o hostname Docker.
    printf 'send host-name = "%s";\n' "$SUPPLIED_HOSTNAME" > "$config"
else
    printf 'send host-name = gethostname();\n' > "$config"
fi
dhclient -v -cf "$config" eth0

addresses=$(ip -4 -o addr show dev eth0)
# O container começa sem histórico: o último fixed-address é o lease atual.
# Isso também permite usar o cliente na rede descartável de expiração.
lease_ip=$(awk '
    /fixed-address/ {
        value=$2
        gsub(/;/, "", value)
        latest=value
    }
    END {print latest}
' /var/lib/dhcp/dhclient.leases)

if [ -z "$lease_ip" ]; then
    printf '%s\n' "$addresses" >&2
    printf 'ERRO: o cliente %s não recebeu endereço no pool DHCP.\n' "$SLOT" >&2
    exit 1
fi

# Escreve de forma atômica para o orquestrador nunca ler um arquivo parcial.
tmp="$results/$SLOT.env.tmp"
printf 'LEASE_IP=%s\nCLIENT_HOST=%s\nCLIENT_MAC=%s\n' \
    "$lease_ip" "$(hostname)" "$(cat /sys/class/net/eth0/address)" > "$tmp"
mv "$tmp" "$results/$SLOT.env"
printf 'DDNS client %s: host=%s ip=%s mac=%s\n' \
    "$SLOT" "$(hostname)" "$lease_ip" "$(cat /sys/class/net/eth0/address)"

trap 'exit 0' TERM INT
while true; do
    sleep 3600 &
    wait $! || true
done
