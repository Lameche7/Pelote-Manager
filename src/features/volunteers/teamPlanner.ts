export type VolunteerNeed = { post: string; count: number };
export type TeamMember = { profileId: string; post: string };
export type VolunteerTeam = {
  id: string;
  name: string;
  manual: boolean;
  members: TeamMember[];
};
export type TeamCandidate = { profileId: string; posts: string[] };
export type TournamentSession = { starts_at: string; ends_at: string; match_count: number };
export type TeamDraft = { targetCount: number; needs: VolunteerNeed[]; teams: VolunteerTeam[] };

const normalized = (post: string) => post.trim().toLocaleLowerCase("fr");

export function missingNeeds(team: VolunteerTeam, needs: VolunteerNeed[]) {
  return needs.map(({ post, count }) => ({
    post,
    count: Math.max(0, count - team.members.filter((member) => normalized(member.post) === normalized(post)).length),
  })).filter((need) => need.count > 0);
}

// Manual teams are not rewritten (including unfinished manual teams). Automatic
// teams are regenerated from scratch, starting with the load of manual teams.
// A person can serve on different teams but never twice on the same team.
export function completeTeams(draft: TeamDraft, candidates: TeamCandidate[]): VolunteerTeam[] {
  const manual = draft.teams.filter((team) => team.manual);
  if (!Number.isInteger(draft.targetCount) || draft.targetCount < manual.length || draft.targetCount > 100 || draft.targetCount < 1) {
    throw new Error("Nombre d’équipes incompatible avec les équipes manuelles.");
  }
  const roles = new Map<string, Set<string>>();
  for (const candidate of candidates) {
    const posts = roles.get(candidate.profileId) ?? new Set<string>();
    candidate.posts.forEach((post) => posts.add(normalized(post)));
    roles.set(candidate.profileId, posts);
  }
  const load = new Map<string, number>();
  for (const team of manual) for (const member of team.members) load.set(member.profileId, (load.get(member.profileId) ?? 0) + 1);
  const total = [...manual];
  const needs = [...draft.needs].sort((a, b) => {
    const count = (post: string) => [...roles.values()].filter((p) => p.has(normalized(post))).length;
    return count(a.post) - count(b.post) || normalized(a.post).localeCompare(normalized(b.post), "fr");
  });
  const reservedIds = new Set(manual.map((team) => team.id));
  let sequence = 1;
  while (total.length < draft.targetCount) {
    while (reservedIds.has(`auto-${sequence}`)) sequence++;
    const id = `auto-${sequence++}`;
    const slots = needs.flatMap((need) => Array.from({ length: need.count }, () => need.post));
    const options = slots.map((post) => [...roles.entries()].filter(([, eligible]) => eligible.has(normalized(post))).sort(([a, ar], [b, br]) => (load.get(a) ?? 0) - (load.get(b) ?? 0) || ar.size - br.size || a.localeCompare(b)).map(([id]) => id));
    const slotByPerson = new Map<string, number>();
    // Augmenting paths maximize filled jobs within each team instead of making
    // an irreversible greedy choice for a multiskilled volunteer.
    function match(slot: number, seen: Set<string>): boolean {
      for (const id of options[slot]) {
        if (seen.has(id)) continue;
        seen.add(id);
        const existing = slotByPerson.get(id);
        if (existing === undefined || match(existing, seen)) {
          slotByPerson.set(id, slot);
          return true;
        }
      }
      return false;
    }
    slots.forEach((_, index) => match(index, new Set()));
    const members = [...slotByPerson.entries()].sort((a, b) => a[1] - b[1]).map(([profileId, slot]) => ({ profileId, post: slots[slot] }));
    for (const member of members) load.set(member.profileId, (load.get(member.profileId) ?? 0) + 1);
    total.push({ id, name: `Équipe automatique ${total.length + 1}`, manual: false, members });
  }
  return total;
}

// The calendar is read-only. This is a rotation preview, not confirmation of
// availability or a published roster. No dates are invented by the planner.
export function previewRotation(sessions: TournamentSession[], teams: VolunteerTeam[]) {
  return [...sessions].sort((a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at)).map((session, index) => ({
    ...session,
    team: teams.length ? teams[index % teams.length] : null,
  }));
}
