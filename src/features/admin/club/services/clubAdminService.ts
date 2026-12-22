import { supabase } from "@/infrastructure/supabase/client";
import { adminAccessService } from "@/features/admin/access/adminAccessService";

export type Club = {
  id: string;
  name: string;
  logoUrl: string;
  heroImageUrl: string;
  primaryColor: string;
  secondaryColor: string;
  accentColor: string;
  neutralColor: string;
  address: string;
  phone: string;
  email: string;
  website: string;
  socialLinks: string;
  affiliationNumber: string;
  notes: string;
  foundedYear: string;
  tagline: string;
  presentationTitle: string;
  presentationText: string;
};
export type Season = {
  id: string;
  name: string;
  startsOn: string;
  endsOn: string;
  isActive: boolean;
};
export type ClubSportSetup = {
  clubId: string;
  canManageResources: boolean;
  seasons: Season[];
  resources: { id: string; name: string; isActive: boolean }[];
};

export type ClubSportSetupOperation =
  | "list"
  | "create_season"
  | "activate_season"
  | "delete_season"
  | "create_resource";

export type ReservationPrices = {
  licenseePriceCents: number;
  publicPriceCents: number;
};

type ReservationPricesRow = {
  licensee_price_cents: number;
  public_price_cents: number;
};

const mapClub = (row: Record<string, unknown>): Club => ({
  id: String(row.id),
  name: String(row.name ?? ""),
  logoUrl: String(row.logo_url ?? ""),
  heroImageUrl: String(row.hero_image_url ?? ""),
  primaryColor: String(row.primary_color ?? "#0F3D2E"),
  secondaryColor: String(row.secondary_color ?? "#1E5AA8"),
  accentColor: String(row.accent_color ?? "#B22525"),
  neutralColor: String(row.neutral_color ?? "#6B7280"),
  address: String(row.address ?? ""),
  phone: String(row.phone ?? ""),
  email: String(row.email ?? ""),
  website: String(row.website ?? ""),
  socialLinks: String(row.social_links ?? ""),
  affiliationNumber: String(row.affiliation_number ?? ""),
  notes: String(row.notes ?? ""),
  foundedYear: String(row.founded_year ?? ""),
  tagline: String(row.tagline ?? ""),
  presentationTitle: String(row.presentation_title ?? ""),
  presentationText: String(row.presentation_text ?? ""),
});

async function currentClubId() {
  const { data, error } = await supabase.rpc("admin_current_club_id");
  if (error) throw error;
  return data as string;
}

