#!/usr/bin/env bash
set -euo pipefail

check_a_record() {
    local name=$1
    local expected=$2
    local actual='' attempt

    # O hook grava o hosts e sinaliza o dnsmasq de forma assíncrona.
    for ((attempt = 1; attempt <= 15; attempt++)); do
        actual=$(dig @"$DNS1" +time=2 +tries=1 +short "$name" A 2>/dev/null | sort -u)
        if [ "$actual" = "$expected" ]; then
            printf '%-48s esperado=%s resposta=%s\n' "$name" "$expected" "$actual"
            return 0
        fi
        sleep 1
    done

    printf '%-48s esperado=%s resposta=%s\n' "$name" "$expected" "${actual:-<vazia>}"
    printf 'ERRO: a resposta de %s não convergiu para o IP atual em 15 tentativas.\n' \
        "$name" >&2
    return 1
}

check_a_record ns1."$DOMAIN" 172.20.0.100
check_a_record ns2."$DOMAIN" 172.20.0.101
check_a_record "$APP1_NAME" "$APP1_IP"
check_a_record "$APP2_NAME" "$APP2_IP"
printf '%s\n' 'OK: dnsmasq responde com os IPs atuais dos dois leases.'
