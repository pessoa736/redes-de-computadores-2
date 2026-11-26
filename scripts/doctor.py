#!/usr/bin/env python3
"""Pré-voo do laboratório: confere se ESTA máquina consegue rodar o lab.

Pensado para as máquinas do laboratório (Ubuntu, x86_64), mas não depende
de distribuição. Só usa a biblioteca padrão e /proc; não instala nada e não
precisa de root. Saída: uma linha OK/AVISO/FALHA por verificação; código de
saída 1 se houver qualquer FALHA.
"""
import ipaddress
import os
import platform
import shutil
import socket
import subprocess
import sys

PROJECT = "redes-de-computadores-2"
PORTS = (8080, 8081, 8082)
# Redes que o lab cria (docker-compose.yml e tests/test-ddns-expiry.sh).
SUBNETS = {
    "rede-do-balacobaco": "172.20.0.0/16",
    "lan-simulada (profile lan-sim)": "172.31.251.0/24",
    "rede isolada do test-ddns": "172.31.250.0/24",
}
IMAGES = ("nginx:1.29", "ubuntu:24.04", "jpillora/dnsmasq:latest", "ubuntu/bind9:latest")

failures = 0


def report(level, msg, hint=None):
    global failures
    if level == "FALHA":
        failures += 1
    print(f"[{level:5}] {msg}")
    if hint:
        print(f"        -> {hint}")


def run(*cmd):
    try:
        r = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        return r.returncode, (r.stdout + r.stderr).strip()
    except (OSError, subprocess.TimeoutExpired) as exc:
        return 127, str(exc)


# ---- sistema ---------------------------------------------------------------
os_name = "?"
try:
    for line in open("/etc/os-release"):
        if line.startswith("PRETTY_NAME="):
            os_name = line.split("=", 1)[1].strip().strip('"')
except OSError:
    pass
report("OK", f"sistema: {os_name}, kernel {platform.release()}, arquitetura {platform.machine()}")
if platform.machine() not in ("x86_64", "amd64"):
    report("AVISO", "as imagens foram testadas em x86_64; outra arquitetura exige imagens multi-arch")

if sys.version_info < (3, 8):
    report("FALHA", f"python3 {platform.python_version()} (precisa >= 3.8)")
else:
    report("OK", f"python3 {platform.python_version()}")

mem_kb = 0
for line in open("/proc/meminfo"):
    if line.startswith("MemTotal:"):
        mem_kb = int(line.split()[1])
mem_gb = mem_kb / 1024 / 1024
report("OK" if mem_gb >= 4 else "AVISO", f"memória: {mem_gb:.1f} GB (o lab usa < 1 GB)")
report("OK", f"CPUs: {os.cpu_count()}")

# ---- Docker ----------------------------------------------------------------
if not shutil.which("docker"):
    report("FALHA", "comando docker não encontrado",
           "Ubuntu: sudo apt install docker.io docker-compose-v2 (ou Docker CE do docker.com)")
    sys.exit(1)

code, out = run("docker", "version", "--format", "{{.Server.Version}}")
if code != 0:
    hint = "inicie o serviço (sudo systemctl start docker)"
    if "permission denied" in out.lower():
        hint = ("seu usuário não acessa /var/run/docker.sock: peça para ser incluído no grupo "
                "docker (sudo usermod -aG docker $USER e novo login) ou use sudo")
    report("FALHA", "daemon do Docker inacessível", hint)
    sys.exit(1)
server = out
report("OK", f"Docker Engine {server}")

code, out = run("docker", "compose", "version", "--short")
if code != 0:
    report("FALHA", "plugin 'docker compose' (v2) ausente",
           "Ubuntu: sudo apt install docker-compose-v2 (o antigo 'docker-compose' v1 não serve)")
else:
    report("OK", f"Docker Compose {out}")

code, out = run("docker", "info", "--format", "{{.DockerRootDir}}")
root = out if code == 0 and out.startswith("/") else "/var/lib/docker"
try:
    st = os.statvfs(root)
    free_gb = st.f_bavail * st.f_frsize / 1e9
    report("OK" if free_gb >= 5 else "AVISO", f"espaço livre para imagens ({root}): {free_gb:.1f} GB",
           None if free_gb >= 5 else "as imagens do lab ocupam ~2 GB; libere espaço")
except OSError:
    # Sem permissão de ler a raiz do Docker (comum sem root): checa a home.
    st = os.statvfs(os.path.expanduser("~"))
    report("OK", f"espaço livre na home: {st.f_bavail * st.f_frsize / 1e9:.1f} GB "
                 f"(não foi possível ler {root})")

missing = [img for img in IMAGES if run("docker", "image", "inspect", img)[0] != 0]
if missing:
    report("AVISO", f"imagens base ainda não baixadas: {', '.join(missing)}",
           "o primeiro './scripts/lab.sh up' precisa de internet (Docker Hub)")
else:
    report("OK", "imagens base já presentes")

# ---- rede: portas e sub-redes ----------------------------------------------
code, out = run("docker", "ps", "--filter", f"label=com.docker.compose.project={PROJECT}",
                "--format", "{{.Names}}")
lab_running = code == 0 and bool(out)
for port in PORTS:
    if lab_running:
        break
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        s.bind(("0.0.0.0", port))
        report("OK", f"porta {port} livre")
    except OSError:
        report("FALHA", f"porta {port} já está em uso por outro programa",
               f"descubra quem usa: ss -ltnp | grep :{port}")
    finally:
        s.close()
if lab_running:
    report("OK", "lab já está rodando; portas 8080-8082 pertencem a ele")

# Bridges do próprio projeto não contam como conflito.
own_bridges = set()
code, out = run("docker", "network", "ls", "--filter", f"label=com.docker.compose.project={PROJECT}",
                "--format", "{{.ID}}")
if code == 0:
    own_bridges = {f"br-{nid[:12]}" for nid in out.split()}

routes = []
with open("/proc/net/route") as fh:
    next(fh)
    for line in fh:
        f = line.split()
        dest = socket.inet_ntoa(int(f[1], 16).to_bytes(4, "little"))
        mask = socket.inet_ntoa(int(f[7], 16).to_bytes(4, "little"))
        if dest == "0.0.0.0":
            continue
        routes.append((f[0], ipaddress.ip_network(f"{dest}/{mask}", strict=False)))

for name, cidr in SUBNETS.items():
    net = ipaddress.ip_network(cidr)
    clashes = [(i, r) for i, r in routes if r.overlaps(net) and i not in own_bridges]
    if clashes:
        desc = ", ".join(f"{r} em {i}" for i, r in clashes)
        report("FALHA", f"sub-rede {cidr} ({name}) colide com {desc}",
               "se for outra rede Docker, remova-a (docker network rm); se for a rede física "
               "do laboratório, o lab cortaria o acesso a ela: avise antes de subir")
    else:
        report("OK", f"sub-rede {cidr} ({name}) sem conflito com as rotas do host")

# ---- informativos ----------------------------------------------------------
code, out = run("systemctl", "is-active", "avahi-daemon")
if out == "active":
    report("OK", "avahi-daemon do host ativo: ele também verá a rede do lab via mDNS; "
                 "inofensivo para os testes (eles procuram nomes específicos)")

print()
print("Resultado:", "PRONTO para './scripts/lab.sh up'" if failures == 0 else f"{failures} FALHA(s)")
sys.exit(1 if failures else 0)
