# Estudo (Fase 3): o proxy consegue usar nomes .local?
# Parte da imagem do proxy do lab e acrescenta Avahi + nss-mdns, para que
# getaddrinfo() (usado pelo Nginx ao carregar upstreams estáticos) resolva
# .local por multicast. Imagem descartável, usada só por test-mdns-proxy.sh.
FROM rc2-proxy-rev:latest
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        avahi-daemon libnss-mdns \
    && rm -rf /var/lib/apt/lists/* \
    && grep -q mdns4_minimal /etc/nsswitch.conf \
    || sed -i 's/^hosts:.*/hosts: files mdns4_minimal [NOTFOUND=return] dns/' /etc/nsswitch.conf