export const clubAdminService = {
  async getClub() {
    const id = await currentClubId();
    const { data, error } = await supabase
      .from("clubs")
      .select("*")
      .eq("id", id)
      .single();
    if (error) throw error;
    return mapClub(data as Record<string, unknown>);
  },
  /** Explicit, membership-scoped read; platform visual previews grant no access. */
  async getClubForAuthorizedMembership(clubId: string): Promise<Club> {
    if (!clubId) throw new Error("Identifiant du club requis.");
    await adminAccessService.getAccessForClub(clubId);
    const { data, error } = await supabase
      .from("clubs")
      .select("*")
      .eq("id", clubId)
      .single();
    if (error) throw error;
    if (!data || data.id !== clubId) {
      throw new Error("Informations du club sélectionné indisponibles.");
    }
    return mapClub(data as Record<string, unknown>);
  },
  /**
   * Future inter-club read: only a server-authorized, explicitly scoped RPC
   * may return the selected club. Do not substitute a public clubs query.
   * The RPC is intentionally not wired to the UI until its RLS/lease
   * contract has been deployed and verified.
   */
  async getClubForPlatformLease(clubId: string): Promise<Club> {
    if (
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
        clubId,
      )
    ) {
      throw new Error("Identifiant de club invalide.");
    }
    const { data, error } = await supabase.rpc(
      "platform_admin_get_club_information",
      { target_club_id: clubId },
    );
    if (error) throw error;
    if (!data || typeof data !== "object" || Array.isArray(data)) {
      throw new Error("Informations du club indisponibles.");
    }
    const row = data as Record<string, unknown>;
    if (row.id !== clubId) {
      throw new Error("Réponse inter-clubs non conforme.");
    }
    return mapClub(row);
  },
  /** Explicit server-scoped update; never reuse the legacy implicit write. */
  async updateClubForPlatformLease(club: Club): Promise<void> {
    if (
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(
        club.id,
      )
    ) {
      throw new Error("Identifiant de club invalide.");
    }
    const changes = {
      name: club.name,
      primary_color: club.primaryColor,
      secondary_color: club.secondaryColor,
      accent_color: club.accentColor,
      neutral_color: club.neutralColor,
      address: club.address || null,
      phone: club.phone || null,
      email: club.email || null,
      website: club.website || null,
      social_links: club.socialLinks || null,
      affiliation_number: club.affiliationNumber || null,
      notes: club.notes || null,
      founded_year: club.foundedYear.trim() || null,
      tagline: club.tagline.trim() || null,
      presentation_title: club.presentationTitle.trim() || null,
      presentation_text: club.presentationText.trim() || null,
    };
    const { data, error } = await supabase.rpc(
      "platform_admin_update_club_information",
      { target_club_id: club.id, changes },
    );
    if (error) throw error;
    if (
      !data ||
      typeof data !== "object" ||
      Array.isArray(data) ||
      data.id !== club.id
    ) {
      throw new Error("Modification inter-clubs non confirmée.");
    }
  },
  async updateClub(club: Club) {
    // The information editor still uses the implicit business-club context.
    // Never accept a foreign club ID from a stale form or visual preview.
    const authorizedClubId = await currentClubId();
    if (!authorizedClubId || club.id !== authorizedClubId) {
      throw new Error("Modification interdite pour le club sélectionné.");
    }
    const { data, error } = await supabase
      .from("clubs")
      .update({
        name: club.name,
        logo_url: club.logoUrl || null,
        hero_image_url: club.heroImageUrl || null,
        primary_color: club.primaryColor,
        secondary_color: club.secondaryColor,
        accent_color: club.accentColor,
        neutral_color: club.neutralColor,
        address: club.address || null,
        phone: club.phone || null,
        email: club.email || null,
        website: club.website || null,
        social_links: club.socialLinks || null,
        affiliation_number: club.affiliationNumber || null,
        notes: club.notes || null,
        founded_year: club.foundedYear.trim() || null,
        tagline: club.tagline.trim() || null,
        presentation_title: club.presentationTitle.trim() || null,
        presentation_text: club.presentationText.trim() || null,
      })
      .eq("id", authorizedClubId)
      .select("id");
    if (error) throw error;
    if (!data || data.length !== 1 || data[0].id !== authorizedClubId) {
      throw new Error("Enregistrement non autorisé ou non effectué.");
    }
  },
  async sportSetup(
    operation: ClubSportSetupOperation,
    payload: Record<string, unknown> = {},
    scopedClubId?: string,
  ): Promise<ClubSportSetup> {
    const clubId = scopedClubId ?? (await currentClubId());
    if (!clubId) throw new Error("Club requis.");
    const { data, error } = await supabase.rpc("admin_club_sport_setup", {
      target_club_id: clubId,
      operation,
      payload,
      use_platform_lease: scopedClubId !== undefined,
    });
    if (error) {
      if (error.code === "23505")
        throw new Error("Ce nom est déjà utilisé. Choisissez un nom distinct.");
      throw new Error(error.message || "Configuration du club refusée.");
    }
    const result = data as ClubSportSetup | null;
    if (
      result?.clubId !== clubId ||
      typeof result.canManageResources !== "boolean" ||
      !Array.isArray(result.seasons) ||
      !Array.isArray(result.resources)
    )
      throw new Error("Réponse du club sélectionné non conforme.");
    return result;
  },
  async listSeasons(): Promise<Season[]> {
    const clubId = await currentClubId();
    const { data, error } = await supabase
      .from("club_seasons")
      .select("*")
      .eq("club_id", clubId)
      .order("starts_on", { ascending: false });
    if (error) throw error;
    return (data ?? []).map((row: any) => ({
      id: row.id,
      name: row.name,
      startsOn: row.starts_on,
      endsOn: row.ends_on,
      isActive: row.is_active,
    }));
  },
  async createSeason(value: Omit<Season, "id">) {
    const clubId = await currentClubId();
    const { error } = await supabase.from("club_seasons").insert({
      club_id: clubId,
      name: value.name,
      starts_on: value.startsOn,
      ends_on: value.endsOn,
      is_active: value.isActive,
    });
    if (error) throw error;
  },
  async deleteSeason(id: string) {
    const { error } = await supabase.from("club_seasons").delete().eq("id", id);
    if (error) throw error;
  },
  async getReservationPrices(): Promise<ReservationPrices> {
    const { data, error } = await supabase.rpc("admin_get_reservation_prices");
    if (error) throw error;

    const row = (data as ReservationPricesRow[] | null)?.[0];
    if (!row) throw new Error("Tarifs de réservation introuvables.");

    return {
      licenseePriceCents: row.licensee_price_cents,
      publicPriceCents: row.public_price_cents,
    };
  },
  async updateReservationPrices(value: ReservationPrices): Promise<void> {
    const { error } = await supabase.rpc("admin_update_reservation_prices", {
      new_licensee_price_cents: value.licenseePriceCents,
      new_public_price_cents: value.publicPriceCents,
    });
    if (error) throw error;
  },
};
