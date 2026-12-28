import { useEffect, useMemo, useState } from "react";
import { TournamentAvailabilityGrid } from "@/features/tournaments/components/TournamentAvailabilityGrid";
import { tournamentService } from "@/features/tournaments/services/tournamentService";
import type {
  MyTournamentFinalsAvailability,
  PublicTournamentDetail,
  TournamentAvailabilitySlot,
} from "@/features/tournaments/types";

type Props = {
  tournament: PublicTournamentDetail;
  registration: MyTournamentFinalsAvailability;
  onSaved: () => Promise<void>;
};

const key = (slot: TournamentAvailabilitySlot) =>
  `${slot.date}|${slot.startsAt}|${slot.endsAt}`;

export function TournamentFinalsAvailabilityEditor({
  tournament,
  registration,
  onSaved,
}: Props) {
  const finalSlots = useMemo(
    () =>
      tournament.availableSlots.filter(
        (slot) =>
          slot.phase === "finals" &&
          Boolean(tournament.finalsStartsOn) &&
          Boolean(tournament.finalsEndsOn) &&
          slot.date >= tournament.finalsStartsOn! &&
          slot.date <= tournament.finalsEndsOn!,
      ),
    [
      tournament.availableSlots,
      tournament.finalsStartsOn,
      tournament.finalsEndsOn,
    ],
  );
  const initial = useMemo(() => {
    const keys = new Set(registration.availabilitySlots.map(key));
    return finalSlots.filter((slot) => keys.has(key(slot)));
  }, [registration.availabilitySlots, finalSlots]);
  const [selected, setSelected] = useState(initial);
  const [busyDates, setBusyDates] = useState<
    Array<{ date: string; title: string }>
  >([]);
  const [busyOrigins, setBusyOrigins] = useState<
    Array<{ date: string; blockedBySelf: boolean; blockedByPartner: boolean }>
  >([]);
  const [loadingBusy, setLoadingBusy] = useState(true);
  const [conflictsLoaded, setConflictsLoaded] = useState(false);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState("");
  const [success, setSuccess] = useState("");
  const editable =
    !registration.locked &&
    !["completed", "archived", "cancelled"].includes(tournament.status);

  useEffect(() => setSelected(initial), [initial]);

  useEffect(() => {
    if (!editable) {
      setBusyDates([]);
      setBusyOrigins([]);
      setLoadingBusy(false);
      return;
    }
    let active = true;
    setLoadingBusy(true);
    setConflictsLoaded(false);
    Promise.all([
      tournamentService.getTeamBusyDates(tournament.id, registration.teamId),
      tournamentService.getTeamBusyDateOrigins(
        tournament.id,
        registration.teamId,
      ),
    ])
      .then(([results, origins]) => {
        if (!active) return;
        setBusyDates(results);
        setBusyOrigins(origins);
        setConflictsLoaded(true);
        const conflicts = new Set(results.map((row) => row.date));
        setSelected((current) =>
          current.filter((slot) => !conflicts.has(slot.date)),
        );
      })
      .catch(() => {
        if (active)
          setError("Impossible de vérifier les conflits entre tournois.");
      })
      .finally(() => {
        if (active) setLoadingBusy(false);
      });
    return () => {
      active = false;
    };
  }, [tournament.id, registration.teamId, editable]);

  const blockedDays = useMemo(
    () => new Set(busyDates.map((row) => row.date)),
    [busyDates],
  );
  const busyReasons = useMemo(() => {
    const reasons: Record<string, string> = {};
    const originsByDate = new Map(
      busyOrigins.map((entry) => [entry.date, entry]),
    );
    for (const conflict of busyDates) {
      const origin = originsByDate.get(conflict.date);
      let person = "Un joueur de votre équipe a déjà une partie programmée";
      if (origin?.blockedBySelf && origin.blockedByPartner) {
        person = "Vous et votre partenaire avez chacun une partie programmée";
      } else if (origin?.blockedBySelf) {
        person = "Vous avez déjà une partie programmée";
      } else if (origin?.blockedByPartner) {
        person = "Votre partenaire a déjà une partie programmée";
      }
      const reason = `${person} — ${conflict.title}`;
      reasons[conflict.date] = reasons[conflict.date]
        ? `${reasons[conflict.date]} ; ${reason}`
        : reason;
    }
    return reasons;
  }, [busyDates, busyOrigins]);
  const previouslySelectedBlocked = initial.some((slot) =>
    blockedDays.has(slot.date),
  );

  const finalGrid = useMemo(
    () => ({
      ...tournament,
      availableSlots: finalSlots,
      minimumAvailabilitySlots: 0,
      minimumWeekendAvailabilitySlots: 0,
    }),
    [tournament, finalSlots],
  );
  const selectedCount = new Set(
    selected.filter((slot) => !blockedDays.has(slot.date)).map(key),
  ).size;
  const minimumReached =
    selectedCount >= tournament.minimumFinalsAvailabilitySlots;
  const unchanged =
    selectedCount === initial.length &&
    selected.every((slot) => initial.some((saved) => key(saved) === key(slot)));

  async function save() {
    setError("");
    setSuccess("");
    if (loadingBusy || !conflictsLoaded || !editable) return;
    if (selected.some((slot) => blockedDays.has(slot.date))) {
      setError(
        "Une date déjà programmée dans un autre tournoi doit rester décochée.",
      );
      return;
    }
    setSaving(true);
    try {
      await tournamentService.saveMyFinalsAvailability(
        tournament.id,
        registration.teamId,
        selected,
      );
      await onSaved();
      setSuccess(
        minimumReached
          ? "Vos disponibilités de phase finale sont validées."
          : "Votre brouillon est enregistré. Vous pourrez le compléter plus tard.",
      );
    } catch (cause) {
      setError(
        cause instanceof Error ? cause.message : "Enregistrement impossible.",
      );
    } finally {
      setSaving(false);
    }
  }

  if (!finalSlots.length)
    return <p>Aucun créneau de phase finale n’est encore configuré.</p>;
  return (
    <section
      className="public-tournament-panel"
      id={`disponibilites-finales-${registration.teamId}`}
    >
      <h2>Mes disponibilités — phase finale · {registration.seriesName}</h2>
      <p>
        <strong>Équipe :</strong> {registration.teamLabel}
      </p>
      <p>
        Renseignez vos disponibilités progressivement, jusqu’à la publication
        des phases finales de votre série. Le minimum demandé par l’organisateur
        reste nécessaire pour valider la grille. Vos parties programmées ne sont
        pas modifiées automatiquement.
      </p>
      <p role="status">
        <strong>
          {selectedCount} / {tournament.minimumFinalsAvailabilitySlots} créneaux
          minimum
        </strong>
        {minimumReached
          ? unchanged && registration.minimumReached
            ? " — Disponibilités validées."
            : " — Minimum atteint, à enregistrer."
          : ` — Encore ${tournament.minimumFinalsAvailabilitySlots - selectedCount} créneau(x) à sélectionner.`}
      </p>
      {!editable && (
        <p>
          Les disponibilités sont en lecture seule : les phases finales de votre
          série sont publiées ou le tournoi est terminé.
        </p>
      )}
      {previouslySelectedBlocked && (
        <p role="status">
          Certaines dates déjà cochées sont désormais bloquées par une partie
          extérieure. Elles sont décochées dans cette grille et seront retirées
          de vos disponibilités uniquement lorsque vous enregistrerez.
        </p>
      )}
      <TournamentAvailabilityGrid
        tournament={finalGrid}
        variant="finals"
        value={selected}
        disabled={saving || loadingBusy || !conflictsLoaded || !editable}
        busyDates={[...blockedDays]}
        busyReasons={busyReasons}
        onChange={setSelected}
      />
      {error && (
        <p role="alert" className="public-tournaments__error">
          {error}
        </p>
      )}
      {success && (
        <p role="status" className="public-tournaments__success">
          {success}
        </p>
      )}
      {editable && (
        <button
          className="button button--primary"
          type="button"
          disabled={saving || loadingBusy || !conflictsLoaded}
          onClick={() => void save()}
        >
          {saving
            ? "Enregistrement…"
            : minimumReached
              ? "Enregistrer et valider mes disponibilités"
              : "Enregistrer mon brouillon"}
        </button>
      )}
    </section>
  );
}
