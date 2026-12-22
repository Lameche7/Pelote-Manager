#!/usr/bin/env bash
# Manual, approved, read-only remote access. No application data exported,
# no raw schema artifact, no remote writes or cloud database provisioning.
set -euo pipefail
umask 077
test -n "${DATABASE_URL:-}" || { echo "::error::Secret SUPABASE_BACKUP_DATABASE_URL absent."; exit 1; }
test -n "${RUNNER_TEMP:-}" && test -f "$1/01_business_candidate.sql" && test -f "$1/00_business_preflight.sql"
WORK="$(mktemp -d "$RUNNER_TEMP/onboarding-schema.XXXXXX")"
DB="pilotoki-schema-rehearsal-${GITHUB_RUN_ID:-local}-${GITHUB_RUN_ATTEMPT:-1}"
cleanup() { docker rm -fv "$DB" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
echo "::add-mask::$DATABASE_URL"
export PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=120000 -c lock_timeout=5000"

# Pin the PostgreSQL 17 image documented for self-hosted Supabase.
docker pull supabase/postgres:17.6.1.084 >/dev/null
docker pull postgres:17 >/dev/null

# Only the remote reader containers receive the existing connection secret.
# The checked-in host-specific guard must match before any export.
if ! docker run --rm -i --env DATABASE_URL --env PGOPTIONS postgres:17 \
  sh -c 'exec psql "$DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1' \
  < "$1/00_business_preflight.sql" > "$WORK/preflight.out" 2> "$WORK/remote.err"; then
  echo "::error::Précontrôle distant inaccessible ou refusé. Vérifier la connexion et les droits du compte de sauvegarde."
  exit 1
fi
if test -s "$WORK/preflight.out"; then
  echo "::error::Le catalogue distant ne correspond plus au candidat. Revue nécessaire."
  exit 1
fi
echo "PASS: précontrôle métier distant en lecture seule"
if ! docker run --rm --env DATABASE_URL --env PGOPTIONS postgres:17 \
  sh -c 'exec pg_dump --dbname="$DATABASE_URL" --schema-only --format=custom --no-owner --no-publications --no-subscriptions --lock-wait-timeout=5s' \
  > "$WORK/schema.dump" 2> "$WORK/remote.err"; then
  echo "::error::Export du schéma refusé. Vérifier les droits de lecture des schémas gérés et des extensions."
  exit 1
fi
test -s "$WORK/schema.dump"
unset DATABASE_URL PGOPTIONS
echo "PASS: export de structure uniquement, aucun fichier publié"

# Start a fresh cluster, bypassing the image's pre-installed Supabase
# schemas so that the archive can restore its own schema definitions.
# This database cannot communicate with the remote project or the internet.
docker run -d --name "$DB" --network none --user postgres \
  --entrypoint /bin/bash supabase/postgres:17.6.1.084 -ec \
  'export PATH=/usr/lib/postgresql/17/bin:$PATH;
   initdb -D /tmp/pilotoki-pg -U postgres -A trust >/tmp/init.log 2>&1;
   exec postgres -D /tmp/pilotoki-pg -c listen_addresses= -c unix_socket_directories=/tmp \
     -c shared_preload_libraries=pg_cron,pg_net,pg_stat_statements \
     -c cron.database_name=postgres -c cron.launch_active_jobs=off' >/dev/null
ready=0
for _ in $(seq 1 60); do
  if docker exec "$DB" pg_isready -h /tmp -U postgres -d postgres >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
test "$ready" = 1 || { echo "::error::Démarrage du PostgreSQL isolé impossible."; exit 1; }

# Recreate only role names required by archived ACLs. No password, LOGIN
# role, remote credentials, or remote role memberships are copied.
if ! docker exec -i "$DB" psql -h /tmp -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 > "$WORK/roles.log" 2>&1 <<'SQL'
create role anon nologin;
create role authenticated nologin;
create role authenticator nologin;
create role dashboard_user nologin;
create role pgbouncer nologin;
create role pilotoki_backup nologin;
create role service_role nologin bypassrls;
create role supabase_admin nologin;
create role supabase_auth_admin nologin;
create role supabase_etl_admin nologin;
create role supabase_functions_admin nologin;
create role supabase_privileged_role nologin;
create role supabase_read_only_user nologin;
create role supabase_realtime_admin nologin;
create role supabase_replication_admin nologin;
create role supabase_storage_admin nologin;
SQL
then
  echo "::error::Création des rôles de recette impossible."; exit 1
fi

if ! docker exec -i "$DB" pg_restore -h /tmp -U postgres -d postgres --no-owner --exit-on-error --single-transaction \
  < "$WORK/schema.dump" > "$WORK/restore.log" 2>&1; then
  echo "::error::Restauration du schéma complet impossible dans le conteneur. Aucun déploiement autorisé."
  exit 1
fi
echo "PASS: restauration des objets du schéma hébergé dans PostgreSQL isolé"

# The host fingerprint uses installation-specific OIDs. It was checked
# against the remote DB before export. Only remove the host-specific
# clause from the preflight in a TEMPORARY copy; retain the canonical
# permission prerequisite and every candidate DDL byte.
node --input-type=module - "$1" "$WORK" <<'JS'
import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
const [release, work] = process.argv.slice(2);
const candidate = readFileSync(release + "/01_business_candidate.sql", "utf8");
const start = candidate.indexOf("\nunion all select blocker from (\n-- Business production catalogue snapshot,");
const end = candidate.indexOf("\n) hosted", start);
assert.ok(start > 0 && end > start);
const local = candidate.slice(0, start) + candidate.slice(end + "\n) hosted".length);
assert.equal(local.slice(local.indexOf("-- Source:")), candidate.slice(candidate.indexOf("-- Source:")));
writeFileSync(work + "/rehearsal.sql", local);
JS
if ! docker exec -i "$DB" psql -h /tmp -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 \
  < "$WORK/rehearsal.sql" > "$WORK/install.log" 2>&1; then
  echo "::error::Le lot métier ne s’installe pas sur le schéma restauré. Revue SQL nécessaire."
  exit 1
fi
if ! docker exec -i "$DB" psql -h /tmp -U postgres -d postgres -X -q -v ON_ERROR_STOP=1 > "$WORK/check.log" 2>&1 <<'SQL'
do $verify$
begin
  if to_regclass('pilotoki_private.shared_club_onboardings') is null
     or not has_function_privilege('service_role','public.business_prepare_shared_club(uuid,uuid,text,jsonb)','execute')
     or has_function_privilege('authenticated','public.business_prepare_shared_club(uuid,uuid,text,jsonb)','execute')
     or has_function_privilege('anon','public.business_prepare_shared_club(uuid,uuid,text,jsonb)','execute')
     or exists(select 1 from pilotoki_private.shared_club_onboardings)
  then raise exception 'Unexpected installation state'; end if;
end
$verify$;
SQL
then
  echo "::error::Contrôles des autorisations après installation non conformes."; exit 1
fi
echo "PASS: installation du lot sur le schéma restauré et contrôle des accès ; aucune donnée métier importée."
