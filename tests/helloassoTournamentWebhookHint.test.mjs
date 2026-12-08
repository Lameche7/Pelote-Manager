import assert from "node:assert/strict";
import { test } from "node:test";
import { parseHelloAssoTournamentWebhook as parse } from "../.test-dist/supabase/functions/_shared/helloassoTournamentWebhookHint.js";

const attemptId = "00000000-0000-0000-0000-000000000001";
const metadata = { pilotokiTournamentAttemptId: attemptId };

test("order and payment notifications return only a scoped verification hint", () => {
  for (const eventType of ["Order", "Payment"]) {
    assert.deepEqual(
      parse({
        eventType,
        metadata,
        data: { state: "Authorized", amount: 3000, organizationSlug: "other" },
      }),
      { eventType, attemptId },
    );
  }
});

test("unrelated and malformed notifications cannot schedule tournament verification", () => {
  for (const payload of [
    null,
    [],
    {},
    { eventType: "Organization", metadata, data: {} },
    { eventType: "Order", metadata: { payment_ref: 123 }, data: {} },
    { eventType: "Payment", metadata, data: null },
    {
      eventType: "Payment",
      metadata: { pilotokiTournamentAttemptId: "bad" },
      data: {},
    },
  ]) {
    assert.equal(parse(payload), null);
  }
});
