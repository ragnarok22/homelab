#!/usr/bin/env python3
"""Validate the default business deployment's private database topology."""
import json
import sys

model = json.load(sys.stdin)
services = model["services"]
assert not {"cloudflared", "nginx-manager"} & services.keys()

for name, network in {
    "docuseal-postgres": "docuseal-internal",
    "invoice-ninja-db": "invoice-internal",
    "n8n-postgres": "n8n-internal",
}.items():
    assert not services[name].get("ports"), name
    assert set(services[name]["networks"]) == {network}, name
    assert model["networks"][network]["internal"] is True, name

for name in ("excalidraw", "docuseal", "invoice-ninja-nginx", "n8n"):
    assert not services[name].get("ports"), name
    assert "homelab" in services[name]["networks"], name

for volume in ("docuseal_postgres", "invoice_ninja_db", "n8n_postgres"):
    assert not model["volumes"][volume].get("external"), volume

print("Private database topology and default managed volumes verified")
