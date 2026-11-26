#!/usr/bin/env python3
"""Status vivo dos apps e do proxy, sem framework ou dados estáticos."""

import json
import os
import re
import subprocess
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

ROLE = os.environ.get("STATUS_ROLE", "unknown")
DNS1 = os.environ.get("DNS_SERVER", "172.20.0.100")
DNS2 = os.environ.get("DNS2_SERVER", "172.20.0.101")
DOMAIN = os.environ.get("DOMAIN", "DomainExpansion.com")
APP_NAMES = {
    "app1": os.environ.get("APP1_NAME", f"app-super-fodastico-1.{DOMAIN}"),
    "app2": os.environ.get("APP2_NAME", f"app-super-fodastico-2.{DOMAIN}"),
}
MARKERS = {
    "app1": os.environ.get("APP1_MARKER", "<h1>app1</h1>"),
    "app2": os.environ.get("APP2_MARKER", "<h1>app2</h1>"),
}
HISTORY: dict[str, Any] = {}
HISTORY_LOCK = threading.Lock()


def checked_at():
    return datetime.now(timezone.utc).isoformat()


def command(args, timeout=3):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"exit {result.returncode}")
    return result.stdout


def error_result(error, **extra):
    return {"state": "DOWN", "error": str(error), **extra}


def dig(server, name, record="A"):
    """Consulta direta ao servidor; respostas vazias também são evidência."""
    try:
        output = command([
            "dig", f"@{server}", "+time=1", "+tries=1", "+noall", "+answer",
            name, record,
        ], timeout=3)
        answers = []
        for line in output.splitlines():
            fields = line.split()
            if len(fields) >= 5 and fields[3] == record:
                # SOA tem vários campos (mname rname serial ...); guarda todos.
                answers.append(" ".join(fields[4:]) if record == "SOA" else fields[4])
        return {"state": "READY" if answers else "DOWN", "answers": answers,
                "server": server, "name": name, "type": record}
    except Exception as exc:
        return error_result(exc, answers=[], server=server, name=name, type=record)


def http_check(url, marker=None):
    try:
        with urllib.request.urlopen(url, timeout=2) as response:
            body = response.read(256 * 1024).decode("utf-8", errors="replace")
            if marker and marker not in body:
                raise RuntimeError(f"marcador ausente: {marker}")
            return {"state": "READY", "http_status": response.status, "url": url}
    except Exception as exc:
        return error_result(exc, url=url)


def mdns_query(name, timeout=1.5):
    """Consulta mDNS de verdade (RFC 6762), sem ns1/ns2 nem bibliotecas.

    Envia uma pergunta A para o grupo 224.0.0.251:5353 a partir de uma porta
    efêmera ("legacy unicast"): quem possui o nome responde direto para nós.
    Devolve os IPv4 anunciados e quem respondeu.
    """
    import random
    import socket
    import struct

    tid = random.randint(1, 0xFFFF)
    qname = b"".join(bytes([len(p)]) + p.encode() for p in name.rstrip(".").split("."))
    packet = struct.pack("!HHHHHH", tid, 0, 1, 0, 0, 0) + qname + b"\0" + struct.pack("!HH", 1, 1)

    def skip_name(data, offset):
        while True:
            length = data[offset]
            if length == 0:
                return offset + 1
            if length & 0xC0 == 0xC0:      # ponteiro de compressão
                return offset + 2
            offset += 1 + length

    answers, responders = set(), set()
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
        sock.settimeout(timeout)
        sock.sendto(packet, ("224.0.0.251", 5353))
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                data, source = sock.recvfrom(4096)
            except socket.timeout:
                break
            if len(data) < 12 or struct.unpack("!H", data[:2])[0] != tid:
                continue
            qd, an = struct.unpack("!HH", data[4:8])
            offset = 12
            for _ in range(qd):
                offset = skip_name(data, offset) + 4
            for _ in range(an):
                offset = skip_name(data, offset)
                rtype, _cls, _ttl, rdlen = struct.unpack("!HHIH", data[offset:offset + 10])
                offset += 10
                if rtype == 1 and rdlen == 4:
                    answers.add(socket.inet_ntoa(data[offset:offset + 4]))
                    responders.add(source[0])
                offset += rdlen
    finally:
        sock.close()
    return sorted(answers), sorted(responders)


