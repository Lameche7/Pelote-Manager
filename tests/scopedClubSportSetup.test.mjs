import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import vm from "node:vm";
import ts from "typescript";

const read = (path) =>
  readFileSync(new URL("../" + path, import.meta.url), "utf8");

test("un club Tournois neuf voit saisons et import avant son premier tournoi", () => {
  const routes = read("src/shared/config/routes.ts");
  const source = read("src/features/admin/config/useTournamentNavigation.ts");
  const gate = read("src/features/admin/config/clubModuleNavigation.ts");
  const compile = (code) =>
    ts.transpileModule(code, {
      compilerOptions: { module: ts.ModuleKind.CommonJS },
    }).outputText;
  const exported = {};
  vm.runInNewContext(compile(routes), { exports: exported });
  const ROUTES = exported.ROUTES;
  const modules = {
    tournaments: true,
    tournamentPlanning: false,
    reservations: false,
    licences: false,
    championships: false,
  };
  const nav = {};
  vm.runInNewContext(
    compile(
      source.slice(
        source.indexOf("export function isProgressiveAdminLinkVisible"),
      ),
    ),
    { ROUTES, exports: nav },
  );
  const route = {};
  vm.runInNewContext(
    compile(gate.slice(gate.indexOf("export function isAdminRouteEnabled"))),
    { ROUTES, exports: route },
  );
  for (const path of [ROUTES.adminClubSeasons, ROUTES.adminTournamentImport]) {
    assert.equal(nav.isProgressiveAdminLinkVisible(path, modules, false), true);
    assert.equal(route.isAdminRouteEnabled(path, modules), true);
    assert.equal(
      route.isAdminRouteEnabled(path, { ...modules, tournaments: false }),
      false,
    );
  }
  assert.equal(
    nav.isProgressiveAdminLinkVisible(
      ROUTES.adminTournamentTeams,
      modules,
      false,
    ),
    false,
  );
});

test("l'administration inter-clubs transmet explicitement le club au parcours Errebot", () => {
  const page = read("src/features/platform/components/PlatformScopedAdmin.tsx");
  const service = read(
    "src/features/admin/tournaments/services/errebotImportService.ts",
  );
  assert.match(
    page,
    /<AdminTournamentImportPage[\s\S]*?scopedClubId=\{club.id\}/,
  );
  assert.match(
    page,
    /<ClubSeasonsPage key=\{club.id\} scopedClubId=\{club.id\}/,
  );
  assert.match(service, /platform_admin_import_errebot_tournament_configured/);
  assert.match(service, /target_club_id: scopedClubId/);
});
