import { useEffect, useRef, useState } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/infrastructure/supabase/client";
import {
  buildVolunteerPrintHtml,
  filteredPrintDays,
  formatPrintDay,
  formatPrintInterval,
  formatPrintStamp,
  printOptions,
  refereeLabels,
  shiftWarnings,
  type PrintFilters,
  type PrintSnapshot,
} from "./volunteerPrint";

export function VolunteerPublishedPrint({
  actorId,
  clubId,
  eventId,
}: {
  actorId: string;
  clubId: string;
  eventId: string;
}) {
  const client = useQueryClient();
  const queryKey = ["volunteer-planning", actorId, clubId, eventId, "print"];
  const [filters, setFilters] = useState<PrintFilters>({
    day: "",
    post: "",
    includeFinished: false,
    official: true,
  });
  const [preparing, setPreparing] = useState(false);
  const [printError, setPrintError] = useState("");
  const pendingPopup = useRef<Window | null>(null);

  useEffect(() => {
    return () => {
      pendingPopup.current?.close();
      pendingPopup.current = null;
    };
  }, [actorId, clubId, eventId]);

  async function getSnapshot(): Promise<PrintSnapshot> {
    const { data, error } = await supabase.rpc(
      "admin_volunteer_print_snapshot",
      { target_club_id: clubId, target_event_id: eventId },
    );
    if (error) throw new Error(error.message);
    if (
      !data ||
      !Array.isArray(data.shifts) ||
      !Array.isArray(data.gaps) ||
      (data.official_referees !== null &&
        !Array.isArray(data.official_referees)) ||
      typeof data.generated_at !== "string"
    )
      throw new Error("Planning imprimable indisponible.");
    return data as PrintSnapshot;
  }

  const query = useQuery({
    queryKey,
    queryFn: getSnapshot,
    retry: false,
    refetchOnWindowFocus: true,
  });

  async function openPrint() {
    if (
      pendingPopup.current ||
      preparing ||
      query.isFetching ||
      !query.data?.published_at ||
      query.isError
    )
      return;
    setPrintError("");
    // Open synchronously from the click, not after the network round trip:
    // mobile/desktop popup blockers otherwise frequently reject the document.
    const popup = window.open("", "_blank");
    if (!popup || popup.closed) {
      setPrintError(
        "Autorisez les nouvelles fenêtres pour ouvrir le document imprimable.",
      );
      return;
    }
    pendingPopup.current = popup;
    setPreparing(true);
    try {
      popup.opener = null;
      popup.document.title = "Préparation du planning";
      popup.document.body.textContent = "Actualisation du planning publié…";
      // Never print a previously cached roster after a change of access or
      // an approved exchange. The server rechecks the exact club and event.
      const current = await getSnapshot();
      if (pendingPopup.current !== popup) return;
      if (popup.closed) return;
      if (!current.published_at)
        throw new Error("Ce planning n’est plus publié.");
      const html = buildVolunteerPrintHtml(current, filters);
      popup.document.open();
      popup.document.write(html);
      popup.document.close();
      popup.document
        .getElementById("volunteer-print-button")
        ?.addEventListener("click", () => popup.print());
      client.setQueryData(queryKey, current);
      popup.focus();
    } catch (reason) {
      if (pendingPopup.current === popup) {
        popup.close();
        setPrintError(
          reason instanceof Error ? reason.message : "Impression indisponible.",
        );
      }
    } finally {
      if (pendingPopup.current === popup) {
        pendingPopup.current = null;
        setPreparing(false);
      }
    }
  }

  if (query.isPending)
    return <p role="status">Chargement du planning publié…</p>;
  if (query.isError || !query.data)
    return <p role="alert">Planning imprimable indisponible.</p>;
  const snapshot = query.data;
  const options = printOptions(snapshot, filters.includeFinished);
  const days = filteredPrintDays(snapshot, filters);
  return (
    <section className="volunteer-card">
      <h3>Planning bénévole publié</h3>
      <p>
        Dernière publication :{" "}
        {snapshot.published_at
          ? formatPrintStamp(snapshot.published_at)
          : "Aucune"}
        {" · "}Actualisé le {formatPrintStamp(snapshot.generated_at)}
      </p>
      <div className="volunteer-print-filters">
        <label>
          Journée
          <select
            value={filters.day}
            disabled={preparing}
            onChange={(e) => setFilters({ ...filters, day: e.target.value })}
          >
            <option value="">Toutes les journées</option>
            {filters.day && !options.days.includes(filters.day) && (
              <option value={filters.day}>
                {formatPrintDay(filters.day)} (aucune permanence)
              </option>
            )}
            {options.days.map((day) => (
              <option key={day} value={day}>
                {formatPrintDay(day)}
              </option>
            ))}
          </select>
        </label>
        <label>
          Poste
          <select
            value={filters.post}
            disabled={preparing}
            onChange={(e) => setFilters({ ...filters, post: e.target.value })}
          >
            <option value="">Tous les postes</option>
            {filters.post &&
              !options.posts.some(([key]) => key === filters.post) && (
                <option value={filters.post}>
                  {filters.post} (aucune permanence)
                </option>
              )}
            {options.posts.map(([key, label]) => (
              <option key={key} value={key}>
                {label}
              </option>
            ))}
          </select>
        </label>
        <label className="volunteer-print-checkbox">
          <input
            type="checkbox"
            checked={filters.includeFinished}
            disabled={preparing}
            onChange={(e) =>
              setFilters({ ...filters, includeFinished: e.target.checked })
            }
          />
          Inclure les permanences terminées
        </label>
        {snapshot.official_referees !== null && (
          <label className="volunteer-print-checkbox">
            <input
              type="checkbox"
              checked={filters.official}
              disabled={preparing}
              onChange={(e) =>
                setFilters({ ...filters, official: e.target.checked })
              }
            />
            Inclure les arbitrages officiels
          </label>
        )}
      </div>
      <div className="volunteer-print-actions">
        <button
          type="button"
          className="button button--primary"
          disabled={
            !snapshot.published_at ||
            !days.length ||
            preparing ||
            query.isFetching
          }
          onClick={() => void openPrint()}
        >
          {preparing ? "Préparation…" : "Imprimer / Enregistrer en PDF"}
        </button>
        <button
          type="button"
          className="button"
          disabled={preparing || query.isFetching}
          onClick={() => void query.refetch()}
        >
          Actualiser
        </button>
      </div>
      {printError && <p role="alert">{printError}</p>}
      <p className="volunteer-empty">
        La version imprimable s’ouvre dans un nouvel onglet. Vous pourrez
        choisir l’impression ou l’enregistrement en PDF.
      </p>
      {query.isFetching && <p role="status">Actualisation…</p>}
      {!days.length && (
        <p>Aucune permanence publiée correspondant aux filtres.</p>
      )}
      {days.map((day) => (
        <section className="volunteer-print-day" key={day.day}>
          <h4>{formatPrintDay(day.day)}</h4>
          {day.shifts.map((shift) => {
            const warnings = shiftWarnings(shift);
            return (
              <div className="volunteer-roster-row" key={shift.id}>
                <div>
                  <strong>
                    {formatPrintInterval(shift.starts_at, shift.ends_at)} ·{" "}
                    {shift.post}
                  </strong>
                  {shift.team_name && <span>{shift.team_name}</span>}
                  <span>
                    {shift.members.join(", ") || "Aucun bénévole affecté"}
                  </span>
                </div>
                <div>
                  <strong
                    className={
                      warnings.length
                        ? "volunteer-missing"
                        : "volunteer-covered"
                    }
                  >
                    {shift.members.length}/{shift.required_count}
                  </strong>
                  {warnings.length > 0 && (
                    <span className="volunteer-missing">
                      {warnings.join(" · ")}
                    </span>
                  )}
                </div>
              </div>
            );
          })}
          {day.gaps.map((gap) => (
            <p
              className="volunteer-missing"
              key={`${gap.starts_at}:${gap.ends_at}`}
            >
              {formatPrintInterval(gap.starts_at, gap.ends_at)} ·{" "}
              {gap.match_count} partie(s) — permanence sans planning publié
            </p>
          ))}
          {day.referees.length > 0 && (
            <>
              <h5>Arbitrages officiels</h5>
              {day.referees.map((referee) => (
                <div
                  className="volunteer-roster-row"
                  key={`${referee.match_id}:${referee.resource_id}:${referee.starts_at}`}
                >
                  <span>
                    {formatPrintInterval(referee.starts_at, referee.ends_at)} ·{" "}
                    {referee.resource_name ?? "Installation"}
                  </span>
                  <strong
                    className={
                      referee.status === "ambiguous" ||
                      referee.status === "uncovered"
                        ? "volunteer-missing"
                        : undefined
                    }
                  >
                    {referee.referee_name ? `${referee.referee_name} · ` : ""}
                    {refereeLabels[referee.status]}
                  </strong>
                </div>
              ))}
            </>
          )}
        </section>
      ))}
    </section>
  );
}