def mdns_check():
    name = os.uname().nodename + ".local"
    result: dict[str, Any] = {"name": name, "group": "224.0.0.251:5353",
                              "service": "_http._tcp porta 90"}
    running = False
    for comm in Path("/proc").glob("[0-9]*/comm"):
        try:
            if comm.read_text().strip() == "avahi-daemon":
                running = True
                break
        except OSError:
            continue
    if not running:
        return {**result, "state": "DOWN", "error": "avahi-daemon não está rodando"}
    try:
        answers, responders = mdns_query(name)
    except Exception as exc:
        return {**result, "state": "DOWN", "error": f"consulta mDNS falhou: {exc}"}
    result.update(answers=answers, responders=responders)
    if answers:
        result["state"] = "READY"
    else:
        result["state"] = "DEGRADED"
        result["error"] = f"ninguém respondeu {name} por multicast"
    return result


def pool_ip(value):
    parts = value.split(".")
    return (len(parts) == 4 and parts[:3] == ["172", "20", "0"]
            and parts[3].isdigit() and 110 <= int(parts[3]) <= 150)


def app_addresses():
    data = json.loads(command(["ip", "-j", "-4", "-details", "addr", "show", "dev", "eth0"]))
    addresses: list[dict[str, Any]] = []
    for interface in data:
        for item in interface.get("addr_info", []):
            addresses.append({
                "ip": item.get("local"),
                "prefix": item.get("prefixlen"),
                "scope": item.get("scope"),
                "dynamic": item.get("dynamic", False),
                "valid_life_time": item.get("valid_life_time"),
            })
    return addresses


def latest_isc_lease():
    path = Path("/var/lib/dhcp/dhclient.leases")
    if not path.exists():
        return {"present": False}
    text = path.read_text()
    blocks = re.findall(r"lease\s*\{(.*?)\}", text, flags=re.DOTALL)
    if not blocks:
        return {"present": False}
    block = blocks[-1]
    result: dict[str, Any] = {"present": True}
    fixed = re.search(r"fixed-address\s+([^;]+);", block)
    if fixed:
        result["ip"] = fixed.group(1)
    for key, option in (("hostname", "host-name"), ("domain", "domain-name")):
        match = re.search(rf'option\s+{option}\s+"([^"]*)";', block)
        if match:
            result[key] = match.group(1)
    for key in ("renew", "rebind", "expire"):
        match = re.search(rf"^\s*{key}\s+([^;]+);", block, flags=re.MULTILINE)
        if match:
            result[key] = match.group(1)
    return result


def app_snapshot():
    checks: dict[str, Any] = {}
    details: dict[str, Any] = {"role": "app", "fqdn": os.environ.get("APP_FQDN", "")}
    checks["nginx"] = http_check("http://127.0.0.1:90/", os.environ.get("EXPECTED_MARKER"))
    try:
        addresses = app_addresses()
        details["addresses"] = addresses
        dhcp_ips = [item["ip"] for item in addresses if pool_ip(item.get("ip", ""))]
        docker_ips = [item["ip"] for item in addresses
                      if item.get("scope") == "global" and not pool_ip(item.get("ip", ""))]
        details["docker_ips"] = docker_ips
        details["dhcp_ips"] = dhcp_ips
        details["lease"] = latest_isc_lease()
        checks["dhcp"] = {
            "state": "READY" if dhcp_ips and details["lease"].get("present") else "DOWN",
            "ips": dhcp_ips,
        }
        if not dhcp_ips:
            checks["dhcp"]["error"] = "nenhum IP do pool 172.20.0.110–150"
        answers = dig(DNS1, details["fqdn"])
        checks["dns"] = answers
        if len(answers["answers"]) == 1 and answers["answers"][0] in dhcp_ips:
            checks["dns"]["state"] = "READY"
        else:
            checks["dns"]["state"] = "DEGRADED"
            checks["dns"]["error"] = "nome não possui exatamente um A com o IP DHCP atual"
    except Exception as exc:
        checks["dhcp"] = error_result(exc)
        checks["dns"] = error_result(exc)
    checks["mdns"] = mdns_check()

    states = [check["state"] for check in checks.values()]
    if checks["nginx"]["state"] != "READY":
        state = "DOWN"
    elif all(value == "READY" for value in states):
        state = "READY"
    else:
        state = "DEGRADED"
    return state, checks, details


