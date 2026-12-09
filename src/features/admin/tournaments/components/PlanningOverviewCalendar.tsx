import { useState, type CSSProperties, type ReactNode } from "react";
import {
  addDaysIso,
  buildWeekDays,
} from "@/features/tournaments/domain/planningCalendar";

export type OverviewMatch = {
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
  new Intl.DateTimeFormat("fr-FR", {
    weekday: "long",
    day: "numeric",
    month: "long",
  }).format(new Date(date + "T12:00:00"));
const dateKey = (date = new Date()) =>
  [
    date.getFullYear(),
    String(date.getMonth() + 1).padStart(2, "0"),
    String(date.getDate()).padStart(2, "0"),
  ].join("-");

export function PlanningOverviewCalendar({
  rows,
  showTournamentFilter = true,
  extraFilters,
  renderAction,
  simulation = false,
  selectedMatchId,
  onSelectMatch,
}: {
  rows: OverviewMatch[];
  showTournamentFilter?: boolean;
  extraFilters?: ReactNode;
  renderAction?: (row: OverviewMatch) => ReactNode;
  simulation?: boolean;
  selectedMatchId?: string | null;
  onSelectMatch?: (row: OverviewMatch) => void;
}) {
  const [period, setPeriod] = useState<"day" | "week" | "all">("week");
  const [anchor, setAnchor] = useState("");
  const [tournamentFilter, setTournamentFilter] = useState("all");
  const [resourceFilter, setResourceFilter] = useState("all");
  const [seriesFilter, setSeriesFilter] = useState("all");
  const resources = [...new Set(rows.map((row) => row.installation))].sort();
  const series = [...new Set(rows.map((row) => row.series))].sort();
  const choices = [
    ...new Map(
      rows.map((row) => [row.tournamentId, row.tournamentName]),
    ).entries(),
  ];
  // Use two independent visual channels: tournament header, series body.
  const tournamentPalette = [
    "#2456a0",
    "#8b3c23",
    "#166b53",
    "#753b8d",
    "#8a610b",
  ];
  const seriesPalette = [
    "#2563eb",
    "#a16207",
    "#16834e",
    "#8b5cc7",
    "#d34f76",
    "#00839b",
    "#bb5c24",
    "#475569",
    "#8263b9",
    "#6a853a",
  ];
  const tournamentColors = new Map(
    [...choices]
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([id], index) => [
        id,
        tournamentPalette[index % tournamentPalette.length]!,
      ]),
  );
  const seriesColors = new Map<string, string>();
  for (const [id] of choices) {
    const names = [
      ...new Set(
        rows.filter((row) => row.tournamentId === id).map((row) => row.series),
      ),
    ].sort((a, b) => a.localeCompare(b, "fr", { numeric: true }));
    const original = new Map(
      names.map((name) => [
        name,
        rows
          .find((row) => row.tournamentId === id && row.series === name)
          ?.color?.toLowerCase(),
      ]),
    );
    const uniqueColors = new Set(
      [...original.values()].filter(
        (color): color is string =>
          !!color &&
          /^#[0-9a-f]{6}$/.test(color) &&
          [...original.values()].filter((value) => value === color).length ===
            1,
      ),
    );
    const used = new Set(uniqueColors);
    for (const name of names) {
      const color = original.get(name);
      const chosen =
        color && uniqueColors.has(color)
          ? color
          : (seriesPalette.find((candidate) => !used.has(candidate)) ??
            seriesPalette[names.indexOf(name) % seriesPalette.length]!);
      used.add(chosen);
      seriesColors.set(JSON.stringify([id, name]), chosen);
    }
  }
  const baseDate =
    anchor ||
    rows.find((row) => row.date >= dateKey())?.date ||
    rows[0]?.date ||
    dateKey();
  const days = period === "week" ? buildWeekDays(baseDate) : [baseDate];
  const visible = rows.filter(
    (row) =>
      (period === "all" || days.includes(row.date)) &&
      (tournamentFilter === "all" || row.tournamentId === tournamentFilter) &&
      (resourceFilter === "all" || row.installation === resourceFilter) &&
      (seriesFilter === "all" || row.series === seriesFilter),
  );
  const groups = [...new Set(visible.map((row) => row.date))];

  const renderMatch = (row: OverviewMatch) => {
    const color =
      seriesColors.get(JSON.stringify([row.tournamentId, row.series])) ??
      "#2563eb";
    const content = (
      <>
        <span className="planning-global__tournament">
          {row.tournamentName}
        </span>
        <span className="planning-global__series">
          <i />
          {row.series}
          {row.phase ? " · " + row.phase : ""}
        </span>
        <strong>
          {row.teamA} — {row.teamB}
        </strong>
        <small>
          {row.startsAt} – {row.endsAt} · {row.installation}
        </small>
        <small>
          {simulation
            ? row.state === "published"
              ? "Publié fictivement"
              : "Simulation · provisoire"
            : row.state === "published"
              ? "Publié"
              : "Provisoire · non publié"}
        </small>
      </>
    );
    return (
      <article
        key={row.tournamentId + ":" + row.id}
        className="planning-global__match planning-global__match--coded"
        data-state={row.state}
        data-selected={selectedMatchId === row.id}
        style={
          {
            "--planning-global-series": color,
            "--planning-global-tournament":
              tournamentColors.get(row.tournamentId) ?? "#475569",
          } as CSSProperties
        }
      >
        {onSelectMatch ? (
          <button
            className="planning-global__card-button"
            type="button"
            aria-pressed={selectedMatchId === row.id}
            onClick={() => onSelectMatch(row)}
          >
            {content}
            <span className="planning-global__edit-hint">
              Modifier la programmation
            </span>
          </button>
        ) : (
          <div className="planning-global__card-body">{content}</div>
        )}
        {renderAction?.(row)}
      </article>
    );
  };
  const weekTimes = [...new Set(visible.map((row) => row.startsAt))].sort();

  return (
    <>
      <div
        className="planning-global__legend"
        aria-label="Code couleur des tournois et séries"
      >
        {choices.map(([id, name]) => (
          <div key={id}>
            <strong style={{ backgroundColor: tournamentColors.get(id) }}>
              {name}
            </strong>
            <span>
              {[
                ...new Set(
                  rows
                    .filter((row) => row.tournamentId === id)
                    .map((row) => row.series),
                ),
              ]
                .sort((a, b) => a.localeCompare(b, "fr", { numeric: true }))
                .map((name) => (
                  <span key={name}>
                    <i
                      style={{
                        backgroundColor: seriesColors.get(
                          JSON.stringify([id, name]),
                        ),
                      }}
                    />
                    {name}
                  </span>
                ))}
            </span>
          </div>
        ))}
      </div>
      <div className="planning-global__controls">
        {showTournamentFilter && (
          <label>
            Tournoi
            <select
              value={tournamentFilter}
              onChange={(event) => setTournamentFilter(event.target.value)}
            >
              <option value="all">Tous les tournois</option>
              {choices.map(([id, name]) => (
                <option key={id} value={id}>
                  {name}
                </option>
              ))}
            </select>
          </label>
        )}
        <label>
          Installation
          <select
            value={resourceFilter}
            onChange={(event) => setResourceFilter(event.target.value)}
          >
            <option value="all">Toutes</option>
            {resources.map((name) => (
              <option key={name}>{name}</option>
            ))}
          </select>
        </label>
        <label>
          Série
          <select
            value={seriesFilter}
            onChange={(event) => setSeriesFilter(event.target.value)}
          >
            <option value="all">Toutes</option>
            {series.map((name) => (
              <option key={name}>{name}</option>
            ))}
          </select>
        </label>
        {extraFilters}
      </div>
      <div
        className="planning-workspace-tabs"
        aria-label="Période de consultation"
      >
        {(
          [
            ["day", "Jour"],
            ["week", "Semaine"],
            ["all", "Tout"],
          ] as const
        ).map(([id, label]) => (
          <button
            key={id}
            type="button"
            aria-pressed={period === id}
            onClick={() => setPeriod(id)}
          >
            {label}
          </button>
        ))}
      </div>
      {period !== "all" && (
        <div className="planning-global__navigation">
          <button
            type="button"
            onClick={() =>
              setAnchor(addDaysIso(baseDate, period === "day" ? -1 : -7))
            }
          >
            ←
          </button>
          <label>
            Date
            <input
              type="date"
              value={baseDate}
              onChange={(event) => setAnchor(event.target.value)}
            />
          </label>
          <button
            type="button"
            onClick={() =>
              setAnchor(addDaysIso(baseDate, period === "day" ? 1 : 7))
            }
          >
            →
          </button>
        </div>
      )}
      <p role="status">
        {visible.length} rencontre(s) affichée(s)
        {period === "week"
          ? " · " + dateLabel(days[0]) + " – " + dateLabel(days[6])
          : ""}
        .
      </p>
      {groups.length === 0 && (
        <p>Aucune rencontre enregistrée pour cette sélection.</p>
      )}
      {period === "week" && visible.length > 0 && (
        <div className="planning-global__week-scroll">
          <div className="planning-global__week">
            <div className="planning-global__week-heading">Heure</div>
            {days.map((date) => (
              <div key={date} className="planning-global__week-heading">
                {dateLabel(date)}
              </div>
            ))}
            {weekTimes.map((time) => (
              <div key={time} className="planning-global__week-row">
                <div className="planning-global__week-time">{time}</div>
                {days.map((date) => (
                  <div key={date} className="planning-global__week-cell">
                    {visible
                      .filter(
                        (row) => row.date === date && row.startsAt === time,
                      )
                      .map(renderMatch)}
                  </div>
                ))}
              </div>
            ))}
          </div>
        </div>
      )}
      {period !== "week" &&
        groups.map((date) => (
          <section key={date} className="planning-global__day">
            <h3>{dateLabel(date)}</h3>
            {visible
              .filter((row) => row.date === date)
              .map((row) => renderMatch(row))}
          </section>
        ))}
    </>
  );
}
