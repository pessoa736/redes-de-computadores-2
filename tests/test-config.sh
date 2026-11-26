#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

printf '%s\n' '[1/4] Validando sintaxe dos scripts shell...'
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
    status/*.sh
    scripts/*.sh
    tests/*.sh
    tests/container/*.sh
)
for script in "${scripts[@]}"; do
    bash -n "$script"
done
printf 'OK: %d scripts.\n' "${#scripts[@]}"

printf '%s\n' '[2/4] Validando sintaxe dos scripts Python sem gerar cache...'
python_files=(status/*.py scripts/*.py tests/*.py)
for script in "${python_files[@]}"; do
    python3 -c 'import ast, pathlib, sys; path=pathlib.Path(sys.argv[1]); ast.parse(path.read_text(), filename=str(path))' \
        "$script"
done
printf 'OK: %d scripts Python.\n' "${#python_files[@]}"

printf '%s\n' '[3/4] Validando o Compose, incluindo o perfil de testes...'
docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml" \
    --profile test config --quiet
printf '%s\n' 'OK: docker-compose.yml.'

printf '%s\n' '[4/4] Conferindo os arquivos locais de estado...'
test -d state/dnsmasq
test -d state/bind9
test -d state/test-results
printf '%s\n' 'OK: state/dnsmasq, state/bind9 e state/test-results.'
