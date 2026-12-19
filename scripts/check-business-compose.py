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
    "brainbro-postgres": "brainbro-internal",
    "brainbro-redis": "brainbro-internal",
    "brainbro-embedder": "brainbro-internal",
    "brainbro-migrate": "brainbro-internal",
}.items():
    assert not services[name].get("ports"), name
    assert set(services[name]["networks"]) == {network}, name
    assert model["networks"][network]["internal"] is True, name

for name in ("excalidraw", "docuseal", "invoice-ninja-nginx", "n8n", "brainbro"):
    assert not services[name].get("ports"), name
    assert "homelab" in services[name]["networks"], name

assert set(services["brainbro"]["networks"]) == {"homelab", "brainbro-internal"}
assert set(services["brainbro-worker"]["networks"]) == {"brainbro-internal", "brainbro-egress"}
assert not services["brainbro-worker"].get("ports")
assert not model["networks"]["brainbro-egress"].get("internal")
for service in ("brainbro", "brainbro-worker"):
    assert services[service]["depends_on"]["brainbro-migrate"]["condition"] == "service_completed_successfully"

for volume in ("docuseal_postgres", "invoice_ninja_db", "n8n_postgres",
               "brainbro_postgres", "brainbro_redis", "brainbro_storage", "brainbro_backups", "brainbro_exports"):
    assert not model["volumes"][volume].get("external"), volume

print("Private database topology and default managed volumes verified")
