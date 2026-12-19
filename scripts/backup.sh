#!/bin/bash
# Shared backup implementation for Home and Business deployments.
# Output: BACKUP_ROOT/YYYY-MM-DD_HHMMSS/
# Keep database dumps and application state; database volumes are restored logically.

set -euo pipefail
umask 077

case "${1:-}" in
  home)
    SERVICES="cloudflared nginx-manager dash scrutiny ntfy uptime-kuma diun homarr immich jellyfin jellyseerr qbittorrents prowlarr radarr sonarr suwayomi watchtower duplicati"
    # Keep existing opt-in backups working for previously installed services.
    if [ -n "${NEXTCLOUD_POSTGRES_CONTAINER:-}" ]; then
      SERVICES+=" nextcloud"
    fi
    if [ -n "${HOME_BACKUP_EXTRA_SERVICES:-}" ]; then
      read -r -a extra_services <<< "$HOME_BACKUP_EXTRA_SERVICES"
      for service in "${extra_services[@]}"; do
        if [[ ! "$service" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]*$ ]]; then
          echo "Invalid HOME_BACKUP_EXTRA_SERVICES entry" >&2
          exit 2
        fi
        case " $SERVICES " in
          *" $service "*) ;;
          *) SERVICES+=" $service" ;;
        esac
      done
    fi
    ;;
  business)
    SERVICES="diun excalidraw docuseal invoice-ninja n8n"
    ;;
  *)
    echo "Usage: $0 {home|business} (or use backup-home.sh / backup-business.sh)" >&2
    exit 2
    ;;
esac

