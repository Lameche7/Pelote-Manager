import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

const read = (path) => readFileSync(path, "utf8");

test("le Super Admin ouvre la page Licences existante avec le club explicite", () => {
  const scoped = read(
    "src/features/platform/components/PlatformScopedAdmin.tsx",
  );
  const page = read("src/features/admin/members/pages/AdminLicencesPage.tsx");
  const service = read("src/features/licences/services/licenceService.ts");
  assert.match(scoped, /path === ROUTES\.adminLicences && modules\.licences/);
  assert.match(
    scoped,
    /scopedClub=\{\{\s*clubId: club\.id,\s*clubName: club\.name\s*\}\}/,
  );
  assert.match(page, /getAdminSettings\(scopedClubId\)/);
  assert.match(page, /listAdminRequests\(scopedClubId\)/);
  assert.match(page, /settings\.clubId !== access\.clubId/);
  for (const action of [
    "get_licence_settings",
    "list_licence_requests",
    "get_licence_campaign_summary",
    "save_licence_campaign",
    "review_licence_request",
    "attach_licence_document",
  ]) {
    assert.ok(service.includes("platform_admin_" + action));
  }
});

test("l'inventaire compare les écrans locaux activés à ceux accessibles en Super Admin", () => {
  const dashboard = read(
    "src/features/platform/components/PlatformScopedDashboard.tsx",
  );
  assert.match(dashboard, /adminNavigation/);
  assert.match(dashboard, /isAdminRouteEnabled\(child\.to, modules\)/);
  assert.match(dashboard, /!available\.has\(child\.to\)/);
  assert.match(dashboard, /encore réservés à\s+l’administration locale/);
});

test("la liste des licenciés interclubs isole les requêtes et désactive les mutations locales", () => {
  const scoped = read(
    "src/features/platform/components/PlatformScopedAdmin.tsx",
  );
  const page = read("src/features/admin/members/pages/AdminMembersPage.tsx");
  const hooks = read("src/features/admin/members/hooks/useAdminMembers.ts");
  assert.match(scoped, /path === ROUTES\.adminMembers && modules\.licences/);
  assert.match(page, /useAdminMembers\(filters, scopedClubId\)/);
  assert.match(page, /showForm && !scopedClubId/);
  assert.match(hooks, /"scoped", scopedClubId, filters/);
});
