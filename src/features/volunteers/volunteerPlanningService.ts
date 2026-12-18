import { supabase } from "@/infrastructure/supabase/client";

export type Shift = {
  id: string;
  post: string;
  starts_at: string;
  ends_at: string;
  required_count: number;
  cancelled: boolean;
  assignments: { profile_id: string; name: string; valid: boolean }[];
};

export type Mission = {
  id: string;
  club_name: string;
  event_title: string;
  team_name?: string | null;
  needs_review?: boolean;
  can_exchange?: boolean;
  official_referee_count?: number;
  post: string;
  starts_at: string;
  ends_at: string;
};

export const volunteerPlanningService = {
  async list(clubId: string, eventId: string): Promise<Shift[]> {
    const { data, error } = await supabase.rpc("admin_volunteer_planning", {
      target_club_id: clubId,
      target_event_id: eventId,
    });
    if (error) throw new Error(error.message);
    if (!Array.isArray(data)) throw new Error("Planning indisponible.");
    return data as Shift[];
  },
  async create(
    clubId: string,
    eventId: string,
    input: { post: string; start: string; end: string; needed: number },
  ) {
    const { error } = await supabase.rpc("admin_create_volunteer_shift", {
      target_club_id: clubId,
      target_event_id: eventId,
      post_name: input.post,
      local_start: input.start,
      local_end: input.end,
      needed: input.needed,
    });
    if (error) throw new Error(error.message);
  },
  async assign(clubId: string, shiftId: string, profileId: string) {
    const { error } = await supabase.rpc("admin_assign_volunteer_shift", {
      target_club_id: clubId,
      target_shift_id: shiftId,
      target_profile_id: profileId,
    });
    if (error) throw new Error(error.message);
  },
  async remove(clubId: string, shiftId: string, profileId: string) {
    const { error } = await supabase.rpc("admin_remove_volunteer_assignment", {
      target_club_id: clubId,
      target_shift_id: shiftId,
      target_profile_id: profileId,
    });
    if (error) throw new Error(error.message);
  },
  async cancel(clubId: string, shiftId: string) {
    const { error } = await supabase.rpc("admin_cancel_volunteer_shift", {
      target_club_id: clubId,
      target_shift_id: shiftId,
    });
    if (error) throw new Error(error.message);
  },
  async mine(): Promise<Mission[]> {
    const { data, error } = await supabase.rpc("my_volunteer_missions");
    if (error) throw new Error(error.message);
    if (!Array.isArray(data)) throw new Error("Missions indisponibles.");
    return data as Mission[];
  },
};

export function formatMissionTime(value: string) {
  return new Intl.DateTimeFormat("fr-FR", {
    dateStyle: "short",
    timeStyle: "short",
    timeZone: "Europe/Paris",
  }).format(new Date(value));
}
