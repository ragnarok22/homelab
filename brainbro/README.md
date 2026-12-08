# BrainBro and Hermes integration

BrainBro is an independent Business Docker service. Hermes Agent and Hermes UI
remain on the dedicated Hermes VM; the native agent's per-profile
[hermes-brainbro](https://github.com/ragnarok22/hermes-brainbro) plugin connects to BrainBro
over HTTPS. The existing Hermes UI Compose deployment uses host networking to reach
the agent and Dashboard on loopback, so the Memory tab remains available.

## Deploy BrainBro (Business host)

Based on [BrainBro v1.2.0](https://github.com/TheBrainBro/brainbro/blob/v1.2.0/docker-compose.production.yml).
The embedder adds about 600 MB RAM beyond the API, worker, database and Redis.
Check available RAM, disk and a verified backup destination first. Do not deploy
an additional copy of the stack on Home or Hermes.

From the homelab repository root:

```sh
umask 077
cp -n brainbro/example.env brainbro/.env
chmod 600 brainbro/.env
# Edit brainbro/.env with unique secrets, hostname and time zone.
docker compose -f compose.business.yaml config --quiet
docker compose -f compose.business.yaml pull brainbro brainbro-worker brainbro-migrate brainbro-postgres brainbro-redis brainbro-embedder
docker compose -f compose.business.yaml up -d brainbro brainbro-worker brainbro-embedder
docker compose -f compose.business.yaml ps -a brainbro brainbro-worker brainbro-migrate brainbro-postgres brainbro-redis brainbro-embedder
```

The migration job should exit successfully, and the API and data services should
be healthy. The API is reachable at `brainbro:8000` on the Business host's
external `homelab` network only. No database, Redis, embedder or app port is
published. For an existing Business deployment, create the new private env file
before running commands against the updated root.

## Private HTTPS ingress

If the proxy is on Business, use `http://brainbro:8000` as its upstream.
For a cross-host proxy, use the repository's optional mTLS origin:

1. Configure `origins/.env` and `origins/private/brainbro/` as described in the
   [root README](../README.md#optional-cross-host-mtls).
2. Start only the BrainBro origin:
   `docker compose --env-file origins/.env -f compose.mtls.yaml up -d brainbro-origin`.
3. Point the existing HTTPS proxy to the private origin (default port 5447).
   Verify the server certificate and SNI; authenticate the proxy with its client
   certificate. Preserve the original Host and HTTPS scheme, support WebSockets,
   disable response buffering for SSE, and restrict access to the trusted LAN/VPN.
   The shared origin template limits requests to 100 MiB; keep import payloads
   below that limit including multipart overhead, or adjust a private proxy template.
4. Set `BRAINBRO_HOSTNAMES` to the exact hostname served by the proxy. Use
   `APP_PROXY=none` as configured; upstream rate limits will share the proxy's
   client address rather than trusting unverified forwarded headers.
5. Test `https://brainbro.example.com/api/health/`, login, upload, live note
   editing and semantic search. Verify direct origin access without mTLS fails.
   The private Hermes VM must be able to resolve the hostname and validate its
   TLS certificate. Do not expose MCP publicly just for local Hermes.

## Connect Hermes (Hermes VM)

Keep the current Gateway and Dashboard configurations; use loopback for their
listeners (defaults 8642 and 9119). Configure `hermes-ui/.env` with the actual
gateway key, and the separate Dashboard session and Memory-read tokens if those
features are enabled. Keep the UI's host networking and loopback bind. Start
only the existing Hermes deployment on the Hermes VM:

```sh
docker compose -f compose.hermes.yaml config --quiet
docker compose -f compose.hermes.yaml up -d
```

See the [Hermes UI installation guide](https://github.com/ragnarok22/hermes-ui/blob/main/INSTALLATION.md#optional-read-only-memory)
to install the read-only Dashboard plugin and configure its tokens. Use an SSH
tunnel for initial setup (forward local 8080 to the VM's loopback 8080), or a
private authenticated reverse proxy following the upstream guide. Do not
publish Gateway, Dashboard or UI ports directly. A shared UI instance exposes
all profiles connected to it to its authorized users.

For each Hermes profile to integrate, create a dedicated BrainBro collection
and personal token with read, capture and edit permissions, not publishing.
Use separate BrainBro accounts and tokens for mutually untrusted profiles:
the adapter's collection filtering is not an authorization boundary.

As the Hermes service user, set `PROFILE_HOME` to that profile's actual Hermes
home (default profile: `$HOME/.hermes`; standard named profile:
`$HOME/.hermes/profiles/<name>`). Review any existing plugin before changing it.
For a fresh plugin installation:

```sh
mkdir -p "$PROFILE_HOME/plugins"
git clone https://github.com/ragnarok22/hermes-brainbro.git "$PROFILE_HOME/plugins/brainbro"
git -C "$PROFILE_HOME/plugins/brainbro" checkout --detach adb240a2368e8c3ef048fe141eb924a3c5b4ab08
```

Add these values to the profile's existing private `.env` (mode 0600; do not
replace unrelated settings):

```dotenv
BRAINBRO_MCP_URL=https://brainbro.example.com/api/mcp
BRAINBRO_API_TOKEN=replace-with-a-profile-specific-token
BRAINBRO_COLLECTION_ID=replace-with-the-collection-uuid
BRAINBRO_TIMEOUT=3
BRAINBRO_RECALL_LIMIT=5
```

Merge into the profile's existing `config.yaml`:

```yaml
memory:
  provider: brainbro
```

Use a compatible Hermes version supporting external memory providers and
profile-scoped settings. Approve the reviewed plugin if Hermes requires it.
Restart the corresponding gateway or start a new session during a maintenance
window. First use a disposable collection: test remember/recall/edit/archive,
profile isolation and continued native memory when BrainBro is unavailable.
Only then enable other profiles. The adapter does not mirror full conversations
or replay failed writes; native Hermes memory remains authoritative.

## Backups, restore and rollback

The upstream worker creates database dumps daily and before migrations, but
these live on the same disk. Enable the repository's Business backup job's
BrainBro integration with `BRAINBRO_BACKUP_ENABLED=1` in its private execution
environment once the stack is deployed. The job saves a logical database dump
and the `/data/storage` attachment volume, with checksums. Back up the private
`.env` (including the original secret key), proxy configuration, certificates
and Hermes profiles/UI config separately to encrypted independent storage.
Do not rely on same-host dumps alone.

The routine dump and attachment archive are taken separately while services may
be running. For a consistent migration/restore point, stop the BrainBro API and
worker during the coordinated backup (leave PostgreSQL available) and prevent
other writers. Rehearse restore on an isolated copy with PostgreSQL 17/pgvector,
restore the SQL dump and uploaded files with compatible ownership, reuse the
original secret key, and validate login, notes, attachments and MCP before
cutover. See [upstream backups](https://github.com/TheBrainBro/brainbro/blob/v1.2.0/docs/backups.md).

To roll back only the Hermes integration, restore the previous memory provider
and profile settings, then restart the gateway; do not delete native memory or
BrainBro notes. For BrainBro, stop the dedicated origin and its six services
using their respective Compose roots, keeping every volume intact. Do not run
`down -v` against the Business stack. For an application downgrade across a
migration, restore a verified compatible database and storage snapshot instead
of pointing old images at a migrated database. Reconcile any intervening writes.
