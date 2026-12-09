import { useEffect, useMemo, useState, type CSSProperties } from "react";
import { Link } from "react-router-dom";
import { ROUTES } from "@/shared/config/routes";
import {
  adminTournamentPlanningService,
  type TournamentPlanningWorkspace,
} from "../services/adminTournamentPlanningService";
import type { TournamentSummary } from "../services/tournamentAdminService";
import type { AdminTournamentResultsWorkspace } from "../services/tournamentResultsAdminService";
import type { PlanningAssignment } from "@/features/tournaments/domain/planningEngine";
import { addDaysIso, buildWeekDays } from "@/features/tournaments/domain/planningCalendar";

type OverviewMatch = {
  id: string;
  tournamentId: string;
  tournamentName: string;
  date: string;
  startsAt: string;
  endsAt: string;
  installation: string;
  series: string;
  teamA: string;
  teamB: string;
  state: "provisional" | "published";
  color?: string;
  phase?: string;
};

const dateLabel = (date: string) =>
  new Intl.DateTimeFormat("fr-FR", { weekday: "long", day: "numeric", month: "long" }).format(new Date(date + "T12:00:00"));
const dateKey = (date = new Date()) =>
  [date.getFullYear(), String(date.getMonth() + 1).padStart(2, "0"), String(date.getDate()).padStart(2, "0")].join("-");

function provisionalRows(workspace: TournamentPlanningWorkspace, assignments: readonly PlanningAssignment[]): OverviewMatch[] {
  const teams = new Map(workspace.teams.map((team) => [team.id, team.label]));
  const matches = new Map(workspace.matches.map((match) => [match.id, match]));
  const slots = new Map(workspace.slots.map((slot) => [slot.id, slot]));
  const series = new Map(workspace.series.map((item) => [item.id, item]));
  return assignments.flatMap((entry) => {
    const match = matches.get(entry.matchId);
    const slot = slots.get(entry.slotId);
    if (!match || !slot) return [];
    return [{
      id: match.id,
      tournamentId: workspace.tournament.id,
      tournamentName: workspace.tournament.name,
      date: slot.date,
      startsAt: slot.startsAt.slice(0, 5),
      endsAt: slot.endsAt.slice(0, 5),
      installation: slot.resourceName,
      series: series.get(match.seriesId)?.name ?? "Série",
      color: series.get(match.seriesId)?.color,
      teamA: teams.get(match.teamAId) ?? "Équipe A",
      teamB: teams.get(match.teamBId) ?? "Équipe B",
      state: "provisional" as const,
    }];
  });
}

