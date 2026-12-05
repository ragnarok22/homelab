# Migrating the existing homelab

This is a planned migration, not an automatic deployment. Keep the old host intact until the new services and backups are verified. Never use docker compose down -v or docker volume prune during migration.

## 1. Inventory and backup

Before updating the old checkout, record the running containers, Compose project labels, image versions, actual named volumes, bind mounts, database versions and proxy routes. For example:

```sh
docker compose ls
docker ps --format '{{.Names}} {{.Image}}'
docker inspect --format '{{index .Config.Labels "com.docker.compose.project"}}' invoice-ninja-app
docker inspect --format '{{json .Mounts}}' invoice-ninja-app
docker inspect --format '{{json .Mounts}}' invoice-ninja-db
docker inspect --format '{{json .Mounts}}' n8n
docker inspect --format '{{json .Mounts}}' docuseal
docker inspect --format '{{json .Mounts}}' docuseal-postgres
docker volume ls
```

Run and verify the existing backup and take a Proxmox backup. Store service .env files, including Invoice Ninja APP_KEY, n8n encryption key (if explicitly set), database credentials and DocuSeal secrets, separately and securely. Also preserve the n8n data volume: n8n may store its generated encryption key there. Do not generate replacement keys for an existing installation.

Record the source PostgreSQL server version(s) and use compatible logical dump/restore tools. The n8n definition now provides a dedicated PostgreSQL 17 database; select a compatible version before migrating from a newer server. Check that target disk capacity and permissions are sufficient, especially across privileged/unprivileged LXC boundaries.

## 2. Prepare Business

Clone the repository in the Business guest, create its homelab network, configure independent Cloudflared credentials, and copy the original Business service .env files and required bind-mounted configuration privately. Leave Business application containers stopped until restore. Check the effective Compose project name and destination volumes:

```sh
docker compose -f compose.business.yaml config --quiet
docker compose -f compose.business.yaml config --volumes
```

Both roots default to project name homelab on separate engines. If a source service was deployed standalone, its old volume prefix may differ. Identify volumes by the actual container mount, not guessed names. Create the destination containers/volumes without starting the applications (`docker compose -f compose.business.yaml create`) and verify their mounts. Map each old application volume to the corresponding new volume.

## 3. Move application data

During the cutover window stop the source Invoice Ninja application/proxy, n8n, and DocuSeal application to quiesce writes. Keep their databases running for final logical dumps. Do not remove or restart the old databases until the final exports have been verified.

- Invoice Ninja: export MySQL database ninja, and copy both public and storage application volumes. Preserve APP_KEY and database credentials.
- n8n: export database n8n from its actual existing PostgreSQL server (the old repository assumed a container called postgres, but the server may be external). Copy the data volume and preserve the encryption key.
- DocuSeal: export its PostgreSQL database with its actual configured database/user and copy its application data volume.
- Excalidraw: existing Compose is stateless; browser-local drawings remain on the client.

Use the matching database tools (mysqldump/mysql and pg_dump/psql or pg_restore), check successful exit status, and copy exports over an authenticated private connection. For application volumes, use a read-only source mount and archive/restore with ownership preserved, then verify expected permissions inside the new LXC. Use the actual volume names identified above. Do not copy a live database data directory or raw disk files across different PostgreSQL versions.

Start only the destination databases:

```sh
docker compose -f compose.business.yaml up -d invoice-ninja-db n8n-postgres docuseal-postgres
```

Restore each database into the corresponding target before starting its application. Verify restore success and required ownership, extensions and credentials. Use compatible source/target versions; do not rely on latest tags for a migration. Temporarily pin source application versions if necessary.

Start the application services only after restores and application volume checks:

```sh
docker compose -f compose.business.yaml up -d invoice-ninja-nginx invoice-ninja-app n8n docuseal excalidraw nginx-manager diun
```

Configure Business proxy routes and its own Cloudflare tunnel, then start Cloudflared. Test authentication, old invoices/PDFs/attachments, decrypted n8n credentials and workflows, DocuSeal documents and signing, and reverse proxy access. Do not run duplicate active workflows or schedulers on both hosts.

## 4. Cut over Home

Use the same repository directory and old project name on Home. If it differs from homelab, pass the original name with -p to all Home commands or set COMPOSE_PROJECT_NAME locally. Do not change existing paths or move media data. Stop migrated services and retired Postiz/pgAdmin individually using their original deployment before switching roots; archive their state if needed. Verify the exact container names first. Do not use --remove-orphans until you have reviewed all affected containers, and do not delete volumes.

Update the checkout, validate compose.home.yaml, then start Home using its root. Verify media, photos, Nextcloud, proxy, alerts and backups. Update DNS/tunnel routes for the migrated Business apps; do not accidentally route them to both hosts.

## 5. Hermes and backups

Install Hermes Agent natively in its VM and use compose.hermes.yaml for the UI only. Follow the README loopback configuration and use SSH or a configured authenticated proxy. Schedule Proxmox backups of both Docker guests and the Hermes VM.

Replace the old backup cron entry with backup-home.sh or backup-business.sh as appropriate. Set Business alert endpoints and DISK_CHECK_PATHS, choose adequate backup storage, and configure independent offsite copies. Execute both scope scripts and check .complete markers, database dumps, app archives and notification delivery. Do a test restore.

## Rollback

If validation fails, stop the new Business application containers before returning DNS/proxy routes to Home and restarting old applications. Keep the old checkout, data and database volumes until the migration and restore testing are complete. Do not roll back blindly after accepting new writes: reconcile new data first.
