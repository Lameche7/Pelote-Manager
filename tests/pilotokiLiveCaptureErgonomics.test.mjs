import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const page = readFileSync(
  new URL(
    "../src/features/admin/live/pages/PilotokiLiveMediaCameraPage.tsx",
    import.meta.url,
  ),
  "utf8",
);

test("capture and recovery controls precede diagnostics and final stop", () => {
  const recover = page.indexOf("Récupérer le relais YouTube");
  const health = page.indexOf("<PilotokiLiveHealthPanel");
  const stop = page.indexOf('aria-label="Arrêt de la diffusion"');
  assert.ok(recover >= 0 && health > recover && stop > health);
});

test("capture page departure warns without ending YouTube", () => {
  const link = page.slice(page.lastIndexOf("<Link"));
  assert.match(link, /window\.confirm/);
  assert.match(link, /event\.preventDefault/);
  assert.doesNotMatch(link, /mediamtx_finish|mediamtx_abort/);
});
