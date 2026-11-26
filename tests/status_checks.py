#!/usr/bin/env python3
"""Asserções dos estados READY/DEGRADED/DOWN e da recuperação do proxy."""

import json
import subprocess
import sys
import time
import urllib.request
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
URLS = {
    "app1": "http://localhost:8081",
    "app2": "http://localhost:8082",
    "proxy": "http://localhost:8080",
}


def fetch(base, path="/status") -> dict[str, Any]:
    try:
        with urllib.request.urlopen(base + path, timeout=15) as response:
            return json.load(response)
    except Exception as exc:
        return {"state": "DOWN", "error": str(exc)}


def wait_state(base, expected, timeout=60, path="/status"):
    latest = None
    for _ in range(timeout):
        latest = fetch(base, path)
        if latest.get("state") == expected:
            return latest
        time.sleep(1)
    raise AssertionError(f"{base}{path}: esperado={expected}, observado={latest}")


def lab_report() -> dict[str, Any]:
    output = subprocess.check_output(
        ["python3", str(ROOT / "scripts/lab_status.py"), "--details"], text=True)
    return json.loads(output)


def baseline():
    for service in ("app1", "app2", "proxy"):
        wait_state(URLS[service], "READY")
    for app in ("app1", "app2"):
        data = fetch(URLS[app], "/details")
        details = data["details"]
        assert details["fqdn"].startswith(f"app-super-fodastico-{app[-1]}.")
        assert details["dhcp_ips"] and details["docker_ips"]
        assert details["lease"]["present"]
        assert data["checked_at"]
        via_proxy = fetch(URLS["proxy"], f"/{app}/status")
        assert via_proxy["service"] == app and via_proxy["state"] == "READY"
        print(f"OK: {app} /details contém IPs reais e /{app}/status funciona pelo proxy.")
    proxy = fetch(URLS["proxy"], "/details")
    for app in ("app1", "app2"):
        upstream = proxy["details"]["upstreams"][app]
        assert upstream["state"] == "READY"
        assert upstream["proxy_route"]["http_status"] == 200
    dnsmasq = proxy["details"]["infrastructure"]["dnsmasq"]
    assert dnsmasq["state"] == "READY"
    assert dnsmasq["lease_count"] >= 2
    assert all(record["answers"] == [record["expected"]]
               for record in dnsmasq["records"])
    print("OK: proxy mede DNS, backends, rotas e leases do dnsmasq.")
    report = lab_report()
    assert report["core_state"] == "READY"
    for service in ("app1", "app2", "proxy-rev", "dnsmasq", "bind9"):
        assert report["services"][service]["state"] == "READY"
    assert report["global_state"] == "READY"
    # Usa o MESMO snapshot que declarou READY: o ns2 converge por polling
    # (≤10 s), então um snapshot do proxy tirado antes pode estar atrasado.
    bind9 = report["services"]["bind9"]["functional"]["details"]
    assert all(record["answers"] == record["expected"] for record in bind9["records"])
    print("OK: lab status agrega core e global READY, com o BIND9 secundário em dia com o ns1.")


def degraded():
    proxy = wait_state(URLS["proxy"], "DEGRADED")
    assert proxy["upstreams"]["app1"]["state"] == "DOWN"
    assert proxy["upstreams"]["app2"]["state"] == "READY"
    assert fetch(URLS["app1"])["state"] == "DOWN"
    assert wait_state(URLS["app2"], "READY")["state"] == "READY"
    report = lab_report()
    assert report["services"]["app1"]["state"] == "DOWN"
    assert report["services"]["proxy-rev"]["state"] == "DEGRADED"
    assert report["services"]["app2"]["state"] == "READY"
    print("OK: app1 DOWN, proxy DEGRADED e app2 READY foram observados no endpoint e no agregado.")


def recovered():
    for service in ("app1", "app2", "proxy"):
        wait_state(URLS[service], "READY", timeout=90)
    proxy = fetch(URLS["proxy"], "/details")
    history = proxy.get("failure_history", {})
    assert any("app1" in path for path in history), history
    report = lab_report()
    assert report["core_state"] == "READY"
    print("OK: recuperação voltou para READY e a falha anterior de app1 permaneceu no histórico.")


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "baseline"
    {"baseline": baseline, "degraded": degraded, "recovered": recovered}[mode]()
