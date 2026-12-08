import assert from "node:assert/strict";
import { test } from "node:test";
import { createHelloAssoRefreshDatabase } from "../.test-dist/supabase/functions/_shared/helloassoRefreshDatabase.js";
import { runHelloAssoRefreshBatch } from "../.test-dist/supabase/functions/_shared/helloassoRefreshBatch.js";

const now = 1800000000000;
const row = (n) => ({
  credential_ref: `00000000-0000-0000-0000-00000000000${n}`,
  club_id: `10000000-0000-0000-0000-00000000000${n}`,
  environment: "sandbox",
  organization_slug: `ci-club-${n}`,
  revision: 1,
  access_expires_at: new Date(now + 60000).toISOString(),
  refresh_expires_at: new Date(now + 86400000).toISOString(),
  key_version: "ci-v1",
  nonce: "fixture",
  ciphertext: "fixture",
});

test("periodic batch isolates club failure and persists other renewal", async () => {
  const calls = [];
  const db = createHelloAssoRefreshDatabase(async (sql, params) => {
    if (sql.includes("list_due_helloasso_refresh")) {
      assert.deepEqual(params, [
        "sandbox",
        new Date(now + 300000).toISOString(),
        10,
      ]);
      return [{ value: row(1) }, { value: row(2) }];
    }
    calls.push([sql.split(".")[1].split("(")[0], params[0]]);
    return [{ value: true }];
  });
  const result = await runHelloAssoRefreshBatch({
    enabled: true,
    environment: "sandbox",
    limit: 10,
    now: () => now,
    loadDue: db.loadDue,
    dependencies: {
      ...db,
      now: () => now,
      newClaim: () => crypto.randomUUID(),
      open: async () => "fixture",
      exchange: async (credential) => {
        if (credential.clubId === row(1).club_id) {
          throw new Error("fixture provider failure");
        }
        return {
          organizationSlug: credential.organizationSlug,
          accessToken: "fixture-access",
          refreshToken: "fixture-refresh",
          expiresIn: 1800,
          refreshLifetimeSeconds: 86400,
        };
      },
      seal: async (credential) => credential.envelope,
    },
  });
  assert.equal(result.processed, 2);
  assert.equal(result.counts.reconnect, 1);
  assert.equal(result.counts.renewed, 1);
  assert.deepEqual(calls, [
    ["claim_helloasso_refresh", row(1).credential_ref],
    ["fail_helloasso_refresh", row(1).credential_ref],
    ["claim_helloasso_refresh", row(2).credential_ref],
    ["complete_helloasso_refresh", row(2).credential_ref],
  ]);
});

test("disabled batch never selects credentials", async () => {
  const result = await runHelloAssoRefreshBatch({
    enabled: false,
    environment: "sandbox",
    limit: 10,
    now: () => now,
    loadDue: async () => assert.fail("unexpected database call"),
    dependencies: {},
  });
  assert.equal(result.processed, 0);
  assert.equal(result.enabled, false);
});

test("private adapter refuses cross-environment and malformed rows", async () => {
  for (const invalid of [
    { ...row(1), environment: "production" },
    { ...row(1), revision: 0 },
    { ...row(1), club_id: "invalid" },
    { ...row(1), access_expires_at: "invalid" },
  ]) {
    const db = createHelloAssoRefreshDatabase(async () => [
      {
        value: invalid,
      },
    ]);
    await assert.rejects(
      db.loadDue("sandbox", now + 300000, 10),
      /^Error: Private refresh selection failed$/,
    );
  }
});
