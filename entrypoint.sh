#!/bin/sh

# Antes do dhclient, o único endereço fora do pool é o atribuído pelo Docker.
# As portas publicadas 8081/8082 dependem desse endereço continuar presente.
docker_cidr=$(ip -4 -o addr show dev eth0 | awk '
    {
        split($4, address, "/")
        split(address[1], octet, ".")
        if (!(octet[1] == 172 && octet[2] == 20 && octet[3] == 0 &&
              octet[4] >= 110 && octet[4] <= 150)) {
            print $4
            exit
        }
    }')

echo 'send host-name = gethostname();' > /etc/dhcp/dhclient.conf
dhclient -cf /etc/dhcp/dhclient.conf eth0

# Em alguns restarts o dhclient remove o IP Docker ao configurar o lease.
# Restaure o CIDR original para manter o port publishing funcional.
if [ -n "$docker_cidr" ] && \
   ! ip -4 -o addr show dev eth0 | grep -F "inet $docker_cidr " >/dev/null; then
    ip address add "$docker_cidr" dev eth0
fi

# O entrypoint do Ubuntu Nginx recria este symlink a cada start. Removê-lo
# torna `docker compose restart` idempotente em vez de falhar com "File exists".
rm -f /etc/nginx/sites-enabled/default.conf

# mDNS (Fase 3): anuncia <hostname>.local e _http._tcp por multicast.
# Sobe depois do DHCP para publicar todos os IPs da eth0. O pid antigo
# sobrevive a `docker compose restart` e faria o Avahi recusar a subida.
rm -f /run/avahi-daemon/pid
avahi-daemon --daemonize --no-chroot --no-rlimits || \
    echo "AVISO: avahi-daemon não iniciou; mDNS indisponível" >&2

# O adaptador mede o estado sob demanda; nenhum JSON estático é gerado no boot.
python3 /opt/lab-status/server.py &

# Fase 4 — desligamento limpo. O Docker gera um MAC novo a cada start, então
# o dnsmasq trata o app religado como OUTRO cliente: o lease antigo ficava
# órfão até expirar (12 h) e o pool de 41 IPs esvaziava (medido: 10 órfãos
# depois de um restart). No SIGTERM de `docker stop`/`restart`, o app envia
# DHCPRELEASE: o lease e o nome DNS somem na hora e o IP volta ao pool.
# (SIGKILL/queda real continuam dependendo da expiração do lease.)
release_and_stop() {
    dhclient -r -cf /etc/dhcp/dhclient.conf eth0 2>/dev/null || true
    kill -TERM "$child" 2>/dev/null
    wait "$child"
    exit $?
}
/docker-entrypoint.sh "$@" &
child=$!
trap release_and_stop TERM INT
wait "$child"
