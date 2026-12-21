import type { PublicTournamentSummary } from "../../tournaments/types.js";

export const HOME_FINISHED_TOURNAMENT_DAYS = 7;

const localDate = (now: number) =>
  new Date(now).toLocaleDateString("sv-SE", { timeZone: "Europe/Paris" });

const datePlusDays = (date: string, days: number) => {
  const value = new Date(`${date}T00:00:00Z`);
  if (!Number.isFinite(value.getTime())) return "";
  value.setUTCDate(value.getUTCDate() + days);
  return value.toISOString().slice(0, 10);
};

export function homeTournamentPresentation(
  tournament: PublicTournamentSummary,
  now: number,
) {
  const today = localDate(now);
  if (
    ["archived", "cancelled", "preparation", "configuration"].includes(
      tournament.status,
    )
  ) {
    return { visible: false, state: "hidden" as const, canRegister: false };
  }
  if (!tournament.endsOn) {
    return { visible: false, state: "hidden" as const, canRegister: false };
  }
  if (today > datePlusDays(tournament.endsOn, HOME_FINISHED_TOURNAMENT_DAYS)) {
    return { visible: false, state: "hidden" as const, canRegister: false };
  }
  if (tournament.status === "completed" || tournament.endsOn < today) {
    return { visible: true, state: "finished" as const, canRegister: false };
  }

  const opensAt = Date.parse(tournament.registrationOpensAt);
  const closesAt = Date.parse(tournament.registrationClosesAt);
  const registrationsOpen =
    tournament.canRegister !== false &&
    tournament.status === "registrations_open" &&
    Number.isFinite(opensAt) &&
    Number.isFinite(closesAt) &&
    opensAt <= now &&
    closesAt > now;

  if (registrationsOpen) {
    const full =
      tournament.series.length > 0 &&
      tournament.series.every((series) => series.remainingSlots <= 0);
    return full
      ? { visible: true, state: "full" as const, canRegister: false }
      : { visible: true, state: "open" as const, canRegister: true };
  }
  if (tournament.startsOn <= today && tournament.endsOn >= today) {
    return { visible: true, state: "ongoing" as const, canRegister: false };
  }
  if (Number.isFinite(opensAt) && opensAt > now) {
    return { visible: true, state: "upcoming" as const, canRegister: false };
  }
  return { visible: true, state: "closed" as const, canRegister: false };
}
