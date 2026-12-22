import assert from "node:assert/strict";
import test from "node:test";
import {
  buildLicencePrintHtml,
  licenceExportRows,
} from "../.test-dist/src/features/admin/members/domain/licencePrint.js";

const request = (overrides = {}) => ({
  seasonId: "season",
  status: "ready_for_review",
  paymentStatus: "paid",
  firstName: "Élodie",
  lastName: "Zubia",
  licenceNumber: "001234",
  ...overrides,
});

const requests = [
  request({ status: "approved", lastName: "Zubia" }),
  request({ status: "licensed", lastName: "Arnaud", firstName: "Zoé" }),
  request({ status: "licensed", lastName: "Arnaud", firstName: "Ana" }),
  request({ status: "pending_documents", licenceNumber: null }),
  request({ status: "document_rejected", lastName: "Bernet" }),
  request({ status: "ready_for_review", lastName: "Camus" }),
  request({ status: "pending_payment", paymentStatus: "pending" }),
  request({ status: "approved", paymentStatus: "refunded" }),
  request({ status: "licensed", paymentStatus: null }),
  request({ status: "cancelled" }),
  request({ status: "approved", seasonId: "other-season" }),
];

test("exports only paid, validated requests for the selected season", () => {
  assert.deepEqual(licenceExportRows(requests, "season", "validated"), [
    { lastName: "Arnaud", firstName: "Ana", licenceNumber: "001234" },
    { lastName: "Arnaud", firstName: "Zoé", licenceNumber: "001234" },
    { lastName: "Zubia", firstName: "Élodie", licenceNumber: "001234" },
  ]);
});

test("exports only paid, not-yet-validated requests for the selected season", () => {
  assert.deepEqual(licenceExportRows(requests, "season", "paid_only"), [
    { lastName: "Bernet", firstName: "Élodie", licenceNumber: "001234" },
    { lastName: "Camus", firstName: "Élodie", licenceNumber: "001234" },
    { lastName: "Zubia", firstName: "Élodie", licenceNumber: "Non attribué" },
  ]);
});

const input = {
  clubName: "Club & Pelote",
  seasonName: "2027",
  seasonId: "season",
  kind: "paid_only",
  generatedAt: new Date("2026-12-22T09:00:00Z"),
};

test("prints only the needed identity fields and escapes HTML", () => {
  const html = buildLicencePrintHtml({
    ...input,
    requests: [
      request({
        lastName: "<img src=x onerror=alert(1)>",
        firstName: "D’Œuvre",
        licenceNumber: "000012",
        email: "private@example.test",
        documentPath: "private-document",
      }),
    ],
  });
  assert.match(html, /Licences payées non validées/);
  assert.match(html, /Saison : 2027/);
  assert.match(html, /Club &amp; Pelote/);
  assert.match(html, /1 dossier\(s\)/);
  assert.match(html, /&lt;img src=x onerror=alert\(1\)&gt;/);
  assert.match(html, /D’Œuvre/);
  assert.match(html, /000012/);
  assert.doesNotMatch(html, /<img|private@example|private-document/);
  assert.match(html, /<th scope="col">Numéro de licence<\/th>/);
});

test("prints a clear empty report and repeats headers when paginating", () => {
  const html = buildLicencePrintHtml({
    ...input,
    kind: "validated",
    requests: [],
  });
  assert.match(html, /Licences payées et validées/);
  assert.match(html, /0 dossier\(s\)/);
  assert.match(html, /Aucun dossier correspondant/);
  assert.match(html, /table-header-group/);
  assert.match(html, /A4 portrait/);
});
