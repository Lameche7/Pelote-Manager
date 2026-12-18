export type PrintShift = {
  id: string;
  post: string;
  starts_at: string;
  ends_at: string;
  team_name: string | null;
  required_count: number;
  members: string[];
  calendar_changed: boolean;
  needs_review: boolean;
};
export type PrintGap = {
  starts_at: string;
  ends_at: string;
  match_count: number;
};
export type PrintReferee = {
  match_id: string;
  resource_id: string;
  resource_name: string | null;
  starts_at: string;
  ends_at: string;
  referee_name: string | null;
  status: "covered" | "uncovered" | "ambiguous" | "finished";
};
export type PrintSnapshot = {
  club_name: string;
  event_title: string;
  generated_at: string;
  published_at: string | null;
  shifts: PrintShift[];
  gaps: PrintGap[];
  official_referees: PrintReferee[] | null;
};
export type PrintFilters = {
  day: string;
  post: string;
  includeFinished: boolean;
  official: boolean;
};

const zone = "Europe/Paris";
const dayFormatter = new Intl.DateTimeFormat("fr-CA", {
  timeZone: zone,
  year: "numeric",
  month: "2-digit",
  day: "2-digit",
});
const fullDayFormatter = new Intl.DateTimeFormat("fr-FR", {
  timeZone: zone,
  dateStyle: "full",
});
const shortDate = new Intl.DateTimeFormat("fr-FR", {
  timeZone: zone,
  day: "2-digit",
  month: "2-digit",
});
const timeFormatter = new Intl.DateTimeFormat("fr-FR", {
  timeZone: zone,
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
});
const stampFormatter = new Intl.DateTimeFormat("fr-FR", {
  timeZone: zone,
  dateStyle: "short",
  timeStyle: "short",
});
const collator = new Intl.Collator("fr", { sensitivity: "base" });

export function postKey(value: string) {
  return value.trim().toLocaleLowerCase("fr");
}
export function localDay(value: string) {
  const parts = dayFormatter.formatToParts(new Date(value));
  const get = (type: string) => parts.find((part) => part.type === type)?.value;
  return `${get("year")}-${get("month")}-${get("day")}`;
}
export function formatPrintDay(day: string) {
  return fullDayFormatter.format(new Date(`${day}T12:00:00Z`));
}
export function formatPrintStamp(value: string) {
  return stampFormatter.format(new Date(value));
}
export function formatPrintInterval(starts: string, ends: string) {
  const start = timeFormatter.format(new Date(starts));
  const end = timeFormatter.format(new Date(ends));
  return localDay(starts) === localDay(ends)
    ? `${start} – ${end}`
    : `${start} – ${end} (${shortDate.format(new Date(ends))})`;
}

function active(
  snapshot: PrintSnapshot,
  end: string,
  includeFinished: boolean,
) {
  return includeFinished || Date.parse(end) > Date.parse(snapshot.generated_at);
}

export function printOptions(
  snapshot: PrintSnapshot,
  includeFinished: boolean,
) {
  const shifts = snapshot.shifts.filter((s) =>
    active(snapshot, s.ends_at, includeFinished),
  );
  const refs = (snapshot.official_referees ?? []).filter((r) =>
    active(snapshot, r.ends_at, includeFinished),
  );
  const posts = new Map<string, string>();
  for (const shift of shifts) posts.set(postKey(shift.post), shift.post);
  if (refs.length && !posts.has("arbitrage"))
    posts.set("arbitrage", "Arbitrage");
  return {
    days: [
      ...new Set(
        [...shifts, ...snapshot.gaps, ...refs].map((s) =>
          localDay(s.starts_at),
        ),
      ),
    ].sort(),
    posts: [...posts].sort((a, b) => collator.compare(a[1], b[1])),
  };
}

export type PrintDay = {
  day: string;
  shifts: PrintShift[];
  gaps: PrintGap[];
  referees: PrintReferee[];
};

