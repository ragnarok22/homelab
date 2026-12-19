#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_SCRIPT="${SCRIPT_DIR}/backup-home.sh"

if ! command -v timeout >/dev/null 2>&1 && ! command -v gtimeout >/dev/null 2>&1; then
  echo "backup timeout tests require timeout or gtimeout" >&2
  exit 1
fi

tmp_dir="$(mktemp -d)"
cleanup() {
  rm -rf "$tmp_dir"
}
trap cleanup EXIT

mkdir -p "${tmp_dir}/bin" "${tmp_dir}/homelab"

cat > "${tmp_dir}/bin/flock" <<'STUB'
#!/bin/bash
if [ "${1:-}" = "-n" ]; then
  exit "${FLOCK_STATUS:-0}"
fi
exec "$@"
STUB
chmod +x "${tmp_dir}/bin/flock"

cat > "${tmp_dir}/bin/pg_dump" <<'STUB'
#!/bin/bash
set -eu
database="${@: -1}"
printf "SELECT '%s';\n" "${database#--dbname=}"
STUB
chmod +x "${tmp_dir}/bin/pg_dump"

cat > "${tmp_dir}/bin/docker" <<'STUB'
#!/bin/bash
printf '%s\n' "$*" >> "${DOCKER_CALLS_FILE}"

