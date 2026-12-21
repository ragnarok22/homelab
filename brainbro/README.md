# BrainBro and Hermes integration

BrainBro is an independent Business Docker service. Hermes Agent and Hermes UI
remain on the dedicated Hermes VM; the native agent's per-profile
[hermes-brainbro](https://github.com/ragnarok22/hermes-brainbro) plugin connects to BrainBro
over HTTPS. The existing Hermes UI Compose deployment uses host networking to reach
the agent and Dashboard on loopback, so the Memory tab remains available.

## Deploy BrainBro (Business host)

Based on [BrainBro v1.4.0](https://github.com/TheBrainBro/brainbro/blob/v1.4.0/docker-compose.production.yml).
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

The commands above are for a **fresh** deployment. For an existing deployment,
do not change Compose project names, overwrite private settings or start the
aggregate against a standalone stack. Render with the existing private adapter,
compare the exact network membership and volume names with live Docker, keep
PostgreSQL 17 and Redis on their current compatible image digests, and pin the
reviewed app and embedder image digests in the private adapter. Rehearse the
migration against a restored backup first. For a dedicated mTLS origin, keep the
API and worker off the external `homelab` bridge in the adapter; connect only
the authenticated origin to the app's internal network. The migration job must
exit zero; no database, Redis, embedder or app port is published.

When upgrading from 1.3.0, update `BRAINBRO_VERSION=1.4.0` in the existing
environment file and refresh any private image pins. BrainBro applies four
database migrations. Its new GitHub release check is off by default here.
Set `BRAINBRO_UPDATE_CHECK=true` only if the worker can reach GitHub and you
want twice-daily checks. This setting does not install updates.

### File-content indexing is off by default

The internal-only `brainbro-extractor` and `brainbro-indexer` are behind the
`brainbro-file-indexing` profile. Leave `BRAINBRO_EXTRACTOR_URL` empty and the
profile inactive during the upgrade. This keeps indexing off even when upstream
defaults its server switch to on. This does not disable semantic search over
notes. The indexer uses the official `indexer` command and reads attachments
through a read-only mount. The extractor mounts no app data, has no credentials,
and its CPU allowance and Whisper language are explicit in `example.env`.

To enable indexing later, first check sizing and keep the server's file-search
switch off while reviewing the optional model. Set `BRAINBRO_EXTRACTOR_URL` to
`http://brainbro-extractor:8000`, include the Compose profile, and update the
API/worker plus the two optional services in the **same** deployment project.
After both optional services are healthy or ready, turn on **Settings → Server →
General → Search inside files** in an approved window. To disable again, turn
the setting off, stop the optional services, set the URL back to empty and
recreate the API and worker in the same project with the profile inactive.
Do not remove existing indexed data or volumes. File extraction
and speech recognition run locally; no extra public listener is needed.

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

BrainBro 1.4.0 replaces the MCP tool `import_image` with `import_file`.
Update saved prompts or scripts that call the old tool by name.

Use a new isolated Hermes test profile first. Create a private leaf collection (no subcollections or notes
shared into other collections), and give the profile a dedicated BrainBro account
and a token restricted by the server to that collection. Personal tokens have
all capabilities that the server permits within their reach, including delete;
`recall-only` is a client policy, not a credential permission boundary. Do not
reuse an account-wide token, share credentials across profiles or hand an agent
the operator's BrainBro account. Note that v1.3.0's migration adds `delete` to
pre-existing personal tokens: inventory those before upgrading and review the
permission change before migrating a server that already has personal tokens.

As the Hermes service user, set `PROFILE_HOME` to that profile's actual Hermes
home (default profile: `$HOME/.hermes`; standard named profile:
`$HOME/.hermes/profiles/<name>`). Review any existing plugin before changing it.
For a fresh plugin installation:

```sh
mkdir -p "$PROFILE_HOME/plugins"
git clone https://github.com/ragnarok22/hermes-brainbro.git "$PROFILE_HOME/plugins/brainbro"
git -C "$PROFILE_HOME/plugins/brainbro" checkout --detach 886a2285e50d7dbd1b99a38241380328e43a7fcb
```

Add these values to the profile's existing private `.env` (mode 0600; do not
replace unrelated settings):

```dotenv
BRAINBRO_MCP_URL=https://brainbro.example.com/api/mcp
BRAINBRO_API_TOKEN=replace-with-a-profile-specific-token
BRAINBRO_COLLECTION_ID=replace-with-the-collection-uuid
BRAINBRO_MODE=recall-only
BRAINBRO_TIMEOUT=3
BRAINBRO_RECALL_LIMIT=5
BRAINBRO_MIN_SCORE=0.5
```

Merge into the profile's existing `config.yaml`:

```yaml
memory:
  provider: brainbro
```

Enable the `brainbro` plugin in the test profile only and start a fresh test
session. The pinned revision supports Hermes 0.23.6 and 1.0.0 per its contract CI;
validate against the actually installed runtime. Use `brainbro_status` to
verify authentication, collection scope and sync state, then `brainbro_search`
and automatic recall in a fresh session. Switch only the test profile to
`read-write` for create/edit/archive, native memory mirroring, outage replay,
deduplication and restart persistence. Check collection isolation through the
server, not just through the plugin's local filtering. Native Hermes memory
continues working on a remote outage; the profile's durable queue must be
preserved and inspected instead of deleted on a blocked entry. No full turns
are mirrored. Return the test profile to `recall-only` after acceptance.

On Hermes Desktop, use the matching pinned Desktop half on the client and the
same revision on the backend. Verify selection of the test profile, scoped
search, connection and queue panels, redacted settings, and confirmation
before retry. A successful backend contract check does not prove rendering or
interactions on a remote macOS client.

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
cutover. Include Redis recovery state if queued work must survive a rollback.
See [upstream backups](https://github.com/TheBrainBro/brainbro/blob/v1.4.0/docs/backups.md).

To roll back only the Hermes integration, restore the previous memory provider
and profile settings, then start a fresh session as appropriate; do not delete
native memory, pending queue records or BrainBro notes. For BrainBro, keep the
API fenced and stop the API, worker and (if enabled) indexer. Never run `down -v`. For a
downgrade, start the original reviewed image digests and config against a
verified compatible restoration on separate data volumes or storage. Leave the
migrated volumes intact, validate the restored stack, and reconcile intervening
writes before reopening ingress. Do not start old images against the migrated database.
