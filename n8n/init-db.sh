#!/bin/sh
set -eu

: "${DB_POSTGRESDB_USER:?Set DB_POSTGRESDB_USER}"
: "${DB_POSTGRESDB_PASSWORD:?Set DB_POSTGRESDB_PASSWORD}"
[ "$DB_POSTGRESDB_USER" != "$POSTGRES_USER" ] || {
  echo "Use a separate n8n database role" >&2
  exit 1
}

psql --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" --set ON_ERROR_STOP=1 <<'SQL'
\getenv app_user DB_POSTGRESDB_USER
\getenv app_password DB_POSTGRESDB_PASSWORD
\getenv app_database POSTGRES_DB
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'app_user', :'app_password') \gexec
SELECT format('ALTER DATABASE %I OWNER TO %I', :'app_database', :'app_user') \gexec
SQL
