#!/usr/bin/env python3
"""Check the rendered Business stack without contacting a Docker daemon."""
import json
import sys

model = json.load(sys.stdin)
services = model["services"]
origins = {"excalidraw": 5443, "docuseal-origin": 5444,
           "invoice-ninja-nginx": 5445, "n8n-origin": 5446}
assert not {"cloudflared", "nginx-manager"} & services.keys()
assert {k for k, v in services.items() if v.get("ports")} == origins.keys()
for name, port in origins.items():
    entry, = services[name]["ports"]
    assert entry["host_ip"] == "127.0.0.1" and int(entry["published"]) == port
    assert entry["target"] == 443
    assert "homelab" in services[name]["networks"]

for name, network in {
    "docuseal": "docuseal-internal", "docuseal-postgres": "docuseal-internal",
    "invoice-ninja-app": "invoice-internal", "invoice-ninja-db": "invoice-internal",
    "n8n": "n8n-internal", "n8n-postgres": "n8n-internal",
}.items():
    assert set(services[name]["networks"]) == {network}
    assert model["networks"][network]["internal"] is True
    assert "@sha256:" in services[name]["image"]

for volume in ("docuseal_postgres", "invoice_ninja_db", "n8n_postgres"):
    assert model["volumes"][volume]["external"] is True
assert services["invoice-ninja-app"]["entrypoint"] == ["/usr/local/sbin/php-fpm", "-F"]
assert services["invoice-ninja-app"]["environment"]["MAIL_MAILER"] == "log"
assert services["n8n"]["environment"]["DB_POSTGRESDB_HOST"] == "n8n-postgres-production"
print("Business topology, mounts and disabled Invoice Ninja side effects verified")
