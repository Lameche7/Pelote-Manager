import assert from "node:assert/strict";
import { test } from "node:test";
import { parseHelloAssoCallback } from "../.test-dist/src/features/admin/services/helloassoCallback.js";

const clubId = "00000000-0000-0000-0000-000000000001";
const state = "a".repeat(43);
const now = 1800000000000;
const pending = { clubId, state, createdAt: now - 1000 };
const query = "?state=" + state + "&code=fixture-code";

test("callback uses the original club from tab-scoped storage", () => {
  assert.deepEqual(
    parseHelloAssoCallback(
      query + "&clubId=other",
      JSON.stringify(pending),
      now,
    ),
    { clubId, state, code: "fixture-code" },
  );
});

test("callback refuses cancellation, missing values and duplicate parameters", () => {
  for (const search of [
    "",
    "?state=" + state,
    query + "&error=access_denied",
    query + "&state=" + state,
    query + "&code=other",
    "?state=" + state + "&code=",
    "?state=" + state + "&code=" + "x".repeat(4097),
  ]) {
    assert.equal(
      parseHelloAssoCallback(search, JSON.stringify(pending), now),
      null,
    );
  }
});

test("callback refuses absent, malformed, expired or mismatched pending state", () => {
  for (const stored of [
    null,
    "invalid-json",
    JSON.stringify({ ...pending, clubId: "invalid" }),
    JSON.stringify({ ...pending, state: "b".repeat(43) }),
    JSON.stringify({ ...pending, createdAt: now + 1 }),
    JSON.stringify({ ...pending, createdAt: now - 600001 }),
    JSON.stringify({ ...pending, createdAt: "yesterday" }),
  ]) {
    assert.equal(parseHelloAssoCallback(query, stored, now), null);
  }
});
