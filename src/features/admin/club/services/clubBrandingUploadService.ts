import { supabase } from "@/infrastructure/supabase/client";

const BUCKET = "club-media";
const MIME_EXTENSIONS: Record<string, string> = {
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/webp": "webp",
};
const MAX_SIZE = 2 * 1024 * 1024;

export type BrandingImageKind = "logo" | "hero";

export const clubBrandingUploadService = {
  /** Upload only within the selected club's active platform lease.
   * The dedicated RPC revalidates the lease and the uploaded object's ownership.
   */
  async setForPlatformLease(
    clubId: string,
    kind: BrandingImageKind,
    file: File | null,
  ): Promise<string> {
    if (
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(
        clubId,
      )
    ) {
      throw new Error("Identifiant de club invalide.");
    }
    let path: string | null = null;
    let url: string | null = null;
    if (file) {
      const extension = MIME_EXTENSIONS[file.type];
      if (!extension) throw new Error("Utilisez une image PNG, JPEG ou WebP.");
      if (!file.size || file.size > MAX_SIZE) {
        throw new Error("L'image doit peser moins de 2 Mo.");
      }
      path = `${clubId}/dotation/platform-branding-${kind}-${crypto.randomUUID()}.${extension}`;
      const { error } = await supabase.storage.from(BUCKET).upload(path, file, {
        contentType: file.type,
        cacheControl: "3600",
        upsert: false,
      });
      if (error) throw error;
      url = supabase.storage.from(BUCKET).getPublicUrl(path).data.publicUrl;
    }
    const { data, error } = await supabase.rpc(
      "platform_admin_set_club_branding_image",
      {
        target_club_id: clubId,
        image_kind: kind,
        object_path: path,
        image_url: url,
      },
    );
    if (error) throw error;
    if (!data || data.id !== clubId) {
      throw new Error("Modification du club non confirmée.");
    }
    return String(
      (kind === "logo" ? data.logo_url : data.hero_image_url) ?? "",
    );
  },

  async upload(
    clubId: string,
    kind: BrandingImageKind,
    file: File,
  ): Promise<string> {
    const extension = MIME_EXTENSIONS[file.type];
    if (!extension) throw new Error("Utilisez une image PNG, JPEG ou WebP.");
    if (!file.size || file.size > MAX_SIZE) {
      throw new Error("L'image doit peser moins de 2 Mo.");
    }
    const { data: authorizedClubId, error: identityError } = await supabase.rpc(
      "admin_current_club_id",
    );
    if (identityError || authorizedClubId !== clubId) {
      throw new Error("Vous n'avez pas l'autorisation de modifier ce club.");
    }
    const path = `${clubId}/dotation/branding-${kind}-${crypto.randomUUID()}.${extension}`;
    const { error } = await supabase.storage.from(BUCKET).upload(path, file, {
      contentType: file.type,
      cacheControl: "3600",
      upsert: false,
    });
    if (error) throw error;
    return supabase.storage.from(BUCKET).getPublicUrl(path).data.publicUrl;
  },

  async discardUploadedImage(clubId: string, url: string): Promise<void> {
    const { data: authorizedClubId, error: identityError } = await supabase.rpc(
      "admin_current_club_id",
    );
    if (identityError || !authorizedClubId || authorizedClubId !== clubId) {
      throw new Error("Vous n'avez pas l'autorisation de modifier ce club.");
    }
    const publicPrefix = supabase.storage.from(BUCKET).getPublicUrl("")
      .data.publicUrl;
    const prefix = publicPrefix.endsWith("/")
      ? publicPrefix
      : `${publicPrefix}/`;
    if (!url.startsWith(prefix)) return;
    const path = url.slice(prefix.length);
    if (!path.startsWith(`${clubId}/dotation/branding-`)) return;
    await supabase.storage.from(BUCKET).remove([path]);
  },
};
