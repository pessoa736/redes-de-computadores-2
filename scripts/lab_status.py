#!/usr/bin/env python3
"""Agrega processos Docker e verificações funcionais dos serviços do laboratório."""

import argparse
import json
import subprocess
import sys
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMPOSE = ["docker", "compose", "--project-directory", str(ROOT),
           "-f", str(ROOT / "docker-compose.yml")]
ENDPOINTS = {
    "app1": "http://localhost:8081",
    "app2": "http://localhost:8082",
    "proxy-rev": "http://localhost:8080",
}
SERVICES = ("app1", "app2", "proxy-rev", "dnsmasq", "bind9")


def now():
    return datetime.now(timezone.utc).isoformat()


def run(args):
    result = subprocess.run(args, capture_output=True, text=True)
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip() or f"exit {result.returncode}")
    return result.stdout


def containers():
    ids = run(COMPOSE + ["ps", "-a", "-q"]).split()
    if not ids:
        return {}
    data = json.loads(run(["docker", "inspect", *ids]))
    result = {}
    for item in data:
        service = item.get("Config", {}).get("Labels", {}).get("com.docker.compose.service")
        if not service:
            continue
        state = item.get("State", {})
        result[service] = {
            "container": item.get("Name", "").lstrip("/"),
            "status": state.get("Status", "unknown"),
            "running": state.get("Running", False),
            "restarting": state.get("Restarting", False),
            "restart_count": item.get("RestartCount", 0),
            "started_at": state.get("StartedAt"),
            "exit_code": state.get("ExitCode"),
        }
    return result


def fetch_json(url):
    try:
        with urllib.request.urlopen(url, timeout=15) as response:
            return json.load(response)
    except Exception as exc:
        return {"state": "DOWN", "error": str(exc), "checked_at": now()}


def functional_states(processes):
    details = {service: {} for service in SERVICES}
    for service, base in ENDPOINTS.items():
        details[service] = {
            "status": fetch_json(base + "/status"),
            "details": fetch_json(base + "/details"),
        }

    proxy_details = details["proxy-rev"].get("details", {})
    infra = proxy_details.get("details", {}).get("infrastructure", {})
    for service in ("dnsmasq", "bind9"):
        if service in infra:
            details[service] = {"status": infra[service], "details": infra[service]}

    result = {}
    for service in SERVICES:
        process = processes.get(service, {
            "container": None, "status": "absent", "running": False,
            "restarting": False, "restart_count": 0,
        })
        functional = details[service].get("status", {})
        if not process["running"]:
            state = "DOWN"
        else:
            state = functional.get("state", "UNKNOWN")
        result[service] = {
            "state": state,
            "process": process,
            "functional": details[service],
        }
    return result


def overall_states(services):
    core_names = ("app1", "app2", "proxy-rev", "dnsmasq")
    core_values = [services[name]["state"] for name in core_names]
    if all(state == "READY" for state in core_values):
        core = "READY"
    elif all(state == "DOWN" for state in core_values):
        core = "DOWN"
    else:
        core = "DEGRADED"
    # BIND9 é o DNS secundário (redundância); fora do ar ele rebaixa o global.
    global_state = core
    if services["bind9"]["state"] != "READY" and core == "READY":
        global_state = "DEGRADED"
    return core, global_state


def report():
    processes = containers()
    services = functional_states(processes)
    core, global_state = overall_states(services)
    return {
        "checked_at": now(),
        "core_state": core,
        "global_state": global_state,
        "services": services,
    }


def print_human(data):
    print(f"GLOBAL: {data['global_state']}  CORE: {data['core_state']}  "
          f"CHECKED_AT: {data['checked_at']}")
    print(f"{'SERVICE':<12} {'PROCESS':<13} {'RESTARTS':<9} {'STATE':<10} DETAIL")
    for service in SERVICES:
        item = data["services"][service]
        process = item["process"]
        functional = item["functional"].get("status", {})
        detail = functional.get("error", "")
        print(f"{service:<12} {process['status']:<13} {process['restart_count']:<9} "
              f"{item['state']:<10} {detail}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--details", action="store_true",
                        help="imprime JSON completo, incluindo medidas e últimas falhas")
    args = parser.parse_args()
    try:
        data = report()
    except Exception as exc:
        print(f"ERRO: não foi possível medir o laboratório: {exc}", file=sys.stderr)
        return 2
    if args.details:
        print(json.dumps(data, ensure_ascii=False, indent=2))
    else:
        print_human(data)
    # Zero significa que a medição foi obtida; o estado DOWN é dado, não erro do comando.
    return 0


if __name__ == "__main__":
    sys.exit(main())
