import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import ts from "typescript";

const read = (path) => readFile(new URL(`../${path}`, import.meta.url), "utf8");

const compiled = ts.transpileModule(
  await read("src/features/auth/domain/registrationClubCopy.ts"),
  {
    compilerOptions: {
      module: ts.ModuleKind.ESNext,
      target: ts.ScriptTarget.ES2022,
    },
  },
).outputText;
const { buildRegistrationClubCopy } = await import(
  "data:text/javascript;charset=utf-8," + encodeURIComponent(compiled)
);

test("nomme explicitement le club à l'inscription", () => {
  for (const name of [
    "Pelotari Club de Ger",
    "Morlaas Pelotari Club",
    "Pelotaris Club Lourdais",
    "Nouveau club",
  ]) {
    const copy = buildRegistrationClubCopy(name);
    assert.equal(copy.memberTitle, `Avec licence au ${name}`);
    assert.equal(copy.accountTitle, `Sans licence au ${name}`);
    assert.match(copy.memberDescription, /autre club Pilotoki/);
  }
});

test("utilise un libellé générique sans club résolu", () => {
  for (const value of [null, undefined, " "]) {
    const copy = buildRegistrationClubCopy(value);
    assert.match(copy.memberTitle, /licence enregistrée dans Pilotoki/);
    assert.match(copy.accountTitle, /licence enregistrée dans Pilotoki/);
    assert.doesNotMatch(JSON.stringify(copy), /Lourdais/);
  }
});

// prettier-ignore
test("partage le club résolu du bandeau et conserve le contexte public", async () => {
  const [page, layout] = await Promise.all([
    read("src/features/auth/pages/RegisterPage.tsx"),
    read("src/app/layouts/MainLayout.tsx"),
  ]);
  assert.match(layout, /resolvedBrandingSlug === clubSlug \? branding\.name : null/);
  assert.match(layout, /<Outlet context=\{outletContext\}/);
  assert.match(page, /buildRegistrationClubCopy\(\s*layout\?\.registrationClubName,?\s*\)/);
  assert.match(page, /\{registrationCopy\.memberTitle\}/);
  assert.match(page, /\{registrationCopy\.accountTitle\}/);
  assert.doesNotMatch(page, /CLUB_CONFIG/);
  for (const route of ["login", "terms", "privacy"]) {
    assert.ok(page.includes("${ROUTES." + route + "}${clubQuery}"));
  }
});

// prettier-ignore
test("finalise le rattachement licence après confirmation", async () => {
  const [provider, finalization] = await Promise.all([
    read("src/app/providers/AuthProvider.tsx"),
    read("src/features/auth/domain/accountProfileFinalization.ts"),
  ]);

  assert.match(provider, /memberService\.finalizePendingRegistration/);
  assert.match(provider, /finalizePendingMemberRegistration/);
  assert.match(finalization, /if \(currentProfile\.memberId\) return currentProfile/);
  assert.match(finalization, /await finalizePendingMemberRegistration\(\)/);
  assert.match(finalization, /getOrCreateProfile\(user\)/);
});
