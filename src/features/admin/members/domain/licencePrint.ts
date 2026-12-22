export type LicenceExportKind = "validated" | "paid_only";

type LicenceExportRequest = {
  seasonId: string;
  status: string;
  paymentStatus: string | null;
  firstName: string;
  lastName: string;
  licenceNumber: string | null;
};

const titles: Record<LicenceExportKind, string> = {
  validated: "Licences payées et validées",
  paid_only: "Licences payées non validées",
};

export const licenceExportRows = (
  requests: readonly LicenceExportRequest[],
  seasonId: string,
  kind: LicenceExportKind,
) =>
  requests
    .filter((request) => {
      if (
        request.seasonId !== seasonId ||
        request.paymentStatus !== "paid" ||
        request.status === "cancelled"
      )
        return false;
      const validated =
        request.status === "approved" || request.status === "licensed";
      return kind === "validated" ? validated : !validated;
    })
    .sort(
      (a, b) =>
        a.lastName.localeCompare(b.lastName, "fr") ||
        a.firstName.localeCompare(b.firstName, "fr"),
    )
    .map(({ lastName, firstName, licenceNumber }) => ({
      lastName,
      firstName,
      licenceNumber: licenceNumber?.trim() || "Non attribué",
    }));

const escapeHtml = (value: string) =>
  value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");

export function buildLicencePrintHtml({
  clubName,
  seasonName,
  seasonId,
  kind,
  requests,
  generatedAt,
}: {
  clubName: string;
  seasonName: string;
  seasonId: string;
  kind: LicenceExportKind;
  requests: readonly LicenceExportRequest[];
  generatedAt: Date;
}) {
  const title = titles[kind];
  const rows = licenceExportRows(requests, seasonId, kind);
  const stamp = new Intl.DateTimeFormat("fr-FR", {
    dateStyle: "short",
    timeStyle: "short",
    timeZone: "Europe/Paris",
  }).format(generatedAt);
  const body = rows
    .map(
      (row) =>
        `<tr><td>${escapeHtml(row.lastName)}</td><td>${escapeHtml(row.firstName)}</td><td>${escapeHtml(row.licenceNumber)}</td></tr>`,
    )
    .join("");

  return `<!doctype html>
<html lang="fr"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${escapeHtml(title)} - ${escapeHtml(seasonName)} - ${escapeHtml(clubName)}</title>
<style>
@page { size: A4 portrait; margin: 15mm; }
* { box-sizing: border-box; }
body { margin: 24px auto; padding: 0 16px; max-width: 760px; font: 14px/1.45 Arial, sans-serif; color: #172534; background: #fff; }
h1 { margin: 6px 0; font-size: 24px; line-height: 1.2; }
p { margin: 0 0 8px; }
header { margin: 0 0 20px; break-after: avoid; }
.club { font-size: 17px; font-weight: bold; }
.meta { color: #475569; }
.note { font-size: 11px; color: #475569; }
table { width: 100%; border-collapse: collapse; table-layout: fixed; }
th, td { padding: 7px 9px; text-align: left; vertical-align: top; border: 1px solid #cbd5e1; overflow-wrap: anywhere; }
th { background: #e2e8f0; font-weight: bold; }
th:last-child { width: 28%; }
tr:nth-child(even) td { background: #f8fafc; }
.toolbar { padding: 12px 0; margin-bottom: 16px; border-bottom: 1px solid #cbd5e1; display: flex; flex-wrap: wrap; align-items: center; gap: 8px; }
button { font: inherit; padding: 8px 12px; color: #fff; background: #233f5c; border: 0; border-radius: 6px; cursor: pointer; }
@media print {
  body { margin: 0; padding: 0; max-width: none; font-size: 11pt; }
  .toolbar { display: none; }
  thead { display: table-header-group; }
  tr { break-inside: avoid; }
  th, td { print-color-adjust: exact; -webkit-print-color-adjust: exact; }
}
</style></head>
<body>
<div class="toolbar"><button id="licence-print-button" type="button">Imprimer / Enregistrer en PDF</button><span>Choisissez « Enregistrer au format PDF » dans la boîte d’impression.</span></div>
<header>
<p class="club">${escapeHtml(clubName)}</p>
<h1>${escapeHtml(title)}</h1>
<p class="meta">Saison : ${escapeHtml(seasonName)} · Édité le ${escapeHtml(stamp)} · ${rows.length} dossier(s)</p>
<p class="note">Dossiers de la campagne au statut « Payé » dans Pilotoki (simulations éventuelles comprises). Dossiers annulés exclus. Usage administratif.</p>
</header>
<table><thead><tr><th scope="col">Nom</th><th scope="col">Prénom</th><th scope="col">Numéro de licence</th></tr></thead>
<tbody>${body || '<tr><td colspan="3">Aucun dossier correspondant.</td></tr>'}</tbody></table>
</body></html>`;
}
