#!/usr/bin/env bash
set -euo pipefail

check_url() {
    local url=$1
    local marker=$2
    local label=$3
    local attempt body

    # Proxy e portas publicadas podem convergir em momentos diferentes.
    for ((attempt = 1; attempt <= 15; attempt++)); do
        if body=$(curl -fsS --connect-timeout 2 --max-time 5 "$url"); then
            if grep -Fq "$marker" <<<"$body"; then
                printf 'OK: %s identificou %s.\n' "$url" "$label"
                return 0
            fi
            printf 'ERRO: %s respondeu, mas sem o identificador %s.\n' \
                "$url" "$marker" >&2
            return 1
        fi
        sleep 1
    done

    printf 'ERRO: %s não respondeu com sucesso após 15 tentativas.\n' "$url" >&2
    return 1
}

if [ "${PUBLISHED_ONLY:-0}" = 1 ]; then
    # Executado em container com network_mode host pelo teste de portas.
    check_url http://localhost:8081/ '<h1>app1</h1>' 'app1 publicado'
    check_url http://localhost:8082/ '<h1>app2</h1>' 'app2 publicado'
else
    # Rotas do proxy reverso, executadas na bridge do laboratório.
    check_url "$PROXY_URL/app1/" '<h1>app1</h1>' app1
    check_url "$PROXY_URL/app2/" '<h1>app2</h1>' app2
fi
