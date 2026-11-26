#!/usr/bin/env bash
# Fase 3 — estudo: integração do proxy (Nginx) com nomes .local.
#
#   A. "resolver 224.0.0.251:5353" no Nginx          -> esperado: falha
#   B. getaddrinfo via NSS (nss-mdns + Avahi)         -> esperado: resolve
#   C. upstream estático "app-super-fodastico-1.local" -> esperado: 200 app1
#   D. mesmo upstream com o app1 parado no start      -> esperado: Nginx não sobe
#
# Usa um container descartável (não altera o proxy do lab). Para o app1
# temporariamente no item D; um trap o religa.
set -uo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
COMPOSE=(docker compose --project-directory "$ROOT" -f "$ROOT/docker-compose.yml")
NET=$(docker network ls --format '{{.Name}}' | grep -m1 'rede-do-balacobaco$')
IMG=rc2-mdns-proxy-study
NAME=rc2-mdns-proxy-study
fail=0
ok()  { printf 'OK: %s\n' "$*"; }
bad() { printf 'FALHA: %s\n' "$*" >&2; fail=$((fail + 1)); }

cleanup() { docker rm -f "$NAME" >/dev/null 2>&1; "${COMPOSE[@]}" start app1 >/dev/null 2>&1 || true; }
trap cleanup EXIT

"${COMPOSE[@]}" build proxy-rev >/dev/null
docker build -q -t "$IMG" "$ROOT/tests/mdns-proxy" >/dev/null

# run_study <conf>: sobe Avahi + Nginx com a configuração de estudo.
run_study() {
    docker rm -f "$NAME" >/dev/null 2>&1
    docker run -d --name "$NAME" --network "$NET" --entrypoint sh \
        -v "$ROOT/mdns/avahi-daemon.conf:/etc/avahi/avahi-daemon.conf:ro" \
        -v "$ROOT/tests/mdns-proxy/$1:/etc/nginx/conf.d/default.conf:ro" \
        "$IMG" -c 'rm -f /run/avahi-daemon/pid; avahi-daemon -D --no-chroot --no-rlimits; sleep 3;
                   exec nginx -g "daemon off;"' >/dev/null
    sleep 5
}
get() {  # get -> "<código> <corpo resumido>"
    docker exec "$NAME" python3 -c '
import urllib.request, urllib.error
try:
    r = urllib.request.urlopen("http://127.0.0.1:90/", timeout=10); print(r.status, r.read(8192).decode())
except urllib.error.HTTPError as e: print(e.code)
except Exception as e: print("000", e)' 2>&1 | tr '\n' ' '
}

echo "== A. resolver do Nginx apontado para 224.0.0.251:5353 =="
run_study resolver-multicast.conf
out=$(get)
echo "  resposta: ${out:0:60}"
log=$(docker logs "$NAME" 2>&1 | grep -m1 -E 'could not be resolved|resolver' || true)
echo "  error.log: ${log:0:200}"
[[ $out == 502* ]] && ok "o resolver do Nginx não resolve .local (502)" || bad "esperava 502, veio: ${out:0:40}"

echo "== B. getaddrinfo via NSS (nss-mdns + Avahi) no mesmo container =="
ent=$(docker exec "$NAME" getent hosts app-super-fodastico-1.local || true)
echo "  getent: $ent"
[ -n "$ent" ] && ok "NSS resolve app-super-fodastico-1.local por multicast" || bad "getent não resolveu .local"

echo "== C. upstream estático com nome .local =="
run_study upstream-estatico.conf
out=$(get)
[[ $out == 200*'<h1>app1</h1>'* ]] && ok "proxy estático em .local respondeu app1" || bad "esperava 200 app1, veio: ${out:0:60}"

echo "== D. mesmo upstream, mas o app1 está parado quando o Nginx sobe =="
"${COMPOSE[@]}" stop app1 >/dev/null 2>&1
run_study upstream-estatico.conf
# nss-mdns espera ~5 s por respostas multicast antes de desistir do nome.
for _ in $(seq 1 15); do
    running=$(docker inspect -f '{{.State.Running}}' "$NAME")
    [ "$running" = false ] && break
    sleep 2
done
log=$(docker logs "$NAME" 2>&1 | grep -m1 'host not found' || true)
echo "  running=$running; log: ${log:0:160}"
[ "$running" = false ] && [ -n "$log" ] \
    && ok "sem o nome .local no start, o Nginx não sobe (resolução só no carregamento)" \
    || bad "esperava o Nginx parado com 'host not found'"
"${COMPOSE[@]}" start app1 >/dev/null 2>&1

echo "Falhas: $fail"
exit "$fail"
