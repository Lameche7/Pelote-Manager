import { supabase } from "@/infrastructure/supabase/client";

export type LiveBroadcaster = {
  profile_id: string;
  name: string;
  eligible: boolean;
  granted: boolean;
  starts_at: string | null;
  expires_at: string | null;
};

export const liveBroadcasterService = {
  async getOwnAccess(): Promise<{
    club_id: string;
    expires_at: string | null;
  } | null> {
    const { data, error } = await supabase.rpc(
      "get_my_live_broadcaster_access",
    );
    if (error) throw error;
    if (!data || typeof data.club_id !== "string") return null;
    return { club_id: data.club_id, expires_at: data.expires_at ?? null };
  },
  async list(clubId: string): Promise<LiveBroadcaster[]> {
    const { data, error } = await supabase.rpc("admin_list_live_broadcasters", {
      p_club_id: clubId,
    });
    if (error) throw error;
    return Array.isArray(data) ? data : [];
  },
  async set(
    clubId: string,
    profileId: string,
    enabled: boolean,
    startsAt: string,
    expiresAt: string | null,
  ): Promise<void> {
    const { error } = await supabase.rpc("admin_set_live_broadcaster", {
      p_club_id: clubId,
      p_profile_id: profileId,
      p_enabled: enabled,
      p_starts_at: startsAt,
      p_expires_at: expiresAt,
    });
    if (error) throw error;
  },
};
