#!/usr/bin/env bash
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")

usage() {
    cat <<'EOF'
Uso: ./scripts/lab.sh <comando> [argumentos]

  doctor    Confere se esta máquina roda o lab (Docker, Compose v2, portas,
            sub-redes, disco). Rode primeiro em uma máquina nova (ex.: lab3-4).
  prepare   Cria diretórios e arquivos locais de estado.
  up        Prepara o estado, constrói as imagens e sobe o laboratório.
  down      Para e remove os containers, preservando volumes e state/.
  restart   Reinicia os containers existentes, sem apagar volumes ou estado.
  reset     DESTRUTIVO: remove containers, volumes e state/; depois sobe tudo.
  test      Executa a bateria da Fase 0 e grava um relatório em state/.
  test-ddns Executa os testes da Fase 1; recria app1 e clientes descartáveis.
  test-status Para app1 e valida status, degradação e recuperação.
  test-bind9 Valida o BIND9 secundário: AXFR, convergência, PTR e restart.
  test-mdns Valida mDNS/DNS-SD; para app2, dnsmasq e bind9 temporariamente.
  test-mdns-proxy Estudo: Nginx com nomes .local (para app1 por instantes).
  test-falhas Fase 4: para ns1, ns2 e app1, reinicia tudo e faz subida limpa
            (apaga state/dnsmasq e state/bind9); compara esperado x observado.
  status    Mede os serviços; use --details para JSON diagnóstico completo.
  logs      Encaminha argumentos para docker compose logs.
EOF
}

prepare() {
    mkdir -p \
        "$ROOT/state/dnsmasq" \
        "$ROOT/state/bind9" \
        "$ROOT/state/test-results" \
        "$ROOT/rev-proxy/logs" \
        "$ROOT/app1/logs" \
        "$ROOT/app2/logs"
}

require_docker() {
    if ! docker info >/dev/null 2>&1; then
        cat >&2 <<'EOF'
ERRO: o daemon do Docker não está acessível.
Inicie o serviço Docker (ou configure seu contexto rootless) e tente novamente.
O comando "docker compose config" não precisa do daemon, mas os demais testes precisam.
EOF
        return 1
    fi
}

case "${1:-}" in
    doctor)
        exec python3 "$ROOT/scripts/doctor.py"
        ;;
    prepare)
        prepare
        ;;
    up)
        prepare
        require_docker
        "${COMPOSE[@]}" up -d --build --remove-orphans
        "${COMPOSE[@]}" ps -a
        ;;
    down)
        require_docker
        "${COMPOSE[@]}" --profile test --profile lan-sim down --remove-orphans
        ;;
    restart)
        prepare
        require_docker
        # Ordem importa (Fase 4): os apps liberam o lease (DHCPRELEASE) ao
        # receber SIGTERM. Um `compose restart` simples para o dnsmasq ao
        # mesmo tempo, o RELEASE (UDP, sem confirmação) se perde e o lease
        # fica órfão por 12 h. Clientes param antes do servidor DHCP.
        "${COMPOSE[@]}" stop proxy-rev app1 app2
        "${COMPOSE[@]}" restart dnsmasq bind9
        "${COMPOSE[@]}" start app1 app2 proxy-rev
        "${COMPOSE[@]}" ps -a
        ;;
    reset)
        require_docker
        "${COMPOSE[@]}" --profile test --profile lan-sim down -v --remove-orphans
        rm -rf -- \
            "$ROOT/state/dnsmasq" \
            "$ROOT/state/bind9" \
            "$ROOT/state/test-results"
        prepare
        "${COMPOSE[@]}" up -d --build --remove-orphans
        "${COMPOSE[@]}" ps -a
        ;;
    test)
        prepare
        require_docker
        exec "$ROOT/tests/run.sh"
        ;;
    test-ddns)
        prepare
        require_docker
        exec "$ROOT/tests/run-ddns.sh"
        ;;
    test-status)
        prepare
        require_docker
        exec "$ROOT/tests/run-status.sh"
        ;;
    test-bind9)
        prepare
        require_docker
        exec "$ROOT/tests/test-bind9.sh"
        ;;
    test-mdns)
        prepare
        require_docker
        exec "$ROOT/tests/test-mdns.sh"
        ;;
    test-mdns-proxy)
        prepare
        require_docker
        exec "$ROOT/tests/test-mdns-proxy.sh"
        ;;
    test-falhas)
        prepare
        require_docker
        exec "$ROOT/tests/test-falhas.sh"
        ;;
    status)
        require_docker
        shift
        exec python3 "$ROOT/scripts/lab_status.py" "$@"
        ;;
    logs)
        require_docker
        shift
        "${COMPOSE[@]}" logs "$@"
        ;;
    *)
        usage
        exit 2
        ;;
esac
