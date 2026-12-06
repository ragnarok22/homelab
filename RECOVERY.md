# Business recovery

This is a recovery reference, not authorization to deploy. The live Business stacks were created by separate reviewed projects or deliberately scoped commands. The aggregate Compose file models their dependencies and private origins; it cannot adopt the existing containers in place. Never run `up` against existing production to reconcile Compose labels. Use an isolated guest, or approve a separate runtime-adoption window with a fresh backup and before/after mount check.

## Ingress and secrets

Home is the only Nginx Proxy Manager and Cloudflare tunnel deployment. Keep client DNS, the frontend certificate and the tunnel unchanged. The Business origins use TCP 5443 (Excalidraw), 5444 (DocuSeal), 5445 (Invoice Ninja) and 5446 (n8n). By default the recovery model binds loopback. Set `BUSINESS_ORIGIN_BIND` in private Compose interpolation settings only after preparing the dedicated CA, origin leaf, source allowlist and the NPM client identity. Never copy the frontend wildcard key, Cloudflare credentials or private CA keys through Git. Use separate origin trust and client credentials for each backend; confirm SAN, SHA-256 certificate identity and expiry. Reject both missing certificates and a trusted client coming from a disallowed source.

Excalidraw has a checked-in Nginx template. For other origins use the [template guidance](./ORIGINS.md) with files rendered and stored privately. The edge origin joins both the external proxy network and the workload's private network; application and database containers do not join the proxy network or publish ports. Invoice Ninja runs PHP-FPM only with mail set to `log`; do not switch to the stock supervisor until pending queue outcomes are reconciled. n8n mounts the recovered settings/key file and is deliberately isolated from external integrations; disable copied publication state before starting the editor.

## Restore and acceptance

| Workload | Restore together | Validate |
| --- | --- | --- |
| Excalidraw | Pinned image, origin configuration and trust | Same frontend hostname; browser-local drawings are not server data |
| DocuSeal | PostgreSQL 18 logical archive, `/data/docuseal`, original encryption material, private app/DB configuration | SQL counts, attachment checksums, decrypted configuration, login and a complete test signature in isolation |
| Invoice Ninja | MySQL 9 logical archive, `public` and `storage`, `APP_KEY`, PHP/Nginx and private app/DB settings | Login, historical invoice, client portal, attachments, logo and a generated test PDF; queue reservation metadata intact |
| n8n | Only database `n8n` from PostgreSQL 17, `/home/node/.n8n`, original local key and publication metadata | Workflow and execution counts, offline credential decryption without logging values, UI login and an isolated local webhook fixture |

Mount and verify the actual filesystem backing each application volume or bind. A Docker `local` bind-backed volume may leave an empty `_data` when stopped. Reject missing keys or attachments before publishing an archive. Use new volumes, restore logical database dumps before app startup, and preserve file links, ownership and app image versions. For n8n create a dedicated login/database owner without admin privileges; the PostgreSQL bootstrap identity is separate. For Invoice Ninja preserve the known storage links and install the image-matching PHP config. All runtime paths and env file overrides are service-specific; keep configs and `.env` material private.

## Backup and alerting acceptance

Business runs independent application-scoped systemd timers on the management host. Verify the effective unit and which database container/role, durable file paths and config it captures. Keep a source-to-snapshot manifest, restore/read back from both encrypted repositories, and verify actual timer activation plus journal result and next calendar trigger. Do not count a manual service start as timer acceptance. Separate the off-host repository from a same-node copy; neither online copy is equivalent to offline protection. Keep repository credentials, mount identity/capacity guards and configured notification URLs out of Git. Operator-controlled retention must preserve the latest verified recovery point and the cutover snapshot throughout observation; never schedule prune just because retention is documented. Backup verification and alert delivery are separate checks. A healthy ntfy endpoint and successful storage check do not demonstrate that an alert reached a subscriber.

The older local backup script is suitable only for its original container layout or an approved migration export. It is **not** the scheduler for these Business deployments. Do not run both jobs against a workload and do not substitute the legacy plain archive for Restic.

## Rollback and observation hold

Choose a single writer. Before opening the gate, verify no Home worker or trigger can run even after a Docker restart. Clients without a gate credential must be denied. On opening, require at least four fresh HTTPS `200` responses that carry a distinct new origin-generation marker, and correlate with the Home NPM upstream log. One immediate response from an old nginx generation is not success or conclusive failure; set a bounded readiness deadline.

Before any new writes or effects: stop destination app and workers, stop its backup timer, restore only its NPM vhost, start the source database where dedicated and wait for readiness, then resume source web service and verify. Do not re-enable paused mail or external workflows as a side effect of rollback. After writes, freeze and preserve both states and reconcile records, queues and external effects before traffic rollback. Preserve the shared Home PostgreSQL server and other databases at all times.

Retain source containers, data and backups for at least seven days after the no-restart fence is verified. Safely identify names, volume attachments, shared databases, rehearsal storage, orphaned volume references and cross-service dependencies in a private inventory. Never run broad prune. Space accounting is not permission to remove anything. Recheck a fresh backup/restore, service acceptance and explicit deletion approval after the observation period.
