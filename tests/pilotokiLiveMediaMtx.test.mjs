import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import {
  mediaControl,
  handleMediaAction,
  inspectYoutubeMediaHealth,
} from "../api/_live-mediamtx.mjs";

const clubId = "11111111-1111-4111-8111-111111111111";
const videoId = "22222222-2222-4222-8222-222222222222";
const env = {
  PILOTOKI_MEDIA_ENABLED: "true",
  PILOTOKI_MEDIA_CONTROL_TOKEN: "test-only-" + "x".repeat(64),
  PILOTOKI_MEDIA_PILOT_CLUB_ID: clubId,
};
const state = {
  reserved: true,
  cameraReady: false,
  relayRunning: false,
  relayFailed: false,
};

test("MediaMTX stays disabled without explicit enablement", async () => {
  await assert.rejects(
    handleMediaAction({}, {}, async () => {
      assert.fail("Disabled feature must not call a provider");
    }),
    /non activée/,
  );
});

test("MediaMTX returns only the reserved camera grant and sanitized state", async () => {
  const path = `pilotoki-${videoId}-0123456789abcdef`;
  const result = await mediaControl(
    env,
    "reserve",
    clubId,
    videoId,
    {},
    async (url, options) => {
      assert.equal(url, "https://media.pelotemanager.fr/control");
      assert.equal(options.redirect, "error");
      assert.equal(
        options.headers.authorization,
        "Bearer " + env.PILOTOKI_MEDIA_CONTROL_TOKEN,
      );
      assert.deepEqual(JSON.parse(options.body), {
        action: "reserve",
        clubId,
        videoId,
      });
      return {
        ok: true,
        json: async () => ({
          ...state,
          path,
          cameraToken: "a".repeat(43),
          destination: "must-not-return",
        }),
      };
    },
  );
  assert.equal(result.whipUrl, `https://media.pelotemanager.fr/${path}/whip`);
  assert.equal(result.cameraToken, "a".repeat(43));
  assert.equal(result.quality, "720p30");
  assert.equal(result.rotationSupported, false);
  assert.equal("destination" in result, false);
});

test("MediaMTX rejects camera grants for a different path", async () => {
  await assert.rejects(
    mediaControl(env, "reserve", clubId, videoId, {}, async () => ({
      ok: true,
      json: async () => ({
        ...state,
        path: "other",
        cameraToken: "a".repeat(43),
      }),
    })),
    /Autorisation caméra invalide/,
  );
});

test("Provider errors never expose raw bodies or credentials", async () => {
  await assert.rejects(
    mediaControl(env, "status", clubId, videoId, {}, async () => ({
      ok: false,
      status: 409,
      json: async () => assert.fail("Provider body must not be read"),
    })),
    /Passerelle occupée/,
  );
});

test("MediaMTX forwards only known camera quality profiles", async () => {
  for (const [quality, expected] of [
    ["1080p60", "1080p60"],
    ["1080p30", "1080p30"],
    ["unknown", "720p30"],
  ]) {
    const result = await mediaControl(
      env,
      "reserve",
      clubId,
      videoId,
      {},
      async () => ({
        ok: true,
        json: async () => ({
          ...state,
          quality,
          path: `pilotoki-${videoId}-0123456789abcdef`,
          cameraToken: "a".repeat(43),
        }),
      }),
    );
    assert.equal(result.quality, expected);
  }
});

test("MediaMTX advertises rotation only when the relay explicitly supports it", async () => {
  for (const [rotationSupported, expected] of [
    [true, true],
    ["true", false],
    [undefined, false],
  ]) {
    const result = await mediaControl(
      env,
      "status",
      clubId,
      videoId,
      {},
      async () => ({
        ok: true,
        json: async () => ({ ...state, rotationSupported }),
      }),
    );
    assert.equal(result.rotationSupported, expected);
  }
});

test("MediaMTX reconnect grant is scoped and contains no upstream credentials", async () => {
  const path = `pilotoki-${videoId}-0123456789abcdef`;
  const result = await mediaControl(
    env,
    "reconnect",
    clubId,
    videoId,
    {},
    async (url, options) => {
      assert.deepEqual(JSON.parse(options.body), {
        action: "reconnect",
        clubId,
        videoId,
      });
      return {
        ok: true,
        json: async () => ({
          ...state,
          path,
          cameraToken: "b".repeat(43),
          reconnectSupported: true,
          rotation: 90,
          quality: "1080p60",
          destination: "must-not-return",
        }),
      };
    },
  );
  assert.equal(result.whipUrl, `https://media.pelotemanager.fr/${path}/whip`);
  assert.equal(result.reconnectSupported, true);
  assert.equal(result.rotation, 90);
  assert.equal(result.quality, "1080p60");
  assert.equal("destination" in result, false);
  await assert.rejects(
    mediaControl(env, "reconnect", clubId, videoId, {}, async () => ({
      ok: true,
      json: async () => ({
        ...state,
        path: "other",
        cameraToken: "b".repeat(43),
      }),
    })),
    /Autorisation caméra invalide/,
  );
});