case "$*" in
  "exec immich_postgres "*)
    if [ "${IMMICH_HANG:-1}" = 1 ]; then sleep 10; fi
    export POSTGRES_USER=fixture POSTGRES_DB="${IMMICH_FIXTURE_DB:-immich}"
    shift 2
    exec "$@"
    ;;
  "exec n8n-postgres "*|"exec postgres "*)
    export POSTGRES_USER=fixture POSTGRES_DB=postgres
    shift 2
    exec "$@"
    ;;
  "exec docuseal-postgres "*)
    export POSTGRES_USER=fixture POSTGRES_DB="${DOCUSEAL_FIXTURE_DB:-docuseal}"
    shift 2
    exec "$@"
    ;;
  "exec brainbro-postgres "*)
    if [ "${BRAINBRO_DUMP_FAIL:-0}" = 1 ]; then exit 1; fi
    export POSTGRES_USER=fixture POSTGRES_DB=brain
    shift 2
    exec "$@"
    ;;
  "exec invoice-ninja-db "*)
    printf '%s\n' 'create table ok(id int);'
    exit 0
    ;;
  "inspect --format "*)
    printf '%s\n' mock-volume
    exit 0
    ;;
  "run --rm "*)
    backup_dir=""
    archive=""
    for arg in "$@"; do
      case "$arg" in
        *:/backup) backup_dir="${arg%:/backup}" ;;
        /backup/*.tar.gz.tmp) archive="${arg#/backup/}" ;;
      esac
    done
    [ -n "$backup_dir" ] && [ -n "$archive" ]
    tar czf "$backup_dir/$archive" --files-from /dev/null
    exit 0
    ;;
esac

exit 0
STUB
chmod +x "${tmp_dir}/bin/docker"

export PATH="${tmp_dir}/bin:${PATH}"
export DOCKER_CALLS_FILE="${tmp_dir}/docker.calls"

set +e
BACKUP_ROOT="${tmp_dir}/backups" \
BACKUP_STAGING_ROOT="${tmp_dir}/staging" \
BACKUP_LOCK_FILE="${tmp_dir}/backup.lock" \
BACKUP_COMMAND_TIMEOUT_SECONDS=1 \
BACKUP_ARCHIVE_TIMEOUT_SECONDS=1 \
BACKUP_MAX_SECONDS=30 \
BACKUP_KILL_AFTER_SECONDS=1 \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"$BACKUP_SCRIPT" > "${tmp_dir}/output" 2>&1
status=$?
set -e

if [ "$status" -eq 0 ]; then
  echo "expected backup to fail when immich pg_dump hangs"
  cat "${tmp_dir}/output"
  exit 1
fi

if ! grep -Fq "ERROR: pg_dump failed for immich_postgres/configured POSTGRES_DB" "${tmp_dir}/output"; then
  echo "expected hung pg_dump to be reported as a failed dump"
  cat "${tmp_dir}/output"
  exit 1
fi

if find "${tmp_dir}/backups" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | grep -q .; then
  echo "expected failed backup to avoid publishing a final backup directory"
  find "${tmp_dir}/backups" -mindepth 1 -maxdepth 2 -print
  exit 1
fi

if find "${tmp_dir}/staging" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | grep -q .; then
  echo "expected failed backup staging directory to be cleaned up"
  find "${tmp_dir}/staging" -mindepth 1 -maxdepth 2 -print
  exit 1
fi

set +e
FLOCK_STATUS=1 \
BACKUP_ROOT="${tmp_dir}/lock-backups" \
BACKUP_STAGING_ROOT="${tmp_dir}/lock-staging" \
BACKUP_LOCK_FILE="${tmp_dir}/backup.lock" \
BACKUP_MAX_SECONDS=30 \
BACKUP_KILL_AFTER_SECONDS=1 \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"$BACKUP_SCRIPT" > "${tmp_dir}/lock-output" 2>&1
lock_status=$?
set -e

if [ "$lock_status" -eq 0 ]; then
  echo "expected backup to fail when lock is already held"
  cat "${tmp_dir}/lock-output"
  exit 1
fi

if ! grep -q "another backup is already running" "${tmp_dir}/lock-output"; then
  echo "expected lock failure to be reported"
  cat "${tmp_dir}/lock-output"
  exit 1
fi

mkdir -p "${tmp_dir}/homelab/"{pgadmin,n8n,docuseal,invoice-ninja,excalidraw,postiz,nextcloud}/config
mkdir -p "${tmp_dir}/homelab/nginx-manager/data"
export ARCHIVE_ATTEMPT_MARKER="${tmp_dir}/archive-attempt"
export ACTUAL_TAR="$(command -v tar)"
cat > "${tmp_dir}/bin/tar" <<'STUB'
#!/bin/bash
if [[ "$*" == *nginx-manager_data.tar.gz.tmp* && ! -e "$ARCHIVE_ATTEMPT_MARKER" ]]; then
  touch "$ARCHIVE_ATTEMPT_MARKER"
  exit 1
fi
exec "$ACTUAL_TAR" "$@"
STUB
chmod +x "${tmp_dir}/bin/tar"
: > "$DOCKER_CALLS_FILE"
HOME_EXTRA_POSTGRES_CONTAINER=postgres \
HOME_EXTRA_POSTGRES_DATABASE=family_cloud \
HOME_EXTRA_POSTGRES_LABEL=documents \
HOME_BACKUP_EXTRA_SERVICES=pgadmin \
IMMICH_HANG=0 \
IMMICH_FIXTURE_DB=family_photos \
BACKUP_ROOT="${tmp_dir}/custom-home-backups" \
BACKUP_STAGING_ROOT="${tmp_dir}/custom-home-staging" \
BACKUP_LOCK_FILE="${tmp_dir}/custom-home.lock" \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"$BACKUP_SCRIPT" > "${tmp_dir}/custom-home-output" 2>&1 || {
  cat "${tmp_dir}/custom-home-output"
  exit 1
}
custom_home_marker="$(find "${tmp_dir}/custom-home-backups" -name .complete -type f)"
test -n "$custom_home_marker"
custom_home_dump="${custom_home_marker%/*}/databases/immich_postgres__immich.sql.gz"
if ! actual_sql="$(gzip -dc "$custom_home_dump")" || [ "$actual_sql" != "SELECT 'family_photos';" ]; then
  printf 'expected custom Immich database family_photos in published dump, got: %s\n' "${actual_sql:-<missing>}"
  exit 1
fi
custom_home_dir="${custom_home_marker%/*}"
if ! extra_sql="$(gzip -dc "$custom_home_dir/databases/postgres__documents.sql.gz")" || [ "$extra_sql" != "SELECT 'family_cloud';" ]; then
  echo "expected only the explicitly configured additional database in the shared PostgreSQL dump"
  exit 1
fi
test "$(grep -c '^exec postgres ' "$DOCKER_CALLS_FILE")" = 1
test -f "$custom_home_dir/configs/pgadmin_config.tar.gz"
test -f "$custom_home_dir/configs/nginx-manager_data.tar.gz"
for migrated in n8n docuseal invoice-ninja excalidraw postiz nextcloud; do
  test ! -e "$custom_home_dir/configs/${migrated}_config.tar.gz"
done

if grep -Eq '^exec (n8n-postgres|docuseal-postgres|invoice-ninja-db) ' "$DOCKER_CALLS_FILE"; then
  echo "home backup must not access business databases"
  exit 1
fi

: > "$DOCKER_CALLS_FILE"
NEXTCLOUD_POSTGRES_CONTAINER=postgres \
NEXTCLOUD_DATABASE=legacy_cloud \
IMMICH_HANG=0 \
BACKUP_ROOT="${tmp_dir}/legacy-home-backups" \
BACKUP_LOCK_FILE="${tmp_dir}/legacy-home.lock" \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"$BACKUP_SCRIPT" > "${tmp_dir}/legacy-home-output" 2>&1 || {
  cat "${tmp_dir}/legacy-home-output"
  exit 1
}
legacy_marker="$(find "${tmp_dir}/legacy-home-backups" -name .complete -type f)"
legacy_dir="${legacy_marker%/*}"
test -n "$legacy_marker"
test "$(gzip -dc "$legacy_dir/databases/postgres__nextcloud.sql.gz")" = "SELECT 'legacy_cloud';"
test -f "$legacy_dir/configs/nextcloud_config.tar.gz"

assert_duplicate_dump_rejected() {
  local name="$1" archive="$2"
  shift 2
  local root="${tmp_dir}/${name}-backups" staging="${tmp_dir}/${name}-staging"
  local previous="$root/2000-01-01_000000"
  mkdir -p "$previous"
  touch "$previous/.complete"
  touch -t 200001010000 "$previous"
  if env "$@" IMMICH_HANG=0 \
    BACKUP_ROOT="$root" BACKUP_STAGING_ROOT="$staging" \
    BACKUP_LOCK_FILE="${tmp_dir}/${name}.lock" \
    HOMELAB_DIR="${tmp_dir}/homelab" ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
    PRUNE_BACKUPS=1 "$BACKUP_SCRIPT" > "${tmp_dir}/${name}-output" 2>&1; then
    echo "expected duplicate dump destination $archive to fail"
    cat "${tmp_dir}/${name}-output"
    exit 1
  fi
  grep -Fq "ERROR: duplicate PostgreSQL archive destination: $archive" "${tmp_dir}/${name}-output"
  test -f "$previous/.complete"
  test "$(find "$root" -name .complete -type f)" = "$previous/.complete"
  test -z "$(find "$staging" -mindepth 1 -print -quit)"
  test -z "$(find "$root" -mindepth 1 -maxdepth 1 -type d ! -name 2000-01-01_000000 -print -quit)"
}

assert_duplicate_dump_rejected immich-collision immich_postgres__immich.sql.gz \
  HOME_EXTRA_POSTGRES_CONTAINER=immich_postgres \
  HOME_EXTRA_POSTGRES_DATABASE=documents HOME_EXTRA_POSTGRES_LABEL=immich

assert_duplicate_dump_rejected legacy-collision postgres__nextcloud.sql.gz \
  HOME_EXTRA_POSTGRES_CONTAINER=postgres \
  HOME_EXTRA_POSTGRES_DATABASE=documents HOME_EXTRA_POSTGRES_LABEL=nextcloud \
  NEXTCLOUD_POSTGRES_CONTAINER=postgres NEXTCLOUD_DATABASE=legacy_cloud

: > "$DOCKER_CALLS_FILE"
HOME_EXTRA_POSTGRES_CONTAINER=immich_postgres \
HOME_EXTRA_POSTGRES_DATABASE=documents \
IMMICH_HANG=0 IMMICH_FIXTURE_DB=family_photos \
BACKUP_ROOT="${tmp_dir}/distinct-dumps" \
BACKUP_LOCK_FILE="${tmp_dir}/distinct-dumps.lock" \
HOMELAB_DIR="${tmp_dir}/homelab" ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"$BACKUP_SCRIPT" > "${tmp_dir}/distinct-dumps-output" 2>&1 || {
  cat "${tmp_dir}/distinct-dumps-output"
  exit 1
}
distinct_marker="$(find "${tmp_dir}/distinct-dumps" -name .complete -type f)"
test -n "$distinct_marker"
distinct_dir="${distinct_marker%/*}"
test "$(gzip -dc "$distinct_dir/databases/immich_postgres__immich.sql.gz")" = "SELECT 'family_photos';"
test "$(gzip -dc "$distinct_dir/databases/immich_postgres__documents.sql.gz")" = "SELECT 'documents';"
(cd "$distinct_dir" && sha256sum --check --status SHA256SUMS)

: > "$DOCKER_CALLS_FILE"
if env -u BACKUP_ROOT "${SCRIPT_DIR}/backup-business.sh" > "${tmp_dir}/business-refused" 2>&1; then
  echo "backup must require an explicit private destination"
  exit 1
fi
grep -Fq 'Set BACKUP_ROOT' "${tmp_dir}/business-refused"
test ! -s "$DOCKER_CALLS_FILE"

BACKUP_ROOT="${tmp_dir}/business-backups" \
BACKUP_STAGING_ROOT="${tmp_dir}/business-staging" \
BACKUP_LOCK_FILE="${tmp_dir}/business.lock" \
BACKUP_COMMAND_TIMEOUT_SECONDS=5 \
BACKUP_ARCHIVE_TIMEOUT_SECONDS=5 \
BACKUP_MAX_SECONDS=60 \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"${SCRIPT_DIR}/backup-business.sh" > "${tmp_dir}/business-output" 2>&1 || {
  cat "${tmp_dir}/business-output"
  exit 1
}
if grep -q '^exec immich_postgres ' "$DOCKER_CALLS_FILE"; then
  echo "business backup must not access Immich"
  exit 1
fi
if grep -q '^exec brainbro-postgres ' "$DOCKER_CALLS_FILE"; then
  echo "BrainBro backup must remain opt-in during rollout"
  exit 1
fi
for container in n8n-postgres docuseal-postgres invoice-ninja-db; do
  grep -q "^exec $container " "$DOCKER_CALLS_FILE"
done
for volume in n8n_data invoice_ninja_public invoice_ninja_storage docuseal_data; do
  find "${tmp_dir}/business-backups" -name "$volume.tar.gz" | grep -q .
done
complete_marker="$(find "${tmp_dir}/business-backups" -name .complete -type f)"
if [ -z "$complete_marker" ]; then
  echo "expected Business backup to publish a completion marker"
  exit 1
fi

for dump in n8n-postgres__n8n docuseal-postgres__docuseal invoice-ninja-db__ninja; do
  expected_sql="SELECT '${dump##*__}';"
  if [ "$dump" = invoice-ninja-db__ninja ]; then
    expected_sql='create table ok(id int);'
  fi
  dump_path="${complete_marker%/*}/databases/$dump.sql.gz"
  if ! actual_sql="$(gzip -dc "$dump_path")" || [ "$actual_sql" != "$expected_sql" ]; then
    echo "expected SQL from $dump in the published backup"
    exit 1
  fi
done

: > "$DOCKER_CALLS_FILE"
mkdir -p "${tmp_dir}/homelab/invoice-ninja/"{nginx,php}
printf 'synthetic nginx config\n' > "${tmp_dir}/homelab/invoice-ninja/nginx/in-vhost.conf"
printf 'synthetic php config\n' > "${tmp_dir}/homelab/invoice-ninja/php/php.ini"
mkdir -p "${tmp_dir}/shared-backups/2000-01-01_000000"
touch "${tmp_dir}/shared-backups/2000-01-01_000000/.complete"
touch -t 200001010000 "${tmp_dir}/shared-backups/2000-01-01_000000"

N8N_POSTGRES_CONTAINER=postgres \
DOCUSEAL_FIXTURE_DB=custom_documents \
BACKUP_ROOT="${tmp_dir}/shared-backups" \
BACKUP_LOCK_FILE="${tmp_dir}/shared.lock" \
HOMELAB_DIR="${tmp_dir}/homelab" \
ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
"${SCRIPT_DIR}/backup-business.sh" > "${tmp_dir}/shared-output" 2>&1 || {
  cat "${tmp_dir}/shared-output"
  exit 1
}
shared_marker="$(find "${tmp_dir}/shared-backups" -name .complete -type f ! -path '*/2000-01-01_000000/*')"
shared_dir="${shared_marker%/*}"
test -n "$shared_marker"
test -d "${tmp_dir}/shared-backups/2000-01-01_000000"
test "$(gzip -dc "$shared_dir/databases/postgres__n8n.sql.gz")" = "SELECT 'n8n';"
test "$(gzip -dc "$shared_dir/databases/docuseal-postgres__docuseal.sql.gz")" = "SELECT 'custom_documents';"
test "$(tar -xzOf "$shared_dir/configs/invoice-ninja_nginx.tar.gz" nginx/in-vhost.conf)" = 'synthetic nginx config'
test "$(tar -xzOf "$shared_dir/configs/invoice-ninja_php.tar.gz" php/php.ini)" = 'synthetic php config'
test "$(stat -c %a "$shared_dir")" = 700
(cd "$shared_dir" && sha256sum --check --status SHA256SUMS)
# Opt-in BrainBro: verify the logical database and attachment archive, including
# checksum coverage. A failed dump must prevent publication.
for fail in 0 1; do
  : > "$DOCKER_CALLS_FILE"
  if BRAINBRO_BACKUP_ENABLED=1 \
    BRAINBRO_DUMP_FAIL="$fail" \
    BACKUP_ROOT="${tmp_dir}/brainbro-backups-$fail" \
    BACKUP_LOCK_FILE="${tmp_dir}/brainbro.lock" \
    HOMELAB_DIR="${tmp_dir}/homelab" \
    ALERTS_ENV="${tmp_dir}/missing-alerts.env" \
    "${SCRIPT_DIR}/backup-business.sh" > "${tmp_dir}/brainbro-output-$fail" 2>&1; then
    test "$fail" = 0
    marker="$(find "${tmp_dir}/brainbro-backups-$fail" -name .complete -type f)"
    test -n "$marker"
    dir="${marker%/*}"
    test "$(gzip -dc "$dir/databases/brainbro-postgres__brainbro.sql.gz")" = "SELECT 'brain';"
    test -f "$dir/volumes/brainbro_storage.tar.gz"
    grep -Fq 'volumes/brainbro_storage.tar.gz' "$dir/SHA256SUMS"
    grep -Fq 'databases/brainbro-postgres__brainbro.sql.gz' "$dir/SHA256SUMS"
    (cd "$dir" && sha256sum --check --status SHA256SUMS)
  else
    test "$fail" = 1
    grep -Fq 'ERROR: pg_dump failed for brainbro-postgres' "${tmp_dir}/brainbro-output-$fail"
    test -z "$(find "${tmp_dir}/brainbro-backups-$fail" -name .complete -type f)"
  fi
done
echo "backup timeout, lock, deployment scope and integrity tests passed"
