import assert from "node:assert/strict";
import test from "node:test";
import { auditMediaAction } from "../api/_live-media-audit.mjs";

const context = {
  action: "mediamtx_finish",
  clubId: "11111111-1111-4111-8111-111111111111",
  videoId: "22222222-2222-4222-8222-222222222222",
  userId: "33333333-3333-4333-8333-333333333333",
  delegated: true,
  token: "secret",
};

test("live audit records actor, requested action and acknowledgement", async () => {
  const events = [];
  const result = await auditMediaAction(
    context,
    async () => ({ completed: true, cameraToken: "secret" }),
    (line) => events.push(JSON.parse(line)),
  );
  assert.equal(result.completed, true);
  assert.equal(events.length, 2);
  assert.equal(events[0].userId, context.userId);
  assert.equal(events[0].role, "delegated");
  assert.equal(events[0].outcome, "requested");
  assert.equal(events[1].outcome, "acknowledged");
  assert.equal(events[0].operationId, events[1].operationId);
  assert.ok(!JSON.stringify(events).includes("secret"));
});

test("uncertain command outcomes never expose provider errors", async () => {
  const events = [];
  const error = Object.assign(new Error("secret upstream URL"), {
    status: 503,
  });
  await assert.rejects(
    auditMediaAction(
      context,
      async () => {
        throw error;
      },
      (line) => events.push(JSON.parse(line)),
    ),
    error,
  );
  assert.equal(events[1].outcome, "not_confirmed");
  assert.equal(events[1].status, 503);
  assert.ok(!JSON.stringify(events).includes("secret"));
});

test("status polling and invalid identity are excluded from action audit", async () => {
  for (const value of [
    { ...context, action: "mediamtx_status" },
    { ...context, action: "mediamtx_health" },
    { ...context, userId: "invalid" },
  ]) {
    assert.equal(
      await auditMediaAction(
        value,
        async () => true,
        () => assert.fail("unexpected log"),
      ),
      true,
    );
  }
});

test("logger failure does not interrupt video operation", async () => {
  assert.equal(
    await auditMediaAction(
      context,
      async () => true,
      () => {
        throw new Error("logger failure");
      },
    ),
    true,
  );
});
