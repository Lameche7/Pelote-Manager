export type RegistrationEmailScope = "active" | "accepted" | "pending" | "all";

type RegistrationEmailTeam = {
  status: string;
  contactEmail?: string | null;
  players: readonly { email?: string | null }[];
};

export function extractRegistrationEmails(
  teams: readonly RegistrationEmailTeam[],
  scope: RegistrationEmailScope,
): string[] {
  const emails = new Set<string>();
  for (const team of teams) {
    if (
      scope !== "all" &&
      (scope === "active"
        ? team.status !== "accepted" && team.status !== "pending"
        : team.status !== scope)
    ) {
      continue;
    }
    for (const candidate of [
      team.contactEmail,
      ...team.players.map((player) => player.email),
    ]) {
      const email = candidate?.trim().toLowerCase();
      if (email && /^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(email)) {
        emails.add(email);
      }
    }
  }
  return [...emails].sort();
}