export function PlanningGlobalOverview({
  tournaments,
  publishedWorkspaces,
  currentWorkspace,
  currentAssignments,
  currentDirty,
  scopedClubId,
  selectedOnly,
  selectedId,
  resultsPath,
  reportsPath,
  onOpenTournament,
}: {
  tournaments: TournamentSummary[];
  publishedWorkspaces: AdminTournamentResultsWorkspace[];
  currentWorkspace: TournamentPlanningWorkspace | null;
  currentAssignments: PlanningAssignment[];
  currentDirty: boolean;
  scopedClubId?: string;
  selectedOnly: boolean;
  selectedId: string;
  resultsPath: (matchId: string) => string;
  reportsPath: (matchId: string) => string;
  onOpenTournament: (id: string) => void;
}) {
  const [other, setOther] = useState<TournamentPlanningWorkspace[]>([]);
  const [unavailable, setUnavailable] = useState<string[]>([]);
  const [loading, setLoading] = useState(true);
  const [period, setPeriod] = useState<"day" | "week" | "all">("week");
  const [anchor, setAnchor] = useState("");
  const [tournamentFilter, setTournamentFilter] = useState("all");
  const [resourceFilter, setResourceFilter] = useState("all");
  const [seriesFilter, setSeriesFilter] = useState("all");
  const [showHistory, setShowHistory] = useState(false);
  const currentId = currentWorkspace?.tournament.id;

  useEffect(() => {
    let active = true;
    setLoading(true);
    setOther([]);
    setUnavailable([]);
    // Other tournaments are read only. Never prepare or save matches here.
    const toRead = selectedOnly ? [] : tournaments.filter(
      (tournament) => tournament.id !== currentId && tournament.status === "planning_generated",
    );
    Promise.allSettled(toRead.map((tournament) =>
      adminTournamentPlanningService.get(tournament.id, scopedClubId),
    )).then((entries) => {
      if (!active) return;
      setOther(entries.flatMap((entry) => entry.status === "fulfilled" ? [entry.value] : []));
      setUnavailable(entries.flatMap((entry, index) => entry.status === "rejected" ? [toRead[index].name] : []));
      setLoading(false);
    });
    return () => { active = false; };
  }, [tournaments, currentId, scopedClubId, selectedOnly]);

  const official = useMemo(() => publishedWorkspaces.filter((item) =>
    selectedOnly ? item.id === selectedId : showHistory || !["completed", "archived"].includes(item.status),
  ), [publishedWorkspaces, selectedOnly, selectedId, showHistory]);
  const rows = useMemo(() => {
    const saved = other.flatMap((item) => provisionalRows(item, item.planning));
    const local = currentWorkspace && (!selectedOnly || currentWorkspace.tournament.id === selectedId)
      ? provisionalRows(currentWorkspace, currentAssignments)
      : [];
    const published = official.flatMap((item) => item.matches.filter((match) => match.playDate && match.startsAt).map((match): OverviewMatch => ({
      id: match.id, tournamentId: item.id, tournamentName: item.name,
      date: match.playDate, startsAt: match.startsAt, endsAt: match.endsAt,
      installation: match.resourceName, series: match.seriesName,
      teamA: match.teamALabel, teamB: match.teamBLabel,
      state: "published", phase: match.phase === "finals" ? match.finalRound ?? "Phase finale" : "Poules",
    })));
    return [...saved, ...local, ...published].sort((a,b) =>
      a.date.localeCompare(b.date) || a.startsAt.localeCompare(b.startsAt) || a.installation.localeCompare(b.installation),
    );
  }, [other, currentWorkspace, currentAssignments, official, selectedOnly, selectedId]);
  const resources = [...new Set(rows.map((row) => row.installation))].sort();
  const series = [...new Set(rows.map((row) => row.series))].sort();
  const choices = [...new Map(rows.map((row) => [row.tournamentId, row.tournamentName])).entries()];
  const baseDate = anchor || rows.find((row) => row.date >= dateKey())?.date || rows[0]?.date || dateKey();
  const days = period === "week" ? buildWeekDays(baseDate) : [baseDate];
  const visible = rows.filter((row) =>
    (period === "all" || days.includes(row.date)) &&
    (tournamentFilter === "all" || row.tournamentId === tournamentFilter) &&
    (resourceFilter === "all" || row.installation === resourceFilter) &&
    (seriesFilter === "all" || row.series === seriesFilter),
  );
  const groups = [...new Set(visible.map((row) => row.date))];
  const notGenerated = selectedOnly ? [] : tournaments.filter((item) => item.id !== currentId && item.status !== "planning_generated");

  return (
    <section className="admin-card planning-global">
      <header>
        <h2>{selectedOnly ? "Planning publié" : "Vue globale des tournois"}</h2>
        <p>Consultation uniquement. Les plannings publiés et les propositions sont identifiés séparément. Les disponibilités des autres installations ne sont pas déduites des parties affichées.</p>
      </header>
      {loading && <p role="status">Chargement des propositions enregistrées…</p>}
      {unavailable.length > 0 && <p role="alert">Lecture impossible pour : {unavailable.join(", ")}. La vue est partielle.</p>}
      {notGenerated.length > 0 && <p>{notGenerated.map((item) => item.name).join(", ")} : aucun planning enregistré à afficher.</p>}
      {currentWorkspace && currentDirty && <p role="status">Les modifications non enregistrées de {currentWorkspace.tournament.name} sont affichées comme proposition.</p>}
      <div className="planning-global__controls">
        {!selectedOnly && <label>Tournoi<select value={tournamentFilter} onChange={(event) => setTournamentFilter(event.target.value)}><option value="all">Tous les tournois</option>{choices.map(([id,name]) => <option key={id} value={id}>{name}</option>)}</select></label>}
        <label>Installation<select value={resourceFilter} onChange={(event) => setResourceFilter(event.target.value)}><option value="all">Toutes</option>{resources.map((name) => <option key={name}>{name}</option>)}</select></label>
        <label>Série<select value={seriesFilter} onChange={(event) => setSeriesFilter(event.target.value)}><option value="all">Toutes</option>{series.map((name) => <option key={name}>{name}</option>)}</select></label>
        {!selectedOnly && <label><input type="checkbox" checked={showHistory} onChange={(event) => {setShowHistory(event.target.checked);setTournamentFilter("all");setResourceFilter("all");setSeriesFilter("all");}} /> Inclure les tournois terminés et archivés</label>}
      </div>
      <div className="planning-workspace-tabs" aria-label="Période de consultation">
        {([["day","Jour"],["week","Semaine"],["all","Tout"]] as const).map(([id,label]) => <button key={id} type="button" aria-pressed={period === id} onClick={() => setPeriod(id)}>{label}</button>)}
      </div>
      {period !== "all" && <div className="planning-global__navigation">
        <button type="button" onClick={() => setAnchor(addDaysIso(baseDate, period === "day" ? -1 : -7))}>←</button>
        <label>Date<input type="date" value={baseDate} onChange={(event) => setAnchor(event.target.value)} /></label>
        <button type="button" onClick={() => setAnchor(addDaysIso(baseDate, period === "day" ? 1 : 7))}>→</button>
      </div>}
      <p role="status">{visible.length} rencontre(s) affichée(s){period === "week" ? " · " + dateLabel(days[0]) + " – " + dateLabel(days[6]) : ""}.</p>
      {!loading && groups.length === 0 && <p>Aucune rencontre enregistrée pour cette sélection.</p>}
      {groups.map((date) => (
        <section key={date} className="planning-global__day">
          <h3>{dateLabel(date)}</h3>
          {visible.filter((row) => row.date === date).map((row) => (
            <article key={row.tournamentId + ":" + row.id} className="planning-global__match" data-state={row.state} style={row.color && /^#[0-9a-f]{6}$/i.test(row.color) ? ({ "--planning-global-series": row.color } as CSSProperties) : undefined}>
              <div><strong>{row.startsAt} – {row.endsAt}</strong><small>{row.installation}</small></div>
              <div><small>{row.tournamentName} · {row.series}{row.phase ? " · " + row.phase : ""}</small><strong>{row.teamA} — {row.teamB}</strong><small>{row.state === "published" ? "Publié" : "Provisoire · non publié"}</small></div>
              {row.state === "published" ? <div className="planning-global__match-actions"><Link to={resultsPath(row.id)} onClick={(event) => {if (currentDirty && !window.confirm("Les modifications du planning ne sont pas enregistrées. Quitter cet écran ?")) event.preventDefault();}}>Résultat</Link><Link to={reportsPath(row.id)} onClick={(event) => {if (currentDirty && !window.confirm("Les modifications du planning ne sont pas enregistrées. Quitter cet écran ?")) event.preventDefault();}}>Report</Link></div> : <button type="button" onClick={() => onOpenTournament(row.tournamentId)}>Ouvrir le tournoi</button>}
            </article>
          ))}
        </section>
      ))}
    </section>
  );
}