if [[ "${BACKUP_ROOT:-}" != /* || "$BACKUP_ROOT" == / ]]; then
  echo "Set BACKUP_ROOT to an absolute path on private backup storage" >&2
  exit 2
fi
BACKUP_STAGING_ROOT="${BACKUP_STAGING_ROOT:-$BACKUP_ROOT/.staging}"
HOMELAB_DIR="${HOMELAB_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
# Retention is opt-in, and runs only after a new backup has been published.
PRUNE_BACKUPS="${PRUNE_BACKUPS:-0}"
KEEP_DAYS="${KEEP_DAYS:-7}"
IMMICH_POSTGRES_CONTAINER="${IMMICH_POSTGRES_CONTAINER:-immich_postgres}"
N8N_POSTGRES_CONTAINER="${N8N_POSTGRES_CONTAINER:-n8n-postgres}"
DOCUSEAL_POSTGRES_CONTAINER="${DOCUSEAL_POSTGRES_CONTAINER:-docuseal-postgres}"
BRAINBRO_POSTGRES_CONTAINER="${BRAINBRO_POSTGRES_CONTAINER:-brainbro-postgres}"
BRAINBRO_CONTAINER="${BRAINBRO_CONTAINER:-brainbro}"
# Opt in after deployment so existing Business backup jobs keep working during rollout.
BRAINBRO_BACKUP_ENABLED="${BRAINBRO_BACKUP_ENABLED:-0}"
INVOICE_DB_CONTAINER="${INVOICE_DB_CONTAINER:-invoice-ninja-db}"
N8N_CONTAINER="${N8N_CONTAINER:-n8n}"
DOCUSEAL_CONTAINER="${DOCUSEAL_CONTAINER:-docuseal}"
INVOICE_APP_CONTAINER="${INVOICE_APP_CONTAINER:-invoice-ninja-app}"
LOCK_FILE="${BACKUP_LOCK_FILE:-/var/lock/homelab-backup.lock}"
COMMAND_TIMEOUT_SECONDS="${BACKUP_COMMAND_TIMEOUT_SECONDS:-1800}"
ARCHIVE_TIMEOUT_SECONDS="${BACKUP_ARCHIVE_TIMEOUT_SECONDS:-1800}"
MAX_SECONDS="${BACKUP_MAX_SECONDS:-5400}"
KILL_AFTER_SECONDS="${BACKUP_KILL_AFTER_SECONDS:-60}"
PG_DUMP_LOCK_TIMEOUT="${PG_DUMP_LOCK_TIMEOUT:-5min}"
ALERTS_ENV="${ALERTS_ENV:-${HOMELAB_DIR}/scripts/alerts.env}"

DATE=$(date '+%Y-%m-%d_%H%M%S')
DEST="${BACKUP_STAGING_ROOT}/${DATE}"
FINAL_DEST="${BACKUP_ROOT}/${DATE}"
ERRORS=0

log() { echo "$(date '+%Y-%m-%d %H:%M:%S') [backup] $*"; }

TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"

if [ -n "$TIMEOUT_BIN" ] && [ -z "${BACKUP_GLOBAL_TIMEOUT_ACTIVE:-}" ]; then
  export BACKUP_GLOBAL_TIMEOUT_ACTIVE=1
  exec "$TIMEOUT_BIN" --preserve-status --kill-after="${KILL_AFTER_SECONDS}s" "${MAX_SECONDS}s" "$0" "$@"
fi

if [ -f "$ALERTS_ENV" ]; then
  # shellcheck disable=SC1090
  . "$ALERTS_ENV"
fi

lock_dir="$(dirname "$LOCK_FILE")"
mkdir -p "$lock_dir" 2>/dev/null || true
exec 9>"$LOCK_FILE"
if command -v flock >/dev/null 2>&1; then
  if ! flock -n 9; then
    log "ERROR: another backup is already running; refusing to start"
    exit 1
  fi
else
  log "WARNING: flock not found; backup concurrency lock is disabled"
fi

run_limited() {
  local seconds="$1"
  shift

  local cmd=()
  if command -v ionice >/dev/null 2>&1; then
    cmd+=(ionice -c2 -n7)
  fi
  if command -v nice >/dev/null 2>&1; then
    cmd+=(nice -n 19)
  fi
  cmd+=("$@")

  if [ -n "$TIMEOUT_BIN" ]; then
    "$TIMEOUT_BIN" --kill-after="${KILL_AFTER_SECONDS}s" "${seconds}s" "${cmd[@]}"
  else
    log "WARNING: timeout command not found; running without per-command timeout: $*"
    "${cmd[@]}"
  fi
}

cleanup_staging() {
  [ -n "${DEST:-}" ] || return 0
  [ -d "$DEST" ] || return 0
  find "$DEST" -type f -name "*.tmp" -delete 2>/dev/null || true
  rm -rf "$DEST"
}

notify_ntfy() {
  local title="$1" priority="$2" tags="$3" message="$4"

  if [ -z "${NTFY_URL:-}" ] || [ -z "${NTFY_TOPIC:-}" ]; then
    return 0
  fi
  if ! command -v curl >/dev/null 2>&1; then
    log "WARNING: curl not found; cannot send ntfy notification"
    return 0
  fi

  local endpoint="${NTFY_URL%/}/${NTFY_TOPIC}"
  local curl_args=(-fsS -m "${NTFY_TIMEOUT:-10}" -H "Title: ${title}" -H "Priority: ${priority}" -H "Tags: ${tags}")
  if [ -n "${NTFY_TOKEN:-}" ]; then
    curl_args+=(-H "Authorization: Bearer ${NTFY_TOKEN}")
  fi

  if ! curl "${curl_args[@]}" --data-binary "$message" "$endpoint" >/dev/null 2>&1; then
    log "WARNING: failed to send ntfy notification"
  fi
}

push_kuma() {
  local status="$1" msg="$2"

  if [ -z "${KUMA_BACKUP_PUSH_URL:-}" ] || ! command -v curl >/dev/null 2>&1; then
    return 0
  fi

  curl -fsS -m "${KUMA_TIMEOUT:-10}" "${KUMA_BACKUP_PUSH_URL}?status=${status}&msg=${msg}&ping=" >/dev/null 2>&1 || \
    log "WARNING: failed to push backup status to Uptime Kuma"
}

finish() {
  local exit_code=$?

  if [ "$exit_code" -ne 0 ]; then
    cleanup_staging
    push_kuma down backup-failed
    notify_ntfy "Backup failed" "urgent" "warning" "Homelab backup failed on $(hostname). Destination: ${FINAL_DEST}. Errors recorded: ${ERRORS}."
    exit "$exit_code"
  fi

  if [ -e "$FINAL_DEST" ]; then
    log "ERROR: final destination already exists: ${FINAL_DEST}"
    cleanup_staging
    push_kuma down backup-failed
    notify_ntfy "Backup failed" "urgent" "warning" "Homelab backup failed on $(hostname). Destination already exists: ${FINAL_DEST}."
    exit 1
  fi

  touch "${DEST}/.complete"
  if ! mv "$DEST" "$FINAL_DEST"; then
    log "ERROR: failed to publish backup"
    push_kuma down backup-failed
    notify_ntfy "Backup failed" "urgent" "warning" "Could not publish backup on $(hostname)."
    exit 1
  fi

  if [ "$PRUNE_BACKUPS" = 1 ]; then
    log "Pruning completed backups older than ${KEEP_DAYS} days"
    if ! run_limited 300 find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name "????-??-??_*" -mtime "+${KEEP_DAYS}" -exec test -f '{}/.complete' \; -exec rm -rf {} +; then
      log "WARNING: backup retention failed"
      push_kuma down retention-failed
      notify_ntfy "Backup retention failed" "urgent" "warning" "Backup created, retention failed on $(hostname)."
      exit 1
    fi
  fi

  push_kuma up backup-ok
  if [ "${NTFY_NOTIFY_SUCCESS:-false}" = "true" ]; then
    notify_ntfy "Backup complete" "default" "white_check_mark" "Homelab backup completed on $(hostname). Destination: ${FINAL_DEST}."
  fi
  exit 0
}

trap finish EXIT

mkdir -p "$BACKUP_ROOT" "$BACKUP_STAGING_ROOT"
mkdir -p "$DEST"
log "=== Starting backup: ${FINAL_DEST} ==="

# --- PostgreSQL dumps ---
dump_pg() {
  local container="$1" db="$2"
  local archive_label="${3:-$db}"
  local outfile="${DEST}/databases/${container}__${archive_label}.sql.gz"
  local tmp="${outfile}.tmp"
  # Never let another database dump replace an archive from this backup.
  if [[ -e "$outfile" || -L "$outfile" || -e "$tmp" || -L "$tmp" ]]; then
    log "ERROR: duplicate PostgreSQL archive destination: ${outfile##*/}"
    return 1
  fi
  log "Dumping postgres: ${container}/${db:-configured POSTGRES_DB}"
  if run_limited "$COMMAND_TIMEOUT_SECONDS" docker exec "$container" sh -c '
      database=${2:-${POSTGRES_DB:?POSTGRES_DB must be set}}
      exec pg_dump --lock-wait-timeout="$1" -U "$POSTGRES_USER" --dbname="$database"
    ' sh "$PG_DUMP_LOCK_TIMEOUT" "$db" | run_limited "$COMMAND_TIMEOUT_SECONDS" gzip -1 > "$tmp" && [ -s "$tmp" ]; then
    mv "$tmp" "$outfile"
  else
    rm -f "$tmp"
    log "ERROR: pg_dump failed for ${container}/${db:-configured POSTGRES_DB}"
    ERRORS=$((ERRORS + 1))
  fi
}