export function filteredPrintDays(
  snapshot: PrintSnapshot,
  filters: PrintFilters,
): PrintDay[] {
  const map = new Map<string, PrintDay>();
  const onDay = (starts: string) =>
    !filters.day || localDay(starts) === filters.day;
  const get = (starts: string) => {
    const day = localDay(starts);
    let entry = map.get(day);
    if (!entry) {
      entry = { day, shifts: [], gaps: [], referees: [] };
      map.set(day, entry);
    }
    return entry;
  };
  if (!snapshot.published_at) return [];
  for (const s of snapshot.shifts) {
    if (
      onDay(s.starts_at) &&
      active(snapshot, s.ends_at, filters.includeFinished) &&
      (!filters.post || postKey(s.post) === filters.post)
    )
      get(s.starts_at).shifts.push(s);
  }
  for (const g of snapshot.gaps) {
    if (onDay(g.starts_at)) get(g.starts_at).gaps.push(g);
  }
  if (filters.official && (!filters.post || filters.post === "arbitrage")) {
    for (const r of snapshot.official_referees ?? []) {
      if (
        onDay(r.starts_at) &&
        active(snapshot, r.ends_at, filters.includeFinished)
      )
        get(r.starts_at).referees.push(r);
    }
  }
  const timeSort = (a: { starts_at: string }, b: { starts_at: string }) =>
    Date.parse(a.starts_at) - Date.parse(b.starts_at);
  return [...map.values()]
    .sort((a, b) => a.day.localeCompare(b.day))
    .map((d) => ({
      ...d,
      shifts: d.shifts.sort(
        (a, b) =>
          timeSort(a, b) ||
          collator.compare(a.post, b.post) ||
          a.id.localeCompare(b.id),
      ),
      gaps: d.gaps.sort(timeSort),
      referees: d.referees.sort(
        (a, b) =>
          timeSort(a, b) ||
          collator.compare(a.resource_name ?? "", b.resource_name ?? "") ||
          a.match_id.localeCompare(b.match_id),
      ),
    }));
}

export function shiftWarnings(shift: PrintShift) {
  const missing = Math.max(0, shift.required_count - shift.members.length);
  const warnings: string[] = [];
  if (missing) warnings.push(`${missing} poste(s) à pourvoir`);
  if (shift.calendar_changed)
    warnings.push("Horaire à vérifier (calendrier modifié)");
  if (shift.needs_review && !missing)
    warnings.push("Conflit, disponibilité ou habilitation à vérifier");
  if (shift.needs_review && missing) warnings.push("Affectation à vérifier");
  return warnings;
}

export const refereeLabels: Record<PrintReferee["status"], string> = {
  covered: "Couvert",
  uncovered: "À pourvoir",
  ambiguous: "Créneau à vérifier",
  finished: "Résultat enregistré",
};

