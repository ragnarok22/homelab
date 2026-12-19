# Homelab

[![Validate Compose](https://github.com/ragnarok22/homelab/actions/workflows/validate.yaml/badge.svg)](https://github.com/ragnarok22/homelab/actions/workflows/validate.yaml)
[![License](https://img.shields.io/github/license/ragnarok22/homelab)](LICENSE)

Reusable Docker Compose configurations for self-hosted services. Run individual services or use the example deployment groups below. Proxmox is optional.

| Deployment | Services |
| --- | --- |
| Home (`compose.home.yaml`) | Nginx Proxy Manager, Cloudflared, Immich, Jellyfin, Jellyseerr, *arr apps, qBittorrent, Suwayomi, monitoring and backups |
| Business (`compose.business.yaml`) | Excalidraw, DocuSeal, Invoice Ninja, n8n, Diun, BrainBro |
| Hermes (`compose.hermes.yaml`) | Hermes UI for a separately installed Hermes Agent |

## Getting started

Requires Docker Engine and Docker Compose v2.24.4 or later. Copy each selected service's `example.env` to `.env` and replace the placeholders with your own settings and unique secrets. Review hardware and storage mounts before starting services.

```sh
git clone https://github.com/ragnarok22/homelab.git
cd homelab
docker network inspect homelab >/dev/null 2>&1 || docker network create homelab

# Example: a single service
cp excalidraw/example.env excalidraw/.env
docker compose -f excalidraw/compose.yaml up -d

# Alternatively, configure all included services and start a deployment group
docker compose -f compose.business.yaml config --quiet
docker compose -f compose.business.yaml up -d
```

Use one deployment group per Docker host, or manage individual services separately. Do not deploy the same service through two Compose projects. Create the external `homelab` network on each host; Docker networks do not span hosts.

Keep existing project names, volume names and mounts when updating a deployment. Use a local `compose.*.override.yaml` with an explicit second `-f` argument for machine-specific changes; keep overrides, runtime files and credentials out of Git.

## Networking

On the same Docker host, point your reverse proxy at the service name on the `homelab` network:

| Service | Upstream |
| --- | --- |
| Excalidraw | `excalidraw:80` |
| DocuSeal | `docuseal:3000` |
| Invoice Ninja | `invoice-ninja-nginx:80` |
| n8n | `n8n:5678` |
| BrainBro | `brainbro:8000` |

Terminate public HTTPS at your reverse proxy. Database ports are not published. Configure the application URLs and trusted proxy settings in each service's local environment. For a fresh n8n installation, PostgreSQL creates a separate application role using the init script; existing databases must already contain the configured role.

### Optional cross-host mTLS

For a reverse proxy on another host, `compose.mtls.yaml` offers TLS-protected origins on configurable private bind addresses and ports. It is not required for local Docker networking.

1. Copy `origins/example.env` to `origins/.env`; set the LAN bind address and the reverse proxy's actual source IP.
2. For each enabled origin, place `origin.crt`, `origin.key` and the trusted client CA certificate (`ca.crt`) under `origins/private/<service>/`. Issue a server certificate with the appropriate SAN and a client certificate for the reverse proxy. Protect private keys and keep CA signing keys elsewhere.
3. Start only the required origins (for example, Excalidraw):

```sh
docker compose --env-file origins/.env -f compose.mtls.yaml up -d excalidraw-origin
```

Configure the reverse proxy with the origin's HTTPS address, client certificate/key, trusted server CA, certificate name verification and correct SNI. Verify that connections without the client certificate or from other IPs are rejected. Forward the original hostname and HTTPS scheme; set n8n's `N8N_PROXY_HOPS=2` if requests pass through both proxies. Do not publish origin or database ports to the internet.

## Hermes UI

Install [Hermes Agent](https://hermes-agent.nousresearch.com/docs/getting-started/quickstart) and enable its local API. Follow the [Hermes UI installation guide](https://github.com/ragnarok22/hermes-ui/blob/main/INSTALLATION.md), configure `hermes-ui/.env` and run `docker compose -f compose.hermes.yaml up -d`. The UI and agent API should remain on loopback or behind an authenticated proxy.

## BrainBro and Hermes memory

Deploy BrainBro on the Business Docker host, and keep Hermes Agent and Hermes UI on the separate Hermes VM. Follow the [BrainBro deployment and Hermes memory-provider guide](brainbro/README.md) for private HTTPS ingress, profile isolation, and backup/restore. Create `brainbro/.env` before using the updated Business deployment root. Enable `BRAINBRO_BACKUP_ENABLED=1` for the Business backup job after BrainBro is deployed.

## Backups and updates

Home runs Watchtower on the local Docker host. It checks running containers every 24 hours and updates only those with `com.centurylinklabs.watchtower.enable: "true"` under `labels:`. It follows the configured image tag. Major tags such as `jellyfin/jellyfin:12` stay within that release line; `latest` can cross major versions. Updates recreate containers and may briefly interrupt service. Watchtower keeps old images and anonymous volumes, so monitor disk usage.

Apply Watchtower first, then recreate the selected services through their existing Compose projects to activate the labels. Preserve local exclusions in an override. Set the label to `"false"` to opt out. Databases, Immich, Scrutiny, Suwayomi, Duplicati and Watchtower itself stay on manual updates. Standalone pgAdmin opts in on a host running Watchtower. Business and Hermes do not start Watchtower.

Set `BACKUP_ROOT` to a private backup destination and use `scripts/backup-home.sh` or `scripts/backup-business.sh` for the corresponding default container layout. The scripts create database dumps, application archives and checksums. Keep credentials, encryption keys and Compose overrides in a protected backup as well. Use encrypted independent storage and periodically test restores. Configure alerts with `scripts/alerts.env.example`.

To include an additional logical PostgreSQL database in a Home backup, set `HOME_EXTRA_POSTGRES_CONTAINER`, `HOME_EXTRA_POSTGRES_DATABASE` and optionally `HOME_EXTRA_POSTGRES_LABEL` (defaults to the database name). Set `HOME_BACKUP_EXTRA_SERVICES` to include extra service directories. Existing `NEXTCLOUD_POSTGRES_CONTAINER` and `NEXTCLOUD_DATABASE` settings remain supported for previously deployed installations. Leave `PRUNE_BACKUPS=0` until expiry is approved.

Before moving or upgrading an existing installation, record its actual project and mounts, take verified backups, and restore with compatible database versions. Stop source writers before the final copy and do not run duplicate workers or workflows. Keep the original data until the destination is verified; reconcile any new writes before rolling back. Never delete volumes to resolve a deployment conflict.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md). CI validates Compose definitions and backup scripts.