mkdir -p "${DEST}/databases"
if [ "$1" = home ]; then
  # Select the database in the container without changing the archive name.
  dump_pg "$IMMICH_POSTGRES_CONTAINER" "" "immich"
  if [ -n "${HOME_EXTRA_POSTGRES_CONTAINER:-}" ]; then
    extra_db="${HOME_EXTRA_POSTGRES_DATABASE:?Set HOME_EXTRA_POSTGRES_DATABASE}"
    extra_label="${HOME_EXTRA_POSTGRES_LABEL:-$extra_db}"
    if [[ ! "$extra_label" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]]; then
      log "ERROR: invalid HOME_EXTRA_POSTGRES_LABEL"
      exit 2
    fi
    dump_pg "$HOME_EXTRA_POSTGRES_CONTAINER" "$extra_db" "$extra_label"
  fi
  if [ -n "${NEXTCLOUD_POSTGRES_CONTAINER:-}" ]; then
    dump_pg "$NEXTCLOUD_POSTGRES_CONTAINER" "${NEXTCLOUD_DATABASE:-nextcloud}" "nextcloud"
  fi
else
  dump_pg "$N8N_POSTGRES_CONTAINER" "${N8N_DATABASE:-n8n}" "n8n"
  dump_pg "$DOCUSEAL_POSTGRES_CONTAINER" "" "docuseal"
  if [ "$BRAINBRO_BACKUP_ENABLED" = 1 ]; then
    dump_pg "$BRAINBRO_POSTGRES_CONTAINER" "" "brainbro"
  fi

# --- MySQL dump (Invoice Ninja) ---
log "Dumping mysql: ${INVOICE_DB_CONTAINER}/configured MYSQL_DATABASE"
tmp="${DEST}/databases/${INVOICE_DB_CONTAINER}__ninja.sql.gz.tmp"
if run_limited "$COMMAND_TIMEOUT_SECONDS" docker exec "$INVOICE_DB_CONTAINER" sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --single-transaction --set-gtid-purged=OFF -- "${MYSQL_DATABASE:?MYSQL_DATABASE must be set}"' | run_limited "$COMMAND_TIMEOUT_SECONDS" gzip -1 > "$tmp" && [ -s "$tmp" ]; then
  mv "$tmp" "${DEST}/databases/${INVOICE_DB_CONTAINER}__ninja.sql.gz"
