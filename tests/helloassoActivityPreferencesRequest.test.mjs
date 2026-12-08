import assert from "node:assert/strict";
import { test } from "node:test";
import { handleHelloAssoActivityPreferencesRequest as handle } from "../.test-dist/supabase/functions/_shared/helloassoActivityPreferencesRequest.js";

const actor = "00000000-0000-0000-0000-000000000001";
const club = "00000000-0000-0000-0000-000000000002";
const other = "00000000-0000-0000-0000-000000000003";
const read = { action: "read", clubId: club };
const write = { action: "setSandboxTournamentHelloAsso", clubId: club };

function request(body, token = "Bearer fixture") {
  return new Request("https://example.test/preferences", {
    method: "POST",
    headers: { authorization: token },
    body: JSON.stringify(body),
  });
}

function deps(patch = {}) {
  return {
    enabled: true,
    environment: "sandbox",
    authenticate: async () => actor,
    read: async () => {
      assert.fail("Unexpected read");
    },
    setSandboxTournamentHelloAsso: async () => {
      assert.fail("Unexpected write");
    },
    ...patch,
  };
}

test("authenticated read forwards the exact scope and projects safe fields", async () => {
  const res = await handle(
    request(read),
    deps({
      read: async (...args) => {
        assert.deepEqual(args, [actor, club, "sandbox"]);
        return { tournament: "helloasso", credentialRef: "private-fixture" };
      },
    }),
  );
  assert.equal(res.status, 200);
  assert.equal(res.headers.get("cache-control"), "no-store");
  assert.deepEqual(await res.json(), {
    environment: "sandbox",
    preferences: { tournament: "helloasso" },
  });
});

test("disabled service, missing session and production writes never reach storage", async () => {
  assert.equal(
    (await handle(request(read), deps({ enabled: false }))).status,
    503,
  );
  assert.equal((await handle(request(read, ""), deps())).status, 401);
  assert.equal(
    (await handle(request(read), deps({ authenticate: async () => null })))
      .status,
    401,
  );
  assert.equal(
    (await handle(request(write), deps({ environment: "production" }))).status,
    403,
  );
});

test("client cannot select environment, actor, activity or provider", async () => {
  for (const patch of [
    { environment: "production" },
    { actorId: other },
    { activity: "licence" },
    { provider: "stripe" },
    { clubId: "invalid" },
  ]) {
    assert.equal(
      (await handle(request({ ...write, ...patch }), deps())).status,
      400,
    );
  }
});

test("database authorization denial is preserved for foreign clubs", async () => {
  const d = deps({
    read: async (actualActor, actualClub) => {
      assert.equal(actualActor, actor);
      assert.equal(actualClub, other);
      return null;
    },
    setSandboxTournamentHelloAsso: async (actualActor, actualClub) => {
      assert.equal(actualActor, actor);
      assert.equal(actualClub, other);
      return false;
    },
  });
  assert.equal(
    (await handle(request({ ...read, clubId: other }), d)).status,
    403,
  );
  assert.equal(
    (await handle(request({ ...write, clubId: other }), d)).status,
    403,
  );
});

test("sandbox write confirms only success returned by storage", async () => {
  const res = await handle(
    request(write),
    deps({
      setSandboxTournamentHelloAsso: async (...args) => {
        assert.deepEqual(args, [actor, club]);
        return true;
      },
    }),
  );
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { saved: true, environment: "sandbox" });
});

test("sandbox deactivation uses verified identity and exact club scope", async () => {
  const clear = { action: "clearSandboxTournamentHelloAsso", clubId: club };
  const res = await handle(
    request(clear),
    deps({
      clearSandboxTournamentHelloAsso: async (...args) => {
        assert.deepEqual(args, [actor, club]);
        return true;
      },
    }),
  );
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { saved: true, environment: "sandbox" });
});

test("production and denied deactivation cannot confirm changes", async () => {
  const clear = { action: "clearSandboxTournamentHelloAsso", clubId: other };
  const d = deps({
    clearSandboxTournamentHelloAsso: async (...args) => {
      assert.deepEqual(args, [actor, other]);
      return false;
    },
  });
  assert.equal((await handle(request(clear), d)).status, 403);
  assert.equal(
    (await handle(request(clear), deps({ environment: "production" }))).status,
    403,
  );
  assert.equal(
    (await handle(request({ ...clear, actorId: other }), deps())).status,
    400,
  );
});
