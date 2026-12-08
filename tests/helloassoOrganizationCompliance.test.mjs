import assert from "node:assert/strict";
import { test } from "node:test";
import { getHelloAssoCashInCompliance } from "../.test-dist/supabase/functions/_shared/helloassoOrganizationCompliance.js";

const input = {
  environment: "sandbox",
  organizationSlug: "ci-association",
  accessToken: "fixture-only",
};

test("accepts only explicit compliance for the bound association", async () => {
  for (const [value, expected] of [
    [true, "eligible"],
    [false, "not_eligible"],
    [null, "unknown"],
    ["true", "unknown"],
  ]) {
    const actual = await getHelloAssoCashInCompliance(
      input,
      async (url, init) => {
        assert.equal(
          url,
          "https://api.helloasso-sandbox.com/v5/organizations/ci-association",
        );
        assert.equal(init.method, "GET");
        assert.equal(init.redirect, "error");
        assert.equal(init.headers.Authorization, "Bearer fixture-only");
        return Response.json({
          organizationSlug: input.organizationSlug,
          isCashInCompliant: value,
        });
      },
    );
    assert.equal(actual, expected);
  }
});

test("rejects mismatched or absent association identity", async () => {
  for (const organizationSlug of ["ci-other", undefined]) {
    assert.equal(
      await getHelloAssoCashInCompliance(input, async () =>
        Response.json({ organizationSlug, isCashInCompliant: true }),
      ),
      "unknown",
    );
  }
});

test("fails closed for provider errors and malformed responses", async () => {
  for (const status of [401, 403, 404, 429, 500]) {
    assert.equal(
      await getHelloAssoCashInCompliance(
        input,
        async () => new Response("fixture", { status }),
      ),
      "unknown",
    );
  }
  assert.equal(
    await getHelloAssoCashInCompliance(input, async () => {
      throw new Error("network unavailable");
    }),
    "unknown",
  );
  assert.equal(
    await getHelloAssoCashInCompliance(
      input,
      async () => new Response("not JSON"),
    ),
    "unknown",
  );
});

test("separates environments and rejects unsafe identifiers before fetching", async () => {
  let calls = 0;
  const request = async (url) => {
    calls++;
    assert.equal(
      url,
      "https://api.helloasso.com/v5/organizations/ci-association",
    );
    return Response.json({
      organizationSlug: input.organizationSlug,
      isCashInCompliant: true,
    });
  };
  assert.equal(
    await getHelloAssoCashInCompliance(
      { ...input, environment: "production" },
      request,
    ),
    "eligible",
  );
  for (const patch of [
    { environment: "unknown" },
    { organizationSlug: "../other" },
    { accessToken: "" },
  ]) {
    assert.equal(
      await getHelloAssoCashInCompliance({ ...input, ...patch }, request),
      "unknown",
    );
  }
  assert.equal(calls, 1);
});