else
  rm -f "$tmp"
  log "ERROR: mysqldump failed for $INVOICE_DB_CONTAINER"
  ERRORS=$((ERRORS + 1))
fi

fi

# --- Service config/data dirs ---
archive_config() {
  local output="$1" directory="$2" member="$3" attempt rc
  for attempt in 1 2 3; do
    if run_limited "$ARCHIVE_TIMEOUT_SECONDS" tar czf "$output" -C "$directory" "$member" 2>/dev/null; then
      return 0
    else
      rc=$?
    fi
    # GNU tar status 1 can indicate a live file changed while it was read.
    # Never publish the partial attempt, and do not retry hard I/O errors or timeouts.
    if [ "$rc" -ne 1 ] || [ "$attempt" -eq 3 ]; then
      return "$rc"
    fi
    log "WARNING: archive changed during read; retrying ${member}"
    sleep 1
  done
}

mkdir -p "${DEST}/configs"
for svc in $SERVICES; do
  svc_dir="${HOMELAB_DIR}/${svc}"
  [ -d "$svc_dir" ] || continue
  subdirs=(config data appdata letsencrypt)
  if [ "$svc" = invoice-ninja ]; then
    subdirs+=(nginx php)
  fi
  for subdir in "${subdirs[@]}"; do
    [ -d "${svc_dir}/${subdir}" ] || continue
    log "Archiving ${svc}/${subdir}"
    tmp="${DEST}/configs/${svc}_${subdir}.tar.gz.tmp"
    if archive_config "$tmp" "$svc_dir" "$subdir"; then
      mv "$tmp" "${DEST}/configs/${svc}_${subdir}.tar.gz"
    else
      rm -f "$tmp"
      log "ERROR: Failed to archive ${svc}/${subdir}"
      ERRORS=$((ERRORS + 1))
    fi
  done
done

# --- Named application volumes (discover the actual name, not the Compose prefix) ---
mkdir -p "${DEST}/volumes"
archive_volume() {
  local container="$1" target="$2" label="$3" vol tmp
  if ! vol=$(run_limited "$COMMAND_TIMEOUT_SECONDS" docker inspect --format '{{range .Mounts}}{{if and (eq .Type "volume") (eq .Destination "'"$target"'")}}{{.Name}}{{end}}{{end}}' "$container") || [ -z "$vol" ]; then
    log "ERROR: Cannot locate volume for ${container}:${target}"
    ERRORS=$((ERRORS + 1))
    return
  fi
  log "Archiving volume: ${vol} (${label})"
  tmp="${DEST}/volumes/${label}.tar.gz.tmp"
  if run_limited "$ARCHIVE_TIMEOUT_SECONDS" docker run --rm \
    -v "${vol}:/data:ro" \
    -v "${DEST}/volumes:/backup" \
    alpine:3.20 tar czf "/backup/${label}.tar.gz.tmp" -C /data . 2>/dev/null && [ -s "$tmp" ]; then
    mv "$tmp" "${DEST}/volumes/${label}.tar.gz"
  else
    rm -f "$tmp"
    log "ERROR: Failed to archive volume ${vol}"
    ERRORS=$((ERRORS + 1))
  fi
}

if [ "$1" = business ]; then
  archive_volume "$N8N_CONTAINER" /home/node/.n8n n8n_data
  archive_volume "$INVOICE_APP_CONTAINER" /var/www/html/public invoice_ninja_public
  archive_volume "$INVOICE_APP_CONTAINER" /var/www/html/storage invoice_ninja_storage
  archive_volume "$DOCUSEAL_CONTAINER" /data/docuseal docuseal_data
  if [ "$BRAINBRO_BACKUP_ENABLED" = 1 ]; then
    archive_volume "$BRAINBRO_CONTAINER" /data/storage brainbro_storage
  fi
fi

if [ "$ERRORS" -gt 0 ]; then
  log "=== Backup finished with ${ERRORS} error(s) ==="
  exit 1
fi

# Hash the complete artifact set before the EXIT trap publishes it.
if ! run_limited "$ARCHIVE_TIMEOUT_SECONDS" bash -o pipefail -c '
  cd "$1" && LC_ALL=C find databases configs volumes -type f -print0 |
    LC_ALL=C sort -z | xargs -0 -r sha256sum > SHA256SUMS && sha256sum --check --status SHA256SUMS
' bash "$DEST"; then
  log "ERROR: failed to generate or verify backup checksums"
  exit 1
fi
log "=== Backup complete ==="
