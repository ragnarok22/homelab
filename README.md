# Homelab

[![Validate Compose](https://github.com/ragnarok22/homelab/actions/workflows/validate.yaml/badge.svg)](https://github.com/ragnarok22/homelab/actions/workflows/validate.yaml)
[![License](https://img.shields.io/github/license/ragnarok22/homelab)](LICENSE)

Self-hosted infrastructure on Proxmox VE, with independent Docker Compose deployments on three guests across two physical hosts.

## Architecture

| Deployment | Guest | Compose file |
|---|---|---|
| Home | Privileged Docker LXC with iGPU and data drive | `compose.home.yaml` |
| Business | Unprivileged Docker LXC | `compose.business.yaml` |
| Hermes | VM: native Hermes Agent plus Docker UI | `compose.hermes.yaml` |

Home Assistant OS and Pi-hole with Unbound remain separate Proxmox guests, outside Docker. Keep machine-specific addresses and credentials in ignored local configuration, not in this public repository.

### Services

| Home | Business | Hermes |
|---|---|---|
| Immich, Nextcloud | Invoice Ninja (MySQL) | Hermes Agent (native) |
| Jellyfin, Jellyseerr | DocuSeal (PostgreSQL) | Hermes UI (Docker) |
| Radarr, Sonarr, Prowlarr, qBittorrent, Suwayomi | n8n (dedicated PostgreSQL), Excalidraw | |
| Cloudflared, Nginx Proxy Manager, Diun | Cloudflared, Nginx Proxy Manager, Diun | |
| Homarr, Dash, Scrutiny, ntfy, Uptime Kuma | | |
| Watchtower, Duplicati | | |

Postiz and pgAdmin are retired from the deployment roots; their definitions are retained for rollback/reference. Watchtower remains on Home only; Business updates are deliberate, not automatic.

## Getting started

Use Docker Engine and Docker Compose v2.24.4 or newer. Clone the repository on each intended Docker host. Copy only the required service example.env files to the corresponding .env and configure credentials locally. Never copy production secrets into Git.

On Home and Business, create the external network once **on each host**:

```bash
docker network inspect homelab >/dev/null 2>&1 || docker network create homelab
```

Run only the file corresponding to the current host (do not combine the roots):

```bash
# Home Docker LXC
docker compose -f compose.home.yaml config --quiet
docker compose -f compose.home.yaml up -d

# Business Docker LXC
docker compose -f compose.business.yaml config --quiet
docker compose -f compose.business.yaml up -d
```

The Home and Business roots use the same project name, homelab, on different Docker engines. This preserves the conventional volume prefix; inspect the actual existing project name before migration. Keep existing relative bind mounts and the Home data disk at /home/Data. Do not run both roots on one engine.

Manage individual services through the deployment root to preserve project identity:

```bash
docker compose -f compose.home.yaml ps
docker compose -f compose.home.yaml logs -f jellyfin
docker compose -f compose.home.yaml up -d jellyfin
docker compose -f compose.home.yaml stop jellyfin
```

### Hermes VM

Install [Hermes Agent](https://hermes-agent.nousresearch.com/docs/getting-started/quickstart) natively and enable its API on 127.0.0.1:8642 with a private API_SERVER_KEY. Keep its gateway running with its existing service manager. Follow [Hermes UI installation](https://github.com/ragnarok22/hermes-ui/blob/main/INSTALLATION.md).

```bash
cp hermes-ui/example.env hermes-ui/.env
chmod 600 hermes-ui/.env
docker compose -f compose.hermes.yaml config --quiet
docker compose -f compose.hermes.yaml up -d
docker compose -f compose.hermes.yaml logs hermes-ui
```

Hermes UI uses host networking and listens on 127.0.0.1:8080. Configure the API key privately in hermes-ui/.env or use the private first-run link printed in logs. From another computer, use SSH forwarding (replace user and host):

```bash
ssh -N -L 127.0.0.1:8080:127.0.0.1:8080 user@hermes-host
```

Keep the gateway and UI on loopback. Use an authenticated reverse proxy only if explicitly configured according to upstream instructions. The UI settings persist in hermes-ui-config. No privileged containers or Docker socket are needed on this VM.

## Networking and monitoring

Each Home/Business host has its own Cloudflared tunnel and Nginx Proxy Manager. Configure **distinct tunnel credentials and ingress routes** for each host; a Docker network is not shared across physical hosts. Proxy local service names via the local homelab network. Do not reuse the same tunnel token as an unintended replica for different origins.

Home hosts ntfy and Uptime Kuma. Set Business diun/.env's DIUN_NOTIF_NTFY_ENDPOINT to the reachable HTTPS ntfy URL on Home and configure a token if required. Use separate backup/disk push monitor URLs per host. Home Kuma can monitor Business endpoints over HTTPS, but its local Docker socket cannot inspect remote containers. Keep Docker sockets private.

Scrutiny and Jellyfin require the existing Home device passthrough. Business does not require that hardware. Home Duplicati keeps its original mounts and configuration; Business is not automatically covered by that instance.

## Backups

| Deployment | App-level backup | Default destination |
|---|---|---|
| Home | scripts/backup-home.sh | /home/Data/backup_homelab |
| Business | scripts/backup-business.sh | /var/backups/homelab |
| Hermes | Proxmox VM backup | Configured Proxmox backup storage |

Both scripts use the same implementation with explicit scopes, existing locking/timeouts, staging directories, retention and alerts. Home backs up Immich's database and Home configs. Business backs up n8n and DocuSeal PostgreSQL databases, Invoice Ninja MySQL, application volumes, and Business configs. Database volumes are restored from logical dumps, not live filesystem archives. Preserve local .env files separately in encrypted backups; the scripts do not explicitly archive them. Application archives can still contain sensitive data, so protect the backup directories and offsite storage.

Set BACKUP_ROOT to a suitable mounted backup destination where needed and ensure adequate space; keep staging on the same filesystem. Configure offsite copies for Business explicitly (Home Duplicati does not read Business storage). Schedule Proxmox backups for all guests, including Hermes, on independent storage; verify restoration and whether passed-through mounts are included.

Copy scripts/alerts.env.example to scripts/alerts.env on each host and configure its own push URLs. On Business set DISK_CHECK_PATHS="/" unless an additional backup mount needs monitoring. Example cron entries, run only the appropriate backup per host:

```cron
# Home
0 1 * * * /root/homelab/scripts/backup-home.sh >> /var/log/homelab-backup.log 2>&1
# Business
0 1 * * * /root/homelab/scripts/backup-business.sh >> /var/log/homelab-backup.log 2>&1
# Both hosts
*/30 * * * * /root/homelab/scripts/check-disk.sh >> /var/log/homelab-disk.log 2>&1
```

Replace the old backup.sh cron entry during migration. Do not run both scopes on one host. See [Migration guide](MIGRATION.md) before changing an existing deployment.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md). Each service keeps its own Compose definition and example.env. CI validates individual services, the deployment roots, service assignments and backup scripts.
