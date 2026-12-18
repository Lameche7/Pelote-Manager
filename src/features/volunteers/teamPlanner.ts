export type VolunteerNeed = { post: string; count: number };
export type TeamMember = { profileId: string; post: string };
export type VolunteerTeam = {
  id: string;
  name: string;
  manual: boolean;
  members: TeamMember[];
};
export type TeamCandidate = { profileId: string; posts: string[] };
export type TournamentSession = {
  starts_at: string;
  ends_at: string;
  match_count: number;
};
export type TeamDraft = {
  targetCount: number;
  needs: VolunteerNeed[];
  teams: VolunteerTeam[];
};

const normalized = (post: string) => post.trim().toLocaleLowerCase("fr");

export function missingNeeds(team: VolunteerTeam, needs: VolunteerNeed[]) {
  return needs
    .map(({ post, count }) => ({
      post,
      count: Math.max(
        0,
        count -
          team.members.filter(
            (member) => normalized(member.post) === normalized(post),
          ).length,
      ),
    }))
    .filter((need) => need.count > 0);
}

// Manual teams are not rewritten (including unfinished manual teams). Automatic
// teams are regenerated from scratch, starting with the load of manual teams.
// A person can serve on different teams but never twice on the same team.
export function completeTeams(
  draft: TeamDraft,
  candidates: TeamCandidate[],
): VolunteerTeam[] {
  const manual = draft.teams.filter((team) => team.manual);
  if (
    !Number.isInteger(draft.targetCount) ||
    draft.targetCount < manual.length ||
    draft.targetCount > 100 ||
    draft.targetCount < 1
  ) {
    throw new Error(
      "Nombre d’équipes incompatible avec les équipes manuelles.",
    );
  }
  const roles = new Map<string, Set<string>>();
  for (const candidate of candidates) {
    const posts = roles.get(candidate.profileId) ?? new Set<string>();
    candidate.posts.forEach((post) => posts.add(normalized(post)));
    roles.set(candidate.profileId, posts);
  }
  const load = new Map<string, number>();
  for (const team of manual)
    for (const member of team.members)
      load.set(member.profileId, (load.get(member.profileId) ?? 0) + 1);
  const total = [...manual];
  const needs = [...draft.needs].sort((a, b) => {
    const count = (post: string) =>
      [...roles.values()].filter((p) => p.has(normalized(post))).length;
    return (
      count(a.post) - count(b.post) ||
      normalized(a.post).localeCompare(normalized(b.post), "fr")
    );
  });
  const reservedIds = new Set(manual.map((team) => team.id));
  let sequence = 1;
  while (total.length < draft.targetCount) {
    while (reservedIds.has(`auto-${sequence}`)) sequence++;
    const id = `auto-${sequence++}`;
    const slots = needs.flatMap((need) =>
      Array.from({ length: need.count }, () => need.post),
    );
    const options = slots.map((post) =>
      [...roles.entries()]
        .filter(([, eligible]) => eligible.has(normalized(post)))
        .sort(
          ([a, ar], [b, br]) =>
            (load.get(a) ?? 0) - (load.get(b) ?? 0) ||
            ar.size - br.size ||
            a.localeCompare(b),
        )
        .map(([id]) => id),
    );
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
    const members = [...slotByPerson.entries()]
      .sort((a, b) => a[1] - b[1])
      .map(([profileId, slot]) => ({ profileId, post: slots[slot] }));
    for (const member of members)
      load.set(member.profileId, (load.get(member.profileId) ?? 0) + 1);
    total.push({
      id,
      name: `Équipe automatique ${total.length + 1}`,
      manual: false,
      members,
    });
  }
  return total;
}

// The calendar is read-only. This is a rotation preview, not confirmation of
// availability or a published roster. No dates are invented by the planner.
export function previewRotation(
  sessions: TournamentSession[],
  teams: VolunteerTeam[],
) {
  return [...sessions]
    .sort((a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at))
    .map((session, index) => ({
      ...session,
      team: teams.length ? teams[index % teams.length] : null,
    }));
}

export type AvailabilityResponse = {
  profile_id: string;
  starts_at: string;
  ends_at: string;
  available: boolean;
  conflicts?: ("tournament" | "championship" | "refereeing" | "volunteer")[];
};

export function sessionKey(
  session: Pick<TournamentSession, "starts_at" | "ends_at">,
) {
  return `${Date.parse(session.starts_at)}:${Date.parse(session.ends_at)}`;
}

function confirmedAvailability(responses: AvailabilityResponse[]) {
  const available = new Map<string, Set<string>>();
  for (const response of responses) {
    if (!response.available || response.conflicts?.length) continue;
    const key = sessionKey(response);
    const people = available.get(key) ?? new Set<string>();
    people.add(response.profile_id);
    available.set(key, people);
  }
  return available;
}

