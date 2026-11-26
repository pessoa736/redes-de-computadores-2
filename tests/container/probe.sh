#!/usr/bin/env bash
# Fase 4 — sonda de observação. NÃO decide PASS/FAIL: só mede e imprime
# uma linha "chave=valor" por observação. Quem compara com o esperado é
# tests/test-falhas.sh, que sabe qual falha foi injetada.
#
# Variáveis: REQUESTS (amostra de /aleatorio/, padrão 20).
set -uo pipefail

requests=${REQUESTS:-20}
app1=${APP1_NAME:-app-super-fodastico-1.DomainExpansion.com}
app2=${APP2_NAME:-app-super-fodastico-2.DomainExpansion.com}

# ---- DNS: resposta, autoridade (aa) e status de cada servidor -----------
# Formato: dns_<srv>_<app>=<status>:<aa|-aa>:<IPs separados por ,>
dns_probe() {
    local key=$1 server=$2 name=$3 out status aa ips
    out=$(dig @"$server" +time=2 +tries=1 +noall +comments +answer "$name" A 2>&1)
    if grep -q 'connection timed out\|communications error\|no servers could be reached' <<<"$out"; then
        echo "dns_${key}=TIMEOUT"
        return
    fi
    status=$(sed -n 's/.*status: \([A-Z]*\).*/\1/p' <<<"$out" | head -1)
    aa=-aa
    grep -q 'flags:.* aa' <<<"$out" && aa=aa
    ips=$(awk '$4 == "A" {print $5}' <<<"$out" | sort | paste -sd, -)
    echo "dns_${key}=${status:-?}:${aa}:${ips:-}"
}

dns_probe ns1_app1 172.20.0.100 "$app1"
dns_probe ns1_app2 172.20.0.100 "$app2"
dns_probe ns2_app1 172.20.0.101 "$app1"
dns_probe ns2_app2 172.20.0.101 "$app2"
serial() {
    dig @"$1" +time=2 +tries=1 +short DomainExpansion.com SOA 2>/dev/null \
        | awk '$3 ~ /^[0-9]+$/ {print $3; exit}'
}
echo "serial_ns1=$(serial 172.20.0.100)"
echo "serial_ns2=$(serial 172.20.0.101)"

# ---- HTTP pelo proxy: código e qual app respondeu ----------------------
# Formato: http_<rota>=<código>:<app1|app2|?>:<segundos>
http_probe() {
    local key=$1 path=$2 body code time who
    body=$(mktemp)
    read -r code time < <(curl -s -o "$body" --connect-timeout 3 --max-time 12 \
        -w '%{http_code} %{time_total}\n' "$PROXY_URL$path" 2>/dev/null || echo "000 0")
    who='?'
    grep -Fq '<h1>app1</h1>' "$body" && who=app1
    grep -Fq '<h1>app2</h1>' "$body" && who=app2
    rm -f "$body"
    echo "http_${key}=${code}:${who}:${time}"
}

http_probe app1 /app1/
http_probe app2 /app2/
http_probe ns1_app1 "/ns1/${app1%%.*}/"
http_probe ns1_app2 "/ns1/${app2%%.*}/"
http_probe ns2_app1 "/ns2/${app1%%.*}/"
http_probe ns2_app2 "/ns2/${app2%%.*}/"

# ---- Balanceamento: amostra sem retry ----------------------------------
c1=0 c2=0 bad=0 max=0
t0=$(date +%s.%N)
for ((i = 1; i <= requests; i++)); do
    body=$(mktemp)
    read -r code time < <(curl -s -o "$body" --connect-timeout 3 --max-time 12 \
        -w '%{http_code} %{time_total}\n' "$PROXY_URL/aleatorio/" 2>/dev/null || echo "000 0")
    if [ "$code" = 200 ] && grep -Fq '<h1>app1</h1>' "$body"; then c1=$((c1 + 1))
    elif [ "$code" = 200 ] && grep -Fq '<h1>app2</h1>' "$body"; then c2=$((c2 + 1))
    else bad=$((bad + 1)); fi
    max=$(awk -v a="$max" -v b="$time" 'BEGIN { print (b > a) ? b : a }')
    rm -f "$body"
done
total=$(awk -v a="$t0" -v b="$(date +%s.%N)" 'BEGIN { printf "%.2f", b - a }')
echo "balance=total:${requests},app1:${c1},app2:${c2},falhas:${bad},max_s:${max},duracao_s:${total}"
