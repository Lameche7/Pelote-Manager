import { supabase } from "@/infrastructure/supabase/client";

export type LicenceReader = {
  profileId: string;
  name: string;
  email: string;
};

export type LicenceReadClub = {
  clubId: string;
  clubName: string;
  seasons: { id: string; name: string }[];
};

export type LicenceFollowupRow = {
  firstName: string;
  lastName: string;
  licenceNumber: string | null;
  type: "renewal" | "first_application" | "unknown";
  started: boolean;
  paid: boolean;
  documentStatus: "received" | "missing" | "rejected" | "not_recorded";
  registered: boolean;
};

function array<T>(data: unknown): T[] {
  if (!Array.isArray(data)) throw new Error("Liste indisponible.");
  return data as T[];
}

export const licenceReadService = {
  async listReaders(clubId: string): Promise<LicenceReader[]> {
    const { data, error } = await supabase.rpc("admin_list_licence_readers", {
      target_club_id: clubId,
    });
    if (error) throw new Error(error.message);
    return array<LicenceReader>(data);
  },
  async searchReaders(
    clubId: string,
    search: string,
  ): Promise<LicenceReader[]> {
    const { data, error } = await supabase.rpc("admin_search_licence_readers", {
      target_club_id: clubId,
      search_text: search.trim(),
    });
    if (error) throw new Error(error.message);
    return array<LicenceReader>(data);
  },
  async setReader(
    clubId: string,
    profileId: string,
    enabled: boolean,
  ): Promise<void> {
    const { error } = await supabase.rpc("admin_set_licence_reader", {
      target_club_id: clubId,
      target_profile_id: profileId,
      enabled,
    });
    if (error) throw new Error(error.message);
  },
  async myAccess(): Promise<LicenceReadClub[]> {
    const { data, error } = await supabase.rpc("my_licence_read_access");
    if (error) throw new Error(error.message);
    return array<LicenceReadClub>(data);
  },
  async previewList(
    clubId: string,
    seasonId: string,
  ): Promise<LicenceFollowupRow[]> {
    const { data, error } = await supabase.rpc(
      "admin_preview_licence_read_list",
      {
        target_club_id: clubId,
        target_season_id: seasonId,
      },
    );
    if (error) throw new Error(error.message);
    return array<LicenceFollowupRow>(data);
  },
  async followupList(
    clubId: string,
    seasonId: string,
  ): Promise<LicenceFollowupRow[]> {
    const { data, error } = await supabase.rpc("my_licence_read_list", {
      target_club_id: clubId,
      target_season_id: seasonId,
    });
    if (error) throw new Error(error.message);
    return array<LicenceFollowupRow>(data);
  },
};