def active_dnsmasq_leases():
    path = Path("/state/dnsmasq/dnsmasq.leases")
    if not path.exists():
        raise FileNotFoundError(path)
    now = time.time()
    leases = []
    for line in path.read_text().splitlines():
        fields = line.split()
        if len(fields) < 5:
            continue
        expiry = int(fields[0])
        if expiry and expiry <= now:
            continue
        leases.append({
            "ip": fields[2],
            "hostname": fields[3],
            "expires_at": datetime.fromtimestamp(expiry, timezone.utc).isoformat(),
        })
    return leases


def dnsmasq_snapshot():
    result: dict[str, Any] = {"state": "READY", "server": DNS1, "pool": "172.20.0.110–150"}
    ns1 = dig(DNS1, f"ns1.{DOMAIN}")
    result["ns1"] = ns1
    if ns1["answers"] != ["172.20.0.100"]:
        result["state"] = "DOWN"
        result["error"] = "ns1 não respondeu corretamente"
    try:
        leases = active_dnsmasq_leases()
        result["active_leases"] = leases
        result["lease_count"] = len(leases)
        records = []
        for app, fqdn in APP_NAMES.items():
            hostname = fqdn.split(".")[0]
            lease_ips = [lease["ip"] for lease in leases if lease["hostname"] == hostname]
            query = dig(DNS1, fqdn)
            expected = lease_ips[-1] if lease_ips else None
            good = expected and query["answers"] == [expected]
            if not good:
                query["state"] = "DEGRADED"
                query["error"] = "registro não possui exatamente o A do lease ativo"
                result["state"] = "DEGRADED"
                result["error"] = f"lease/DNS divergentes em {fqdn}"
            records.append({"app": app, "expected": expected, **query})
        result["records"] = records
    except Exception as exc:
        result["state"] = "DEGRADED" if result["state"] == "READY" else result["state"]
        result["error"] = str(exc)
        result["active_leases"] = []
        result["lease_count"] = 0
    return result


def bind9_snapshot():
    """ns2 é secundário do ns1: precisa ter o mesmo serial e os mesmos A."""
    result: dict[str, Any] = {"state": "READY", "server": DNS2,
                              "role": "secundário de DomainExpansion.com (AXFR do ns1)"}
    soa2 = dig(DNS2, DOMAIN, "SOA")
    soa1 = dig(DNS1, DOMAIN, "SOA")
    result["soa"] = soa2
    if not soa2["answers"]:
        result["state"] = "DOWN"
        result["error"] = soa2.get("error", "ns2 não respondeu o SOA da zona")
        return result
    serial2 = soa2["answers"][0].split()[2] if soa2["answers"] else None
    serial1 = soa1["answers"][0].split()[2] if soa1["answers"] else None
    result["serial_ns2"] = serial2
    result["serial_ns1"] = serial1
    # Fase 4: com o ns1 fora do ar não há referência para comparar. O ns2
    # continua servindo a última cópia transferida (até o expire do SOA),
    # que é justamente o papel de um secundário: isso não é "desatualizado".
    if serial1 is None:
        result["reference"] = ("ns1 inacessível: comparação impossível; "
                               "ns2 serve a última cópia transferida")
    # Serial diferente é normal por até ~10 s (max-refresh-time); só os
    # registros divergentes rebaixam o estado.
    records = []
    for app, fqdn in APP_NAMES.items():
        a2 = dig(DNS2, fqdn)
        if serial1 is None:
            if not a2["answers"]:
                a2["state"] = "DEGRADED"
                result["state"] = "DEGRADED"
                result["error"] = f"ns2 sem resposta para {fqdn}"
            records.append({"app": app, "expected": None, **a2})
            continue
        a1 = dig(DNS1, fqdn)
        if not a2["answers"] or a2["answers"] != a1["answers"]:
            a2["state"] = "DEGRADED"
            a2["error"] = f"ns2={a2['answers']} difere do ns1={a1['answers']}"
            result["state"] = "DEGRADED"
            result["error"] = f"zona do ns2 desatualizada em {fqdn}"
        records.append({"app": app, "expected": a1["answers"], **a2})
    result["records"] = records
    return result


