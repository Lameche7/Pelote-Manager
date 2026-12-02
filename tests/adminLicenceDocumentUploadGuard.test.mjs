import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const sql = readFileSync(
  new URL(
    "../supabase/migrations/20261202120000_admin_licence_document_upload.sql",
    import.meta.url,
  ),
  "utf8",
);
const service = readFileSync(
  new URL(
    "../src/features/licences/services/licenceService.ts",
    import.meta.url,
  ),
  "utf8",
);

test("admin attachment checks authorization, ownership and terminal states", () => {
  assert.equal((sql.match(/create or replace function/g) ?? []).length, 1);
  assert.match(sql, /auth\.uid\(\) is null/);
  assert.match(
    sql,
    /has_club_permission\(request_row\.club_id, 'members.manage'\)/,
  );
  assert.match(sql, /where id = target_request_id for update/);
  assert.match(
    sql,
    /request_row\.status in \('approved','licensed','cancelled'\)/,
  );
  assert.match(sql, /o\.owner_id = auth\.uid\(\)::text/);
  assert.match(
    sql,
    /revoke all on function .* from public, anon, authenticated/,
  );
});

test("admin replacement uses a new object and preserves existing payments", () => {
  const upload = service.split("uploadAdminDocument:")[1].split("review:")[0];
  assert.match(upload, /crypto\.randomUUID\(\)/);
  assert.match(upload, /upsert: false/);
  assert.ok(
    upload.indexOf("if (error) throw") <
      upload.indexOf("admin_attach_licence_document"),
  );
  assert.match(sql, /p\.status = 'paid'/);
  assert.doesNotMatch(
    sql,
    /(?:update|delete from|insert into) public\.payments/i,
  );
  assert.match(sql, /when has_paid then 'ready_for_review'/);
});

test("storage guards protect admin files while retaining player uploads", () => {
  assert.match(sql, /as restrictive for update to authenticated/);
  assert.match(sql, /as restrictive for delete to authenticated/);
  assert.match(sql, /alter policy licence_documents_player_insert/);
  assert.match(sql, /name = format\('requests\/%s\/%s\/document'/);
  assert.match(sql, /has_club_permission\(r\.club_id, 'members.manage'\)/);
  assert.equal((sql.match(/\/admin-\[0-9a-f\]/g) ?? []).length, 2);
});
