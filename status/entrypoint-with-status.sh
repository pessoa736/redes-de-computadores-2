#!/bin/sh
set -eu

# O adaptador responde em 127.0.0.1:91; o Nginx continua sendo o processo PID 1.
python3 /opt/lab-status/server.py &

exec /docker-entrypoint.sh "$@"
