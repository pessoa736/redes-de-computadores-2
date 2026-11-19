#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

printf '%s\n' '[1/3] Validando sintaxe dos scripts shell...'
shopt -s nullglob
scripts=(
    entrypoint.sh
    restart_containers.sh
    reset_containers.sh
    listar-imagems-e-container.sh
    digtest.sh
    curltest.sh
    dnsmasq/order.sh
    rev-proxy/esperar-dns.sh
    scripts/*.sh
    tests/*.sh
    tests/container/*.sh
)
for script in "${scripts[@]}"; do
    bash -n "$script"
done
printf 'OK: %d scripts.\n' "${#scripts[@]}"

printf '%s\n' '[2/3] Validando o Compose, incluindo o perfil de testes...'
docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml" \
    --profile test config --quiet
printf '%s\n' 'OK: docker-compose.yml.'

printf '%s\n' '[3/3] Conferindo os arquivos locais de estado...'
test -f state/dnsmasq/dinamic-hosts
test -d state/bind9
test -d state/test-results
printf '%s\n' 'OK: state/dnsmasq, state/bind9 e state/test-results.'
