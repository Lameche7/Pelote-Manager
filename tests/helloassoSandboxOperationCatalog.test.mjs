import assert from "node:assert/strict";
import { test } from "node:test";
import { sandboxTournamentStatements as catalog } from "../.test-dist/supabase/functions/_shared/helloassoSandboxOperationCatalog.js";
import { createRestrictedHelloAssoQuery } from "../.test-dist/supabase/functions/_shared/helloassoRestrictedQuery.js";

test("sandbox service SQL catalogs are valid and mutually exclusive", async () => {
  const seen = new Set();
  for (const statements of Object.values(catalog)) {
    assert.ok(statements.length > 0);
    const query = createRestrictedHelloAssoQuery({
      enabled: true,
      environment: "sandbox",
      allowedStatements: statements,
      execute: async () => [{ value: true }],
    });
    for (const statement of statements) {
      assert.equal(seen.has(statement), false, statement);
      seen.add(statement);
      const params = [...statement.matchAll(/\$\d+::/g)].map(() => null);
      assert.deepEqual(await query(statement, params), [{ value: true }]);
    }
  }
});

test("webhook transport cannot perform payment confirmation or refund submission", async () => {
  const query = createRestrictedHelloAssoQuery({
    enabled: true,
    environment: "sandbox",
    allowedStatements: catalog.webhook,
    execute: async () => assert.fail("Unexpected SQL execution"),
  });
  for (const statement of [...catalog.user, ...catalog.maintenance]) {
    const params = [...statement.matchAll(/\$\d+::/g)].map(() => null);
    await assert.rejects(query(statement, params));
  }
});
