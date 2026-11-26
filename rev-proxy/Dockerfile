FROM nginx:1.29

# Ferramentas do adaptador de status; não alteram o funcionamento do proxy.
RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        python3 \
        dnsutils \
    && rm -rf /var/lib/apt/lists/*

COPY status/server.py /opt/lab-status/server.py
COPY status/entrypoint-with-status.sh /usr/local/bin/with-status.sh
RUN chmod +x /usr/local/bin/with-status.sh
