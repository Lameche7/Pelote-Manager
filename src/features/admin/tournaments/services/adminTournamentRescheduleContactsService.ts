import dayjs from "dayjs";
import utc from "dayjs/plugin/utc";
import timezone from "dayjs/plugin/timezone";
import {
  loadAdminCalendarMatchContacts,
  type MatchContact,
} from "@/features/reservations/services/adminCalendarMatchContactsService";
import { supabase } from "@/infrastructure/supabase/client";
import { getSupabaseErrorMessage } from "@/infrastructure/supabase/errorMessages";
import {
  adminTournamentRescheduleService,
  type AdminTournamentRescheduleApproval,
  type AdminTournamentRescheduleRequest,
} from "./adminTournamentRescheduleService";

dayjs.extend(utc);
dayjs.extend(timezone);

export type RescheduleContactGroup = {
  approval: AdminTournamentRescheduleApproval;
  contacts: MatchContact[];
};

type ReportSlot =
  | AdminTournamentRescheduleRequest["original"]
  | AdminTournamentRescheduleRequest["target"];

async function loadSlotContacts(slot: ReportSlot, clubId?: string) {
  if (!slot.resourceId || !slot.playDate || !slot.startsAt || !slot.endsAt) {
    throw new Error("Créneau du report indisponible.");
  }
  // Planning dates/times are local to the French courts, not the admin's device.
  const startsAt = dayjs
    .tz(`${slot.playDate}T${slot.startsAt}:00`, "Europe/Paris")
    .toISOString();
  const endsAt = dayjs
    .tz(`${slot.playDate}T${slot.endsAt}:00`, "Europe/Paris")
    .toISOString();
  return loadAdminCalendarMatchContacts(
    {
      resourceId: slot.resourceId,
      startsAt,
      endsAt,
      status: "occupied",
      bookingOpensAt: null,
      bookedByName: null,
    },
    clubId,
  );
}

type RegistrationRow = {
  id: string;
  contact_phone?: string | null;
  players?: Array<{
    first_name?: string;
    last_name?: string;
    phone?: string | null;
  }>;
};

async function loadRegistrationContacts(
  tournamentId: string,
  teamIds: Set<string>,
  clubId?: string,
): Promise<MatchContact[]> {
  // Same administrator-scoped team data as the existing Équipes screen.
  const { data, error } = await supabase.rpc(
    clubId
      ? "admin_list_tournament_teams_v3_for_club"
      : "admin_list_tournament_teams_v3",
    {
      target_tournament_id: tournamentId,
      ...(clubId ? { target_club_id: clubId } : {}),
    },
  );
  if (error)
    throw new Error(
      getSupabaseErrorMessage(
        error,
        "Impossible de récupérer les contacts d’inscription.",
      ),
    );
  const teams = (data as { teams?: RegistrationRow[] } | null)?.teams ?? [];
  return teams
    .filter((team) => teamIds.has(team.id))
    .flatMap((team) => {
      const contacts = (team.players ?? []).map((player): MatchContact => ({
        name: [player.first_name, player.last_name].filter(Boolean).join(" "),
        phone: player.phone?.trim() || null,
        team: team.id,
      }));
      if (
        !contacts.some((contact) => contact.phone) &&
        team.contact_phone?.trim()
      ) {
        contacts.push({
          name: "Contact d’inscription",
          phone: team.contact_phone.trim(),
          team: team.id,
        });
      }
      return contacts;
    });
}

/** Read the report again before exposing contact details. */
export async function loadAdminReschedulePendingContacts(
  requestId: string,
  tournamentId: string,
  clubId?: string,
): Promise<RescheduleContactGroup[]> {
  const requests = await adminTournamentRescheduleService.list(
    tournamentId,
    clubId,
  );
  const request = requests.find(
    (item) => item.id === requestId && item.status === "pending",
  );
  if (!request) return [];
  const approvals = request.approvals.filter(
    (approval) => approval.decision === "pending",
  );
  if (!approvals.length) return [];
  const pendingTeamIds = new Set(approvals.map((approval) => approval.teamId));
  const slots = request.swap
    ? [request.original, request.target]
    : [request.original];
  const outcomes = await Promise.allSettled(
    slots.map((slot) => loadSlotContacts(slot, clubId)),
  );
  const contacts = outcomes
    .flatMap((outcome) => (outcome.status === "fulfilled" ? outcome.value : []))
    .filter((contact) => pendingTeamIds.has(contact.team));

  // If the calendar changed or the admin only has tournament permissions,
  // recover missing teams through the existing registration contact data.
  const missingTeams = new Set(
    approvals
      .filter(
        (approval) =>
          !contacts.some(
            (contact) =>
              contact.team === approval.teamId && contact.phone?.trim(),
          ),
      )
      .map((approval) => approval.teamId),
  );
  if (missingTeams.size) {
    const fallback = await loadRegistrationContacts(
      tournamentId,
      missingTeams,
      clubId,
    );
    for (const teamId of missingTeams) {
      const replacement = fallback.filter((contact) => contact.team === teamId);
      if (!replacement.length) continue;
      for (let index = contacts.length - 1; index >= 0; index--) {
        if (contacts[index].team === teamId) contacts.splice(index, 1);
      }
      contacts.push(...replacement);
    }
    if (
      outcomes.some((outcome) => outcome.status === "rejected") &&
      approvals.some(
        (approval) =>
          !contacts.some((contact) => contact.team === approval.teamId),
      )
    ) {
      throw new Error(
        "Certains contacts sont indisponibles. Actualisez le report puis réessayez.",
      );
    }
  }
  return approvals.map((approval) => ({
    approval,
    contacts: contacts.filter((contact) => contact.team === approval.teamId),
  }));
}
