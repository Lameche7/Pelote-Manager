import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";
import ts from "typescript";

const source = readFileSync(
  new URL(
    "../src/features/admin/live/pages/useLiveWakeLock.ts",
    import.meta.url,
  ),
  "utf8",
);
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS },
}).outputText;
const flush = () => new Promise((resolve) => setImmediate(resolve));

function sentinel() {
  const value = new EventTarget();
  value.released = false;
  value.release = async () => {
    value.released = true;
    value.dispatchEvent(new Event("release"));
  };
  return value;
}

function mount(request, enabled = true) {
  const document = Object.assign(new EventTarget(), {
    visibilityState: "visible",
  });
  const window = new EventTarget();
  const exports = {};
  let cleanup;
  let status;
  runInNewContext(compiled, {
    exports,
    navigator: request ? { wakeLock: { request } } : {},
    document,
    window,
    require: () => ({
      useState: () => ["idle", (value) => (status = value)],
      useEffect: (effect) => (cleanup = effect()),
    }),
  });
  exports.useLiveWakeLock(enabled);
  return {
    document,
    window,
    status: () => status,
    cleanup: () => cleanup?.(),
  };
}

test("wake lock reacquires on return and releases on cleanup", async () => {
  const first = sentinel();
  const second = sentinel();
  let requests = 0;
  const app = mount(async (type) => {
    assert.equal(type, "screen");
    return requests++ === 0 ? first : second;
  });
  await flush();
  assert.equal(app.status(), "active");
  app.document.visibilityState = "hidden";
  app.document.dispatchEvent(new Event("visibilitychange"));
  assert.equal(first.released, true);
  assert.equal(app.status(), "paused");
  app.document.visibilityState = "visible";
  app.document.dispatchEvent(new Event("visibilitychange"));
  await flush();
  assert.equal(app.status(), "active");
  assert.equal(requests, 2);
  app.cleanup();
  assert.equal(second.released, true);
});

test("late wake lock request cannot survive leaving the page", async () => {
  const next = sentinel();
  let resolve;
  const app = mount(() => new Promise((done) => (resolve = done)));
  app.window.dispatchEvent(new Event("pagehide"));
  resolve(next);
  await flush();
  assert.equal(next.released, true);
  assert.equal(app.status(), "paused");
  app.cleanup();
});

test("wake lock refusal or missing support is visible and non-fatal", async () => {
  const denied = mount(async () => {
    throw new Error("not allowed");
  });
  await flush();
  assert.equal(denied.status(), "unavailable");
  denied.cleanup();
  const unsupported = mount(null);
  assert.equal(unsupported.status(), "unavailable");
  const idle = mount(
    () => assert.fail("idle must not request wake lock"),
    false,
  );
  assert.equal(idle.status(), "idle");
});

test("return during a pending stale release reacquires without a gesture", async () => {
  const first = sentinel();
  const second = sentinel();
  let resolveRequest;
  let resolveRelease;
  let requests = 0;
  first.release = () =>
    new Promise((done) => {
      resolveRelease = () => {
        first.released = true;
        done();
      };
    });
  const app = mount(() => {
    requests++;
    return requests === 1
      ? new Promise((done) => (resolveRequest = done))
      : Promise.resolve(second);
  });
  app.document.visibilityState = "hidden";
  app.document.dispatchEvent(new Event("visibilitychange"));
  resolveRequest(first);
  await flush();
  app.document.visibilityState = "visible";
  app.document.dispatchEvent(new Event("visibilitychange"));
  resolveRelease();
  await flush();
  assert.equal(first.released, true);
  assert.equal(requests, 2);
  assert.equal(app.status(), "active");
  app.cleanup();
  assert.equal(second.released, true);
});
