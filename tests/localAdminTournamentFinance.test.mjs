import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const page = await readFile(
  new URL(
    "../src/features/admin/tournaments/pages/AdminTournamentTeamsPage.tsx",
    import.meta.url,
  ),
  "utf8",
);

test("le suivi financier utilise le club autorisé en administration locale", () => {
  assert.match(page, /const \{ access \} = useAdminAccess\(\)/);
  assert.match(page, /financeClubId = scopedClubId \?\? access\?\.clubId/);
  assert.match(page, /target_club_id: financeClubId/);
  assert.match(page, /data\?\.tournament\.id !== selectedId/);
  assert.match(page, /data && financeClubId && !loading/);
  assert.match(page, /financeClubId && <th scope="col">Règlement<\/th>/);
  assert.equal(page.match(/clubId=\{financeClubId\}/g)?.length, 2);
});

test("les fonctions historiques gardent leur contexte local ou plateforme", () => {
  assert.match(page, /scopedClubId\s*\? createPlatformTournamentAdminService/);
  assert.match(
    page,
    /adminTournamentTeamService\.get\(selectedId, scopedClubId\)/,
  );
  assert.match(page, /data && !scopedClubId &&/);
});
