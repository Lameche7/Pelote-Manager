import { supabase } from "@/infrastructure/supabase/client";

export type VolunteerEvent = {
  id: string;
  title: string;
  starts_on: string;
  ends_on: string;
  tournament_id: string | null;
  expired: boolean;
};

export type VolunteerGrant = {
  id: string;
  profile_id: string;
  name: string;
  event_id: string | null;
  event_title: string | null;
  posts: string[];
  active: boolean;
};

export type VolunteerWorkspace = {
  candidates: { id: string; name: string; email: string }[];
  tournaments: {
    id: string;
    name: string;
    starts_on: string;
    ends_on: string;
  }[];
  events: VolunteerEvent[];
  grants: VolunteerGrant[];
};

export type MyVolunteerAccess = {
  id: string;
  club_id: string;
  club_name: string;
  event_id: string | null;
  event_title: string | null;
  ends_on: string | null;
  posts: string[];
};

export const volunteerService = {
  async workspace(clubId: string): Promise<VolunteerWorkspace> {
    const { data, error } = await supabase.rpc("admin_volunteer_workspace", {
      target_club_id: clubId,
    });
    if (error) throw new Error(error.message);
    if (
      !data ||
      !Array.isArray(data.candidates) ||
      !Array.isArray(data.tournaments) ||
      !Array.isArray(data.events) ||
      !Array.isArray(data.grants)
    ) {
      throw new Error("Espace bénévoles indisponible.");
    }
    return data as VolunteerWorkspace;
  },
  async createEvent(
    clubId: string,
    input: { tournamentId: string; title: string; start: string; end: string },
  ): Promise<void> {
    const { error } = await supabase.rpc("admin_create_volunteer_event", {
      target_club_id: clubId,
      target_tournament_id: input.tournamentId || null,
      event_title: input.title,
      from_date: input.start,
      to_date: input.end,
    });
    if (error) throw new Error(error.message);
  },
  async grant(
    clubId: string,
    input: {
      profileId: string;
      email: string;
      eventId: string;
      posts: string[];
    },
  ): Promise<void> {
    const { error } = await supabase.rpc("admin_set_volunteer_grant", {
      target_club_id: clubId,
      target_profile_id: input.profileId || null,
      target_email: input.profileId ? null : input.email.trim(),
      target_event_id: input.eventId || null,
      allowed_posts: input.posts,
    });
    if (error) throw new Error(error.message);
  },
  async revoke(clubId: string, grantId: string): Promise<void> {
    const { error } = await supabase.rpc("admin_revoke_volunteer_grant", {
      target_club_id: clubId,
      grant_id: grantId,
    });
    if (error) throw new Error(error.message);
  },
  async myAccess(): Promise<MyVolunteerAccess[]> {
    const { data, error } = await supabase.rpc("my_volunteer_access");
    if (error) throw new Error(error.message);
    if (!Array.isArray(data)) throw new Error("Habilitations indisponibles.");
    return data as MyVolunteerAccess[];
  },
};