// A team is only placed when all members explicitly confirm the exact current
// session, all posts are covered, and no member overlaps a previously placed team.
// This is a conservative proposal; it never silently treats unknown as available.
export function previewAvailableRotation(
  sessions: TournamentSession[],
  teams: VolunteerTeam[],
  needs: VolunteerNeed[],
  candidates: TeamCandidate[],
  responses: AvailabilityResponse[],
) {
  const available = confirmedAvailability(responses);
  const roles = new Map<string, Set<string>>();
  for (const candidate of candidates) {
    const posts = roles.get(candidate.profileId) ?? new Set<string>();
    candidate.posts.forEach((post) => posts.add(normalized(post)));
    roles.set(candidate.profileId, posts);
  }
  const validTeams = teams.filter(
    (team) =>
      team.members.length &&
      !missingNeeds(team, needs).length &&
      new Set(team.members.map((m) => m.profileId)).size ===
        team.members.length &&
      team.members.every((m) =>
        roles.get(m.profileId)?.has(normalized(m.post)),
      ),
  );
  const load = new Map<string, number>();
  const personLoad = new Map<string, number>();
  const bookings = new Map<string, TournamentSession[]>();
  const chronological = [...sessions].sort(
    (a, b) => Date.parse(a.starts_at) - Date.parse(b.starts_at),
  );
  // Place the least flexible sessions first, then return the calendar order.
  const options = chronological.map((session) => ({
    session,
    choices: validTeams.filter((team) =>
      team.members.every((m) =>
        available.get(sessionKey(session))?.has(m.profileId),
      ),
    ),
  }));
  options.sort(
    (a, b) =>
      a.choices.length - b.choices.length ||
      Date.parse(a.session.starts_at) - Date.parse(b.session.starts_at),
  );
  const planned = new Map<string, VolunteerTeam>();
  for (const { session, choices } of options) {
    const availableTeams = choices.filter((team) =>
      team.members.every(
        (m) =>
          !(bookings.get(m.profileId) ?? []).some(
            (other) =>
              Date.parse(other.starts_at) < Date.parse(session.ends_at) &&
              Date.parse(other.ends_at) > Date.parse(session.starts_at),
          ),
      ),
    );
    availableTeams.sort(
      (a, b) =>
        (load.get(a.id) ?? 0) - (load.get(b.id) ?? 0) ||
        a.members.reduce(
          (sum, m) => sum + (personLoad.get(m.profileId) ?? 0),
          0,
        ) -
          b.members.reduce(
            (sum, m) => sum + (personLoad.get(m.profileId) ?? 0),
            0,
          ) ||
        a.id.localeCompare(b.id),
    );
    const team = availableTeams[0];
    if (!team) continue;
    planned.set(sessionKey(session), team);
    load.set(team.id, (load.get(team.id) ?? 0) + 1);
    for (const member of team.members) {
      personLoad.set(
        member.profileId,
        (personLoad.get(member.profileId) ?? 0) + 1,
      );
      bookings.set(member.profileId, [
        ...(bookings.get(member.profileId) ?? []),
        session,
      ]);
    }
  }
  return chronological.map((session) => ({
    ...session,
    team: planned.get(sessionKey(session)) ?? null,
  }));
}

export function completeAvailableTeams(
  draft: TeamDraft,
  candidates: TeamCandidate[],
  sessions: TournamentSession[],
  responses: AvailabilityResponse[],
): VolunteerTeam[] {
  const manual = draft.teams.filter((team) => team.manual);
  if (
    !Number.isInteger(draft.targetCount) ||
    draft.targetCount < manual.length ||
    draft.targetCount > 100 ||
    draft.targetCount < 1
  )
    throw new Error(
      "Nombre d’équipes incompatible avec les équipes manuelles.",
    );
  const teams = [...manual];
  const available = confirmedAvailability(responses);
  while (teams.length < draft.targetCount) {
    const rotation = previewAvailableRotation(
      sessions,
      teams,
      draft.needs,
      candidates,
      responses,
    );
    const uncovered = rotation.filter((session) => !session.team);
    const windows = uncovered.length ? uncovered : rotation;
    // Build a team from each narrowest confirmed pool in turn, retaining the
    // strongest coverage; already-manual teams are never altered.
    const pools = windows
      .map((session) => ({
        session,
        people: candidates.filter((candidate) =>
          available.get(sessionKey(session))?.has(candidate.profileId),
        ),
      }))
      .sort((a, b) => a.people.length - b.people.length);
    let best: VolunteerTeam | undefined;
    let bestScore = -1;
    for (const { people } of pools) {
      const proposal = completeTeams(
        {
          ...draft,
          targetCount: teams.length + 1,
          teams: teams.map((team) => ({ ...team, manual: true })),
        },
        people,
      ).at(-1);
      if (!proposal) continue;
      const count = proposal.members.length;
      if (count > bestScore) {
        best = proposal;
        bestScore = count;
      }
      if (!missingNeeds(proposal, draft.needs).length) break;
    }
    if (!best)
      best = completeTeams(
        {
          ...draft,
          targetCount: teams.length + 1,
          teams: teams.map((team) => ({ ...team, manual: true })),
        },
        [],
      ).at(-1);
    if (!best) break;
    teams.push(best);
  }
  return teams;
}
