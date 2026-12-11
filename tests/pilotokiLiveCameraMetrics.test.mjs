import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";
import ts from "typescript";

const source = readFileSync(
  new URL(
    "../src/features/admin/live/pages/liveCameraMetrics.ts",
    import.meta.url,
  ),
  "utf8",
);
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS },
}).outputText;
const exports = {};
runInNewContext(compiled, { exports });
const { measureVideo } = exports;

test("measures video bitrate and frame rate from actual counter deltas", () => {
  const previous = {
    id: "video",
    timestamp: 1000,
    bytesSent: 500000,
    framesEncoded: 30,
  };
  const result = measureVideo(
    {
      id: "video",
      timestamp: 4000,
      bytesSent: 3500000,
      framesEncoded: 210,
      frameWidth: 1920,
      frameHeight: 1080,
    },
    previous,
  );
  assert.equal(result.width, 1920);
  assert.equal(result.height, 1080);
  assert.equal(result.fps, 60);
  assert.equal(result.mbps, 8);
});

test("unknown, reset or changed counters never fabricate a bitrate", () => {
  const previous = {
    id: "video",
    timestamp: 1000,
    bytesSent: 1000,
    framesEncoded: 100,
  };
  for (const sample of [
    { id: "other", timestamp: 4000, bytesSent: 2000, framesEncoded: 200 },
    { id: "video", timestamp: 4000, bytesSent: 10, framesEncoded: 5 },
    { id: "video", timestamp: 1000, bytesSent: 2000, framesEncoded: 200 },
  ]) {
    const result = measureVideo(sample, previous);
    assert.equal(result.mbps, null);
    assert.equal(result.fps, null);
  }
  const missing = measureVideo({ id: "video", timestamp: 5000 });
  assert.equal(missing.width, null);
  assert.equal(missing.height, null);
  assert.equal(missing.fps, null);
  assert.equal(missing.mbps, null);
});

test("reports actual zero throughput rather than substituting target quality", () => {
  const previous = { id: "v", timestamp: 1000, bytesSent: 100 };
  const result = measureVideo(
    {
      ...previous,
      timestamp: 4000,
      framesPerSecond: 0,
    },
    previous,
  );
  assert.equal(result.mbps, 0);
  assert.equal(result.fps, 0);
});