def proxy_snapshot():
    checks: dict[str, Any] = {"nginx": http_check("http://127.0.0.1:90/")}
    upstreams: dict[str, Any] = {}
    route_alive = 0
    for app, fqdn in APP_NAMES.items():
        dns = dig(DNS1, fqdn)
        addresses = dns["answers"]
        backend = (http_check(f"http://{addresses[0]}:90/", MARKERS[app])
                   if len(addresses) == 1 else
                   {"state": "DOWN", "error": "DNS não forneceu exatamente um endereço"})
        route = http_check(f"http://127.0.0.1:90/{app}/", MARKERS[app])
        # Rota alternativa resolvida pelo ns2 (Fase 4): se o ns1 cair, o app
        # continua alcançável por ela, então o proxy não está "DOWN".
        ns2_route = http_check(f"http://127.0.0.1:90/ns2/{fqdn.split('.')[0]}/", MARKERS[app])
        reachable = route["state"] == "READY" or ns2_route["state"] == "READY"
        if reachable:
            route_alive += 1
        upstream_state = "READY"
        if any(item["state"] != "READY" for item in (dns, backend, route)):
            upstream_state = "DEGRADED" if reachable else "DOWN"
        upstreams[app] = {
            "state": upstream_state,
            "hostname": fqdn,
            "dns": dns,
            "backend": backend,
            "proxy_route": route,
            "ns2_route": ns2_route,
        }
    checks["dnsmasq"] = dnsmasq_snapshot()
    checks["bind9"] = bind9_snapshot()
    details: dict[str, Any] = {"role": "proxy", "upstreams": upstreams}
    # O resumo não precisa repetir toda a infraestrutura; /details mantém tudo.
    infra = {"dnsmasq": checks.pop("dnsmasq"), "bind9": checks.pop("bind9")}
    details["infrastructure"] = infra

    if checks["nginx"]["state"] != "READY" or route_alive == 0:
        state = "DOWN"
    elif (all(item["state"] == "READY" for item in upstreams.values())
          and infra["dnsmasq"]["state"] == "READY"):
        state = "READY"
    else:
        state = "DEGRADED"
    return state, checks, details


def collect_errors(value, path=""):
    errors = []
    if isinstance(value, dict):
        if value.get("state") in {"DOWN", "DEGRADED", "UNKNOWN"} and value.get("error"):
            errors.append({"check": path, "error": value["error"]})
        for key, child in value.items():
            if isinstance(child, (dict, list)):
                errors.extend(collect_errors(child, f"{path}.{key}" if path else key))
    elif isinstance(value, list):
        for index, child in enumerate(value):
            errors.extend(collect_errors(child, f"{path}[{index}]"))
    return errors


def snapshot(details_requested):
    state, checks, details = (app_snapshot() if ROLE.startswith("app") else proxy_snapshot())
    errors = collect_errors({"checks": checks, "details": details})
    if errors:
        with HISTORY_LOCK:
            service_history = HISTORY.setdefault(ROLE, {})
            for item in errors:
                service_history[item["check"]] = {
                    "checked_at": checked_at(), "error": item["error"],
                }
    with HISTORY_LOCK:
        failure_history = {
            path: dict(item) for path, item in HISTORY.get(ROLE, {}).items()
        }
    last_failure = None
    if failure_history:
        latest_path = max(failure_history, key=lambda path: failure_history[path]["checked_at"])
        last_failure = {"check": latest_path, **failure_history[latest_path]}
    result: dict[str, Any] = {
        "service": ROLE,
        "state": state,
        "checked_at": checked_at(),
        "checks": checks,
        "last_failure": last_failure,
    }
    if details_requested:
        result["details"] = details
        result["failure_history"] = failure_history
    else:
        # /details é a única representação potencialmente extensa (leases, URLs).
        if ROLE == "proxy":
            result["upstreams"] = {
                name: {"state": item["state"], "hostname": item["hostname"]}
                for name, item in details["upstreams"].items()
            }
            result["infrastructure"] = {
                name: {"state": item["state"]}
                for name, item in details["infrastructure"].items()
            }
    return result


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path not in {"/status", "/details"}:
            self.send_error(404)
            return
        try:
            result = snapshot(self.path == "/details")
            status = 200
        except Exception as exc:
            result = {"service": ROLE, "state": "UNKNOWN", "checked_at": checked_at(),
                      "error": str(exc)}
            status = 500
        payload = json.dumps(result, ensure_ascii=False, indent=2).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    server = ThreadingHTTPServer(("0.0.0.0", 91), Handler)
    print(f"status server role={ROLE} listening=0.0.0.0:91", flush=True)
    server.serve_forever()
