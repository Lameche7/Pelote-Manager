// Compare the captured remote version lists with the checked-out repository.
// This is an inventory, not migration repair or an authorization to deploy.
import assert from "node:assert/strict";
import { readFileSync, readdirSync, writeFileSync } from "node:fs";

const snapshot = JSON.parse(
  readFileSync(
    new URL(
      "../supabase/onboarding/hosted-migration-versions.json",
      import.meta.url,
    ),
    "utf8",
  ),
);
const inventories = {};
for (const [scope, relative] of [
  ["business", "../supabase/migrations/"],
  ["platform", "../supabase/platform/migrations/"],
]) {
  const local = readdirSync(new URL(relative, import.meta.url))
    .filter((name) => /^\d{14}_.+\.sql$/.test(name))
    .map((name) => name.slice(0, 14))
    .sort();
  const remote = snapshot[scope];
  assert.ok(local.length > 0 && remote.length > 0);
  assert.equal(new Set(remote).size, remote.length);
  assert.ok(remote.every((v) => /^\d{14}$/.test(v)));
  const localSet = new Set(local);
  const remoteSet = new Set(remote);
  const latest = remote.toSorted().at(-1);
  inventories[scope] = {
    localCount: local.length,
    recordedCount: remote.length,
    duplicateLocalVersions: [...localSet].filter(
      (version) => local.filter((v) => v === version).length > 1,
    ),
    unrecordedBeforeOrAtLatest: [...localSet].filter(
      (version) => !remoteSet.has(version) && version <= latest,
    ),
    unrecordedAfterLatest: [...localSet].filter(
      (version) => !remoteSet.has(version) && version > latest,
    ),
    recordedWithoutMatchingFilename: remote.filter(
      (version) => !localSet.has(version),
    ),
  };
}
assert.ok(process.argv[2], "Specify an inventory output file");
const report = {
  capturedOn: snapshot.capturedOn,
  reviewOnly: true,
  warning:
    "Version names alone do not prove schema equivalence. Do not repair or replay migrations from this report.",
  inventories,
};
writeFileSync(process.argv[2], JSON.stringify(report, null, 2) + "\n");
for (const [scope, inventory] of Object.entries(inventories)) {
  console.log(
    scope,
    "local:",
    inventory.localCount,
    "recorded:",
    inventory.recordedCount,
    "unrecorded before latest:",
    inventory.unrecordedBeforeOrAtLatest.length,
    "unrecorded after latest:",
    inventory.unrecordedAfterLatest.length,
    "recorded without filename:",
    inventory.recordedWithoutMatchingFilename.length,
  );
}