function escapeHtml(value: string | number | null) {
  return String(value ?? "").replace(
    /[&<>"']/g,
    (char) =>
      ({
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
        '"': "&quot;",
        "'": "&#39;",
      })[char] ?? char,
  );
}

// All club-, event-, profile- and role-provided values are text, never markup.
// The standalone document contains no network requests, inline scripts or IDs
// of volunteer accounts. The calling page attaches the native print action.
export function buildVolunteerPrintHtml(
  snapshot: PrintSnapshot,
  filters: PrintFilters,
) {
  const esc = escapeHtml;
  const days = filteredPrintDays(snapshot, filters);
  const post =
    printOptions(snapshot, filters.includeFinished).posts.find(
      ([key]) => key === filters.post,
    )?.[1] ?? filters.post;
  const dayLabel = filters.day
    ? formatPrintDay(filters.day)
    : "Toutes les journées";
  const filterLabel = [
    dayLabel,
    filters.post ? post : "Tous les postes",
    filters.includeFinished
      ? "Permanences terminées incluses"
      : "Permanences en cours et à venir",
  ].join(" · ");
  const sections = days
    .map((d) => {
      const shifts = d.shifts
        .map((s) => {
          const warnings = shiftWarnings(s);
          return `<tr><td class="interval">${esc(formatPrintInterval(s.starts_at, s.ends_at))}</td><td>${esc(s.post)}</td><td>${esc(s.team_name || "—")}</td><td>${esc(s.members.join(", ") || "Aucun bénévole affecté")}</td><td>${esc(`${s.members.length}/${s.required_count}`)}${warnings.length ? `<div class="warning">${warnings.map(esc).join(" · ")}</div>` : ""}</td></tr>`;
        })
        .join("");
      const gaps = d.gaps
        .map(
          (g) =>
            `<li><strong>${esc(formatPrintInterval(g.starts_at, g.ends_at))}</strong> · ${esc(g.match_count)} partie(s) — permanence sans planning publié</li>`,
        )
        .join("");
      const refs = d.referees
        .map(
          (r) =>
            `<tr><td class="interval">${esc(formatPrintInterval(r.starts_at, r.ends_at))}</td><td>${esc(r.resource_name || "Installation")}</td><td>${esc(r.referee_name || "—")}</td><td class="${r.status === "uncovered" || r.status === "ambiguous" ? "warning" : ""}">${esc(refereeLabels[r.status] ?? "À vérifier")}</td></tr>`,
        )
        .join("");
      return `<section class="day"><p class="day-meta"><strong>${esc(snapshot.club_name)} · ${esc(snapshot.event_title)}</strong> — Édité le ${esc(formatPrintStamp(snapshot.generated_at))}</p><h2>${esc(formatPrintDay(d.day))}</h2>
      ${shifts ? `<table><thead><tr><th>Horaire</th><th>Poste</th><th>Équipe</th><th>Bénévoles affectés</th><th>Couverture</th></tr></thead><tbody>${shifts}</tbody></table>` : ""}
      ${gaps ? `<div class="gap"><h3>Permanences à couvrir</h3><ul>${gaps}</ul></div>` : ""}
      ${refs ? `<h3>Arbitrages officiels</h3><table><thead><tr><th>Horaire</th><th>Installation</th><th>Arbitre</th><th>État</th></tr></thead><tbody>${refs}</tbody></table>` : ""}
    </section>`;
    })
    .join("");
  const heading = `Planning bénévoles – ${snapshot.event_title}`;
  return `<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${esc(heading)}</title>
<style>
@page { size: A4 landscape; margin: 12mm; }
* { box-sizing: border-box; }
body { margin: 0 auto; padding: 22px; max-width: 1200px; font: 14px/1.35 system-ui, sans-serif; color: #17243b; background: white; }
header { border-bottom: 2px solid #163b62; padding-bottom: 12px; }
h1 { margin: 4px 0; font-size: 24px; }
h2 { font-size: 18px; margin: 18px 0 8px; text-transform: capitalize; }
h3 { font-size: 15px; margin: 14px 0 6px; }
p { margin: 4px 0; }
.meta { color: #45566b; font-size: 12px; }
.day-meta { display: none; }
table { width: 100%; border-collapse: collapse; table-layout: auto; margin: 8px 0; }
th, td { padding: 7px; border: 1px solid #aeb9c4; text-align: left; vertical-align: top; overflow-wrap: anywhere; }
th { background: #e8eef5; font-weight: 700; }
.interval { white-space: nowrap; }
.warning, .gap { color: #863f05; font-weight: 600; }
.gap ul { margin: 4px 0; padding-left: 20px; }
.toolbar { padding: 12px 0; display: flex; gap: 12px; flex-wrap: wrap; align-items: center; }
button { padding: 10px 14px; background: #194774; color: white; font: inherit; border: 0; border-radius: 6px; cursor: pointer; }
@media screen and (max-width: 650px) { body { padding: 12px; } th, td { padding: 4px; font-size: 12px; } .interval { white-space: normal; } }
@media print { body { margin: 0; padding: 0; max-width: none; font-size: 10.5pt; } .toolbar { display: none; } thead { display: table-header-group; } tr, .gap li { break-inside: avoid; } h2, h3 { break-after: avoid; } .day + .day { break-before: page; } .day + .day .day-meta { display: block; color: #45566b; font-size: 10pt; } th { print-color-adjust: exact; -webkit-print-color-adjust: exact; } }
</style></head><body>
<div class="toolbar"><button id="volunteer-print-button" type="button">Imprimer / Enregistrer en PDF</button><span>Choisissez « Enregistrer au format PDF » dans la boîte d’impression de votre navigateur.</span></div>
<header><p><strong>${esc(snapshot.club_name)}</strong></p><h1>${esc(heading)}</h1><p>${esc(filterLabel)}</p><p class="meta">Édité le ${esc(formatPrintStamp(snapshot.generated_at))} · Dernière publication : ${snapshot.published_at ? esc(formatPrintStamp(snapshot.published_at)) : "Aucune"}</p><p class="meta">Document instantané : vérifier les modifications ultérieures dans Pilotoki.</p></header>
${sections || "<p>Aucune permanence publiée correspondant aux filtres.</p>"}
</body></html>`;
}