test("Camera recovery does not close local capture before server approval", () => {
  const page = readFileSync(
    new URL(
      "../src/features/admin/live/pages/PilotokiLiveMediaCameraPage.tsx",
      import.meta.url,
    ),
    "utf8",
  );
  const recovery = page.slice(
    page.indexOf("  const reconnect ="),
    page.indexOf("  const start ="),
  );
  const guard = recovery.indexOf('["new", "connecting", "connected"]');
  const approval = recovery.indexOf(
    'await command(videoId, "mediamtx_reconnect")',
  );
  const close = recovery.indexOf("closeCamera()");
  assert.ok(guard >= 0 && approval > guard && close > approval);
  assert.ok(!recovery.includes("mediamtx_finish"));
  assert.ok(!recovery.includes("mediamtx_abort"));
});

test("MediaMTX recovery returns only sanitized relay state", async () => {
  const result = await mediaControl(
    env,
    "recover",
    clubId,
    videoId,
    { destination: "test-only" },
    async (url, options) => {
      assert.deepEqual(JSON.parse(options.body), {
        action: "recover",
        clubId,
        videoId,
        destination: "test-only",
      });
      return {
        ok: true,
        json: async () => ({
          ...state,
          cameraReady: true,
          relayRunning: true,
          recoverySupported: true,
          rotation: 90,
          destination: "must-not-return",
          cameraToken: "must-not-return",
        }),
      };
    },
  );
  assert.equal(result.recoverySupported, true);
  assert.equal(result.relayRunning, true);
  assert.equal(result.rotation, 90);
  assert.equal("destination" in result, false);
  assert.equal("cameraToken" in result, false);
});

test("Automatic camera recovery is bounded and scoped to prior consent", () => {
  const page = readFileSync(
    new URL(
      "../src/features/admin/live/pages/PilotokiLiveMediaCameraPage.tsx",
      import.meta.url,
    ),
    "utf8",
  );
  assert.ok(page.includes("autoAllowed.current !== videoId"));
  assert.ok(page.includes("autoAttempts.current >= 4"));
  assert.ok(page.includes("failureSince.current < 12000"));
  assert.ok(page.includes("window.clearInterval(timer)"));
  const finish = page.slice(
    page.indexOf("  const finish ="),
    page.indexOf("  const abort ="),
  );
  assert.ok(
    finish.indexOf("autoAllowed.current = null") <
      finish.indexOf('command(videoId, "mediamtx_finish")'),
  );
});

test("YouTube health verifies exact broadcast and stream, returning only status", async () => {
  const calls = [];
  const health = await inspectYoutubeMediaHealth(
    "test-token",
    "video-test",
    "stream-test",
    async (url, options) => {
      const parsed = new URL(url);
      calls.push(parsed.pathname);
      assert.equal(options.method, undefined);
      const id = parsed.searchParams.get("id");
      return {
        ok: true,
        json: async () => ({
          items: [
            id === "video-test"
              ? {
                  id,
                  contentDetails: { boundStreamId: "stream-test" },
                  status: { lifeCycleStatus: "live" },
                }
              : {
                  id,
                  status: {
                    streamStatus: "active",
                    healthStatus: { status: "good", configurationIssues: [] },
                  },
                  cdn: { ingestionInfo: { streamName: "secret" } },
                },
          ],
        }),
      };
    },
  );
  assert.equal(calls.length, 2);
  assert.deepEqual(health, {
    youtubeBroadcast: "live",
    youtubeSignal: "active",
    youtubeHealth: "good",
  });
});

test("YouTube health fails closed for a mismatched broadcast binding", async () => {
  let calls = 0;
  const health = await inspectYoutubeMediaHealth(
    "test-token",
    "video-test",
    "stream-test",
    async () => {
      calls++;
      return {
        ok: true,
        json: async () => ({
          items: [
            {
              id: "video-test",
              contentDetails: { boundStreamId: "other-stream" },
              status: { lifeCycleStatus: "live" },
            },
          ],
        }),
      };
    },
  );
  assert.equal(calls, 1);
  assert.deepEqual(health, {
    youtubeBroadcast: "unknown",
    youtubeSignal: "unknown",
    youtubeHealth: "unknown",
  });
});

test("YouTube health reports provider failure as unknown, not stopped", async () => {
  const health = await inspectYoutubeMediaHealth(
    "test-token",
    "video-test",
    "stream-test",
    async () => {
      throw new Error("private provider failure");
    },
  );
  assert.deepEqual(health, {
    youtubeBroadcast: "unknown",
    youtubeSignal: "unknown",
    youtubeHealth: "unknown",
  });
});
