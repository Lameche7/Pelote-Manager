import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { runInNewContext } from "node:vm";
import { createElement, useState } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import ts from "typescript";

const require = createRequire(import.meta.url);
const { chromium } = require(process.env.PLAYWRIGHT_MODULE || "playwright");
const sourcePath = "src/features/licences/pages/LicenceReadPage.tsx";
const source = readFileSync(sourcePath, "utf8");
const { outputText } = ts.transpileModule(source, {
  compilerOptions: {
    jsx: ts.JsxEmit.ReactJSX,
    target: ts.ScriptTarget.ES2022,
    module: ts.ModuleKind.CommonJS,
  },
});

const baseRow = {
  firstName: "Mathieu",
  lastName: "DUPONT",
  licenceNumber: "0123456",
  type: "renewal",
  started: false,
  paid: false,
  documentStatus: "not_recorded",
  registered: false,
};
const rows = [
  baseRow,
  {
    ...baseRow,
    lastName: "DE LA FONTAINE",
    firstName: "Anne-Sophie",
    started: true,
    paid: true,
    documentStatus: "received",
    registered: true,
  },
  {
    ...baseRow,
    lastName: "MARTIN",
    firstName: "Élodie",
    licenceNumber: null,
    type: "first_application",
    started: true,
    paid: true,
    documentStatus: "missing",
  },
  {
    ...baseRow,
    lastName: "NOMTRÈSLONGSANSCOUPURETEST",
    firstName: "Alexandre-Jean",
    licenceNumber: null,
    type: "unknown",
    started: true,
    documentStatus: "rejected",
  },
];
const access = [
  {
    clubId: "club-test",
    clubName: "Club de démonstration",
    seasons: [{ id: "saison-test", name: "2027" }],
  },
];

// Render the real read-only React component with synthetic data, without any
// network calls, credentials, or live club records.
const overrides = {
  react: { useState },
  "@tanstack/react-query": { useQuery: () => ({ data: rows }) },
  "@/shared/hooks/useAuth": { useAuth: () => ({ user: { id: "test" } }) },
  "@/features/user-space/components/UserSpaceShell": {
    UserSpaceShell: ({ children }) => children,
  },
  "../services/licenceReadService": { licenceReadService: {} },
  "../services/useLicenceReadAccess": {
    useLicenceReadAccess: () => ({ access }),
  },
  "./LicenceReadPage.css": {},
};
const exports = {};
runInNewContext(outputText, {
  exports,
  require: (name) =>
    Object.hasOwn(overrides, name) ? overrides[name] : require(name),
});
const content = renderToStaticMarkup(
  createElement(exports.LicenceReadView, { access, preview: true }),
);
const styles = [
  "src/index.css",
  "src/features/admin/members/pages/AdminLicencesPage.css",
  "src/features/user-space/components/UserSpaceShell.css",
  "src/features/licences/pages/LicenceReadPage.css",
]
  .map((path) => readFileSync(path, "utf8"))
  .join("\n");

function html(mode, container = 1200) {
  const inner =
    mode === "reader"
      ? `<div class="user-space-shell"><div class="user-space-shell__content">${content}</div></div>`
      : `<main class="admin-licences" style="padding:12px;max-width:${container}px;margin:auto"><section class="admin-licences__panel admin-licences__panel--reader-preview"><p>Aperçu de la vue du lecteur, sans attribution de droit supplémentaire.</p>${content}</section></main>`;
  return `<!doctype html><html lang="fr"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><style>${styles}</style><body>${inner}</body></html>`;
}

const browser = await chromium.launch({
  headless: true,
  executablePath: process.env.CHROME_BIN || undefined,
  args: ["--no-sandbox"],
});
try {
  const page = await browser.newPage();
  for (const [mode, viewport, container] of [
    ["admin", 320],
    ["admin", 360],
    ["admin", 390],
    ["reader", 320],
    ["reader", 390],
    ["admin", 768],
    ["admin", 1024],
    ["admin", 1440],
    ["admin", 1440, 690],
    ["reader", 1440],
  ]) {
    await page.setViewportSize({ width: viewport, height: 920 });
    await page.setContent(html(mode, container));
    const metrics = await page.evaluate(() => {
      const view = document.querySelector(".licence-read");
      const isVisible = (selector) =>
        getComputedStyle(document.querySelector(selector)).display !== "none";
      const visibleNodes = [
        ...view.querySelectorAll(
          ".licence-read__card,.licence-read__facts > div,.licence-read__state,.licence-read__filters input,.licence-read__filters select,.licence-read__mobile-filter select",
        ),
      ].filter((el) => el.getClientRects().length);
      return {
        container: view.getBoundingClientRect().width,
        table: isVisible(".licence-read__table"),
        cards: isVisible(".licence-read__cards"),
        mobileFilter: isVisible(".licence-read__mobile-filter"),
        pageOverflow: document.documentElement.scrollWidth > innerWidth + 1,
        clipped: visibleNodes
          .filter((el) => el.scrollWidth > el.clientWidth + 1)
          .map((el) => el.className + ": " + el.textContent),
        cardHeight: document
          .querySelector(".licence-read__card")
          .getBoundingClientRect().height,
      };
    });
    const desktop = metrics.container >= 800;
    assert.equal(metrics.table, desktop);
    assert.equal(metrics.cards, !desktop);
    assert.equal(metrics.mobileFilter, !desktop);
    assert.equal(metrics.pageOverflow, false);
    assert.deepEqual(metrics.clipped, []);
    if (!desktop) {
      assert.ok(metrics.cardHeight < 250, "La fiche est trop haute");
      assert.equal(
        await page.locator(".licence-read__card:visible").count(),
        rows.length,
      );
    } else {
      assert.equal(
        await page.locator(".licence-read__table tbody tr:visible").count(),
        rows.length,
      );
    }
    console.log(JSON.stringify({ mode, viewport, ...metrics }));
  }
} finally {
  await browser.close();
}
