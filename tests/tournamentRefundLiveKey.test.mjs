import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const source = await readFile(
  new URL(
    "../supabase/functions/create-tournament-stripe-refund/index.ts",
    import.meta.url,
  ),
  "utf8",
);

test("refunds accept live restricted keys without enabling test keys", () => {
  assert.ok(source.includes("!/^(sk|rk)_live_/.test(key)"));
  assert.ok(
    source.includes('Deno.env.get("TOURNAMENT_STRIPE_MODE") !== "live"'),
  );
  assert.ok(
    source.includes(
      'Deno.env.get("TOURNAMENT_STRIPE_REFUNDS_ENABLED") !== "true"',
    ),
  );
  assert.ok(source.includes("admin.auth.getUser(token)"));
  assert.ok(source.includes("admin_prepare_tournament_stripe_refund_for_club"));
});
