#!/usr/bin/env bash
set -euo pipefail

requests=${REQUESTS:-20}
app1_count=0
app2_count=0
failures=0
warmup_app1=0
warmup_app2=0

# O upstream com "resolve" pode convergir um pouco depois das rotas diretas.
# A prontidão exige ver os dois backends; a amostra abaixo não terá retry.
for ((attempt = 1; attempt <= 30; attempt++)); do
    if body=$(curl -fsS --connect-timeout 2 --max-time 5 "$PROXY_URL/aleatorio/"); then
        grep -Fq '<h1>app1</h1>' <<<"$body" && warmup_app1=1
        grep -Fq '<h1>app2</h1>' <<<"$body" && warmup_app2=1
    fi
    if [ "$warmup_app1" -eq 1 ] && [ "$warmup_app2" -eq 1 ]; then
        printf 'Prontidão do upstream observada após %d tentativa(s).\n' "$attempt"
        break
    fi
    sleep 1
done

if [ "$warmup_app1" -ne 1 ] || [ "$warmup_app2" -ne 1 ]; then
    printf '%s\n' 'ERRO: o upstream não apresentou os dois backends em 30 tentativas.' >&2
    exit 1
fi

for ((i = 1; i <= requests; i++)); do
    if body=$(curl -fsS --connect-timeout 2 --max-time 5 "$PROXY_URL/aleatorio/"); then
        if grep -Fq '<h1>app1</h1>' <<<"$body"; then
            app1_count=$((app1_count + 1))
        elif grep -Fq '<h1>app2</h1>' <<<"$body"; then
            app2_count=$((app2_count + 1))
        else
            printf 'Requisição %d sem identificador de app.\n' "$i" >&2
            failures=$((failures + 1))
        fi
    else
        printf 'Requisição %d falhou.\n' "$i" >&2
        failures=$((failures + 1))
    fi
done

printf 'Amostra em /aleatorio/: total=%d app1=%d app2=%d falhas=%d\n' \
    "$requests" "$app1_count" "$app2_count" "$failures"

if [ "$failures" -ne 0 ] || [ "$app1_count" -eq 0 ] || [ "$app2_count" -eq 0 ]; then
    printf '%s\n' 'ERRO: a amostra não comprova respostas íntegras dos dois apps.' >&2
    exit 1
fi

printf '%s\n' 'OK: os dois backends apareceram na amostra de balanceamento.'
