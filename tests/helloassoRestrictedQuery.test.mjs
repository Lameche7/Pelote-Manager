import assert from "node:assert/strict";
import { test } from "node:test";
import { createRestrictedHelloAssoQuery as create } from "../.test-dist/supabase/functions/_shared/helloassoRestrictedQuery.js";

const statement =
  "select pilotoki_payment_private.resolve_sandbox_tournament_payment_dispatch($1::uuid,$2::uuid) as value";

function config(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    allowedStatements: [statement],
    execute: async () => assert.fail("Unexpected SQL execution"),
    ...patch,
  };
}

test("only the exact approved statement is passed with separate parameters", async () => {
  const query = create(
    config({
      execute: async (actual, args) => {
        assert.equal(actual, statement);
        assert.deepEqual(args, ["actor", "team"]);
        return [{ value: { route: "stripe" }, private: "fixture" }];
      },
    }),
  );
  assert.deepEqual(await query(statement, ["actor", "team"]), [
    { value: { route: "stripe" } },
  ]);
});

test("disabled, production and unapproved operations never reach transport", async () => {
  for (const patch of [{ enabled: false }, { environment: "production" }]) {
    await assert.rejects(create(config(patch))(statement, ["actor", "team"]));
  }
  const query = create(config());
  await assert.rejects(query("select * from public.profiles", []));
  await assert.rejects(query(statement + "; select 1", ["actor", "team"]));
  await assert.rejects(query(statement, ["actor"]));
  await assert.rejects(query(statement, ["actor", Infinity]));
});

test("invalid allowlist and transport errors fail without leaking database details", async () => {
  assert.throws(() =>
    create(config({ allowedStatements: ["select * from public.profiles"] })),
  );
  const query = create(
    config({
      execute: async () => {
        throw new Error("private connection fixture");
      },
    }),
  );
  await assert.rejects(
    query(statement, ["actor", "team"]),
    /^Error: Private payment operation failed$/,
  );
});
