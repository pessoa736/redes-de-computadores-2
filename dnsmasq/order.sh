#!/bin/sh

# EXPERIMENTO HISTÓRICO, NÃO MONTADO PELO COMPOSE.
# O dnsmasq já publica os leases DHCP no DNS. Usar este hook junto com o
# mecanismo nativo cria dois registros A idênticos. Ver docs/relatorio-fase-1.md.

action=$1
IP=$3
host=$4
supplied=${DNSMASQ_SUPPLIED_HOSTNAME:-}

# Em alguns eventos o argumento vem vazio, mas o nome fornecido pelo cliente
# continua disponível no ambiente documentado do dhcp-script.
[ -n "$host" ] || host=$supplied

FILE=/etc/dnsmasq.d/dinamic-hosts
SUFIXO=DomainExpansion.com

# O stderr aparece nos logs do container e permite distinguir "hook não chamado"
# de "hook chamado, mas não alterou o arquivo".
printf 'dhcp-hook: action=%s ip=%s host=%s supplied=%s\n' \
    "$action" "$IP" "$host" "$supplied" >&2

[ "$host" = "ns1" ] && exit 0

nome=""
[ -n "$host" ] && nome="$host.$SUFIXO"

atual=$(cat "$FILE" 2>/dev/null)

case "$action" in
    add|old)
        [ -n "$nome" ] || exit 0
        novo=$(printf '%s\n' "$atual" | awk -v ip="$IP" -v nome="$nome" '
            NF == 0 { next }
            $1 == ip || $2 == nome { if (!feito) { print ip, nome; feito = 1 }; next }
            { print }
            END { if (!feito) print ip, nome }')
        ;;
    del)
        novo=$(printf '%s\n' "$atual" | awk -v ip="$IP" 'NF && $1 != ip')
        ;;
    *)
        exit 0
        ;;
esac



if [ "$novo" != "$atual" ]; then
    printf '%s\n' "$novo" > "$FILE"

    # `pkill dnsmasq` também sinaliza o processo auxiliar de dhcp-script.
    # O BusyBox desta imagem não retorna PID com `pgrep -x`; use apenas -o.
    main_pid=$(pgrep -o dnsmasq)
    if ! kill -HUP "$main_pid"; then
        printf 'dhcp-hook: falha ao recarregar o dnsmasq (pid=%s)\n' \
            "${main_pid:-vazio}" >&2
        exit 1
    fi
fi
exit 0