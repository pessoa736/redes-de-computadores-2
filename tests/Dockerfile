FROM ubuntu:24.04

# Imagem pequena de apoio aos testes: nenhum pacote é instalado em runtime.
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        dnsutils \
        iproute2 \
        isc-dhcp-client \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /tests
CMD ["bash"]
