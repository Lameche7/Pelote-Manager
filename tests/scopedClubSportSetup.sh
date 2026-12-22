#!/usr/bin/env bash
set -euo pipefail
export PGPASSWORD=postgres
db=(psql -h localhost -U postgres -d postgres -X -v ON_ERROR_STOP=1)
candidate=supabase/patches/scoped_club_sport_setup_errebot.sql
"${db[@]}" -f tests/sql/scoped-club-sport-setup-fixture.sql
if "${db[@]}" -f "$candidate" > "$RUNNER_TEMP/scoped-rejection.log" 2>&1; then
  echo "Hosted candidate unexpectedly accepted synthetic schema"; exit 1
fi
node --input-type=module - "$candidate" "$RUNNER_TEMP/scoped-setup.sql" <<'JS'
import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
const [from,to] = process.argv.slice(2);
const sql = readFileSync(from,"utf8");
const guard = /do \$guard\$[\s\S]*?\n\$guard\$;/;
assert.ok(guard.test(sql));
writeFileSync(to,sql.replace(guard,"-- synthetic fixture, hosted preflight deliberately omitted"));
JS
"${db[@]}" -f "$RUNNER_TEMP/scoped-setup.sql"
"${db[@]}" -f tests/sql/scoped-club-sport-setup-cases.sql
echo "PASS: scoped setup, real Errebot import on reduced schema, foreign and expired lease refusal"
