#!/usr/bin/env bash
set -euo pipefail

check_a_record() {
    local name=$1
    local expected=$2
    local actual='' response='' answer_count=0 attempt

    # Leases e a recarga do dnsmasq podem convergir em momentos diferentes.
    # Contamos as respostas cruas para não esconder A duplicados com sort -u.
    for ((attempt = 1; attempt <= 15; attempt++)); do
        response=$(dig @"$DNS1" +time=2 +tries=1 +noall +answer "$name" A 2>/dev/null)
        actual=$(printf '%s\n' "$response" | awk '$4 == "A" {print $5}' | sort -u)
        answer_count=$(printf '%s\n' "$response" | awk '$4 == "A" {count++} END {print count + 0}')
        if [ "$actual" = "$expected" ] && [ "$answer_count" -eq 1 ]; then
            printf '%-48s esperado=%s resposta=%s registros=1\n' \
                "$name" "$expected" "$actual"
            return 0
        fi
        sleep 1
    done

    printf '%-48s esperado=%s resposta=%s registros=%s\n' \
        "$name" "$expected" "${actual:-<vazia>}" "$answer_count"
    printf 'ERRO: %s não convergiu para exatamente um A com o IP atual.\n' \
        "$name" >&2
    return 1
}

check_a_record ns1."$DOMAIN" 172.20.0.100
check_a_record ns2."$DOMAIN" 172.20.0.101
check_a_record "$APP1_NAME" "$APP1_IP"
check_a_record "$APP2_NAME" "$APP2_IP"
printf '%s\n' 'OK: dnsmasq responde com os IPs atuais dos dois leases.'
