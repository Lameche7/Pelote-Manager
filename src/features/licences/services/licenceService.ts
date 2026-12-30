import { supabase } from "@/infrastructure/supabase/client";

export type LicenceRequestType = "renewal" | "first_application";
export type LicenceRequestStatus =
  | "pending_documents"
  | "pending_payment"
  | "ready_for_review"
  | "document_rejected"
  | "approved"
  | "licensed"
  | "cancelled";

export type LicencePayment = {
  id: string;
  status: string;
  amountCents: number;
  redirectUrl: string | null;
  paidAt: string | null;
  expiresAt: string;
};

export type LicencePaymentMode = "helloasso" | "stripe";
// Historical campaigns may still have the retired test value.
export type StoredLicencePaymentMode = LicencePaymentMode | "test";

export type PreparedLicencePayment = {
  paymentId: string;
  mode: LicencePaymentMode;
  redirectUrl?: string;
  alreadyPaid?: boolean;
};

export type LicenceClubOption = {
  clubId: string;
  clubName: string;
  memberId: string | null;
  isDefault: boolean;
  campaignId: string;
  seasonName: string;
  campaignIsOpen: boolean;
};

export type LicencePortal = {
  clubId?: string;
  campaign: null | {
    id: string;
    clubId: string;
    seasonId: string;
    seasonName: string;
    isOpen: boolean;
    opensAt: string | null;
    closesAt: string | null;
    renewalPriceCents: number;
    firstApplicationPriceCents: number;
    applicationFormPath: string | null;
    instructions: string | null;
    paymentMode: StoredLicencePaymentMode;
    paymentAvailable?: boolean;
  };
  member: null | {
    id: string;
    licenceNumber: string;
    firstName: string;
    lastName: string;
  };
  licensedForCampaign?: boolean;
  recommendedType: LicenceRequestType;
  request: null | {
    id: string;
    type: LicenceRequestType;
    status: LicenceRequestStatus;
    amountCents: number;
    firstName: string;
    lastName: string;
    birthDate: string | null;
    gender: "male" | "female" | null;
    email: string;
    phone: string | null;
    documentPath: string | null;
    documentOriginalName: string | null;
    documentUploadedAt: string | null;
    rejectionReason: string | null;
    createdAt: string;
    payment: LicencePayment | null;
  };
};

export type AdminLicenceSettings = {
  clubId: string;
  paymentMethods: LicencePaymentMode[];
  seasons: Array<{
    id: string;
    name: string;
    startsOn: string;
    endsOn: string;
    isActive: boolean;
  }>;
  campaigns: Array<{
    id: string;
    seasonId: string;
    isOpen: boolean;
    opensAt: string | null;
    closesAt: string | null;
    renewalPriceCents: number;
    firstApplicationPriceCents: number;
    applicationFormPath: string | null;
    instructions: string | null;
    paymentMode: StoredLicencePaymentMode;
    updatedAt: string;
  }>;
};

export type AdminLicenceCampaignSummary = {
  seasonId: string;
  previousSeasonName: string | null;
  previousLicensed: number | null;
  previousStarted: number;
  previousRenewed: number;
  previousNotStarted: number;
  currentLicensed: number;
  receivedCents: number;
  simulatedCents: number;
  cancelledReceivedCents: number;
  remainingCents: number;
};

export type LicenceRenewalCandidate = {
  id: string;
  firstName: string;
  lastName: string;
  licenceNumber: string;
};

export type LicenceMemberWithoutRequest = LicenceRenewalCandidate & {
  isActive: boolean;
  registered: boolean;
};

export type ManualLicencePaymentMethod =
  "cash" | "cheque" | "transfer" | "other";

export type AdminLicenceRequest = {
  id: string;
  campaignId: string;
  seasonId: string;
  seasonName: string;
  profileId: string | null;
  memberId: string | null;
  type: LicenceRequestType;
  status: LicenceRequestStatus;
  amountCents: number;
  firstName: string;
  lastName: string;
  birthDate: string | null;
  gender: string | null;
  email: string;
  phone: string | null;
  licenceNumber: string | null;
  documentPath: string | null;
  documentOriginalName: string | null;
  documentUploadedAt: string | null;
  rejectionReason: string | null;
  createdAt: string;
  paymentStatus: string | null;
  paymentProvider?: string | null;
  manualPaymentMethod?: ManualLicencePaymentMethod | null;
  paidAt: string | null;
};

type RpcResult = { data: unknown; error: { message: string } | null };
type RpcCaller = (
  name: string,
  args?: Record<string, unknown>,
) => Promise<RpcResult>;
const rpc = supabase.rpc.bind(supabase) as unknown as RpcCaller;

const value = <T>({ data, error }: RpcResult): T => {
  if (error) throw new Error(error.message);
  if (data === null) throw new Error("Réponse Supabase vide.");
  return data as T;
};

const edgeFunctionErrorMessage = async (error: unknown) => {
  const fallback =
    error instanceof Error && error.message
      ? error.message
      : "Erreur lors de l’appel au service de paiement.";

  if (!error || typeof error !== "object" || !("context" in error)) {
    return fallback;
  }

  const context = (error as { context?: unknown }).context;
  if (!(context instanceof Response)) return fallback;

  try {
    const payload = (await context.clone().json()) as {
      error?: unknown;
      message?: unknown;
    };
    if (typeof payload.error === "string" && payload.error.trim()) {
      return payload.error.trim();
    }
    if (typeof payload.message === "string" && payload.message.trim()) {
      return payload.message.trim();
    }
  } catch {
    // Le corps n'est pas forcément du JSON.
  }

  try {
    const text = (await context.clone().text()).trim();
    if (text) return text;
  } catch {
    // On conserve le message Supabase générique en dernier recours.
  }

  return fallback;
};

const signedUrl = async (path: string, expiresIn = 300) => {
  const { data, error } = await supabase.storage
    .from("licence-documents")
    .createSignedUrl(path, expiresIn);
  if (error) throw new Error(error.message);
  return data.signedUrl;
};

export const licenceService = {
  listMyClubs: async (): Promise<LicenceClubOption[]> => {
    const rows = value<
      Array<{
        club_id: string;
        club_name: string;
        member_id: string | null;
        is_default: boolean;
        campaign_id: string;
        season_name: string;
        campaign_is_open: boolean;
      }>
    >(await rpc("list_my_licence_clubs"));

    return rows.map((row) => ({
      clubId: row.club_id,
      clubName: row.club_name,
      memberId: row.member_id,
      isDefault: row.is_default,
      campaignId: row.campaign_id,
      seasonName: row.season_name,
      campaignIsOpen: row.campaign_is_open,
    }));
  },

  getMyPortal: async (clubId: string) => {
    const claim = await rpc("claim_my_licence_renewal", {
      target_club_id: clubId,
    });
    if (claim.error) throw new Error(claim.error.message);
    return value<LicencePortal>(
      await rpc("get_my_licence_portal_for_club", { target_club_id: clubId }),
    );
  },

  getPaymentMode: async (paymentId: string): Promise<LicencePaymentMode> => {
    const mode = value<string>(
      await rpc("get_licence_payment_mode", {
        target_payment_id: paymentId,
      }),
    );
    if (mode === "helloasso" || mode === "stripe") return mode;
    throw new Error("Le paiement de cette campagne n’est pas configuré.");
  },

  startMyRequest: async (
    clubId: string,
    payload: Record<string, unknown> = {},
  ) =>
    value<string>(
      await rpc("start_my_licence_request_for_club", {
        target_club_id: clubId,
        payload,
      }),
    ),

  uploadMyDocument: async (requestId: string, file: File) => {
    const {
      data: { user },
      error: userError,
    } = await supabase.auth.getUser();
    if (userError || !user) throw new Error("Connexion requise.");
    const allowedTypes = [
      "application/pdf",
      "image/jpeg",
      "image/png",
      "image/webp",
    ];
    const extensionTypes: Record<string, string> = {
      pdf: "application/pdf",
      jpg: "image/jpeg",
      jpeg: "image/jpeg",
      png: "image/png",
      webp: "image/webp",
    };
    const reportedType = file.type.toLowerCase();
    const mimeType =
      reportedType === "image/jpg"
        ? "image/jpeg"
        : !reportedType || reportedType === "application/octet-stream"
          ? extensionTypes[
              file.name.trim().split(".").pop()?.toLowerCase() ?? ""
            ]
          : reportedType;
    if (!mimeType || !allowedTypes.includes(mimeType)) {
      throw new Error("Choisissez un PDF ou une image JPEG, PNG ou WebP.");
    }
    if (!file.name.trim() || file.size === 0 || file.size > 10 * 1024 * 1024) {
      throw new Error(
        "Le document doit être non vide et ne pas dépasser 10 Mo.",
      );
    }
    const path = `requests/${user.id}/${requestId}/document`;
    const { error: uploadError } = await supabase.storage
      .from("licence-documents")
      .upload(path, file, { upsert: true, contentType: mimeType });
    if (uploadError)
      throw new Error(
        `Le fichier n’a pas pu être envoyé : ${uploadError.message}`,
      );
    const result = await rpc("attach_my_licence_document", {
      target_request_id: requestId,
      target_path: path,
      original_name: file.name.trim(),
      mime_type: mimeType,
    });
    if (result.error)
      throw new Error(
        `Le document n’a pas pu être associé à la licence : ${result.error.message}`,
      );
  },

  preparePayment: async (
    requestId: string,
  ): Promise<PreparedLicencePayment> => {
    // Évite de laisser indéfiniment le bouton désactivé si une requête ne répond pas.
    const withTimeout = async <T>(
      operation: Promise<T>,
      step: string,
    ): Promise<T> => {
      let timeoutId: ReturnType<typeof setTimeout> | undefined;
      try {
        return await Promise.race([
          operation,
          new Promise<never>((_, reject) => {
            timeoutId = setTimeout(
              () =>
                reject(
                  new Error(
                    `Délai dépassé pendant ${step}. Aucun paiement confirmé. Vérifiez son statut avant de réessayer.`,
                  ),
                ),
              15000,
            );
          }),
        ]);
      } finally {
        if (timeoutId) clearTimeout(timeoutId);
      }
    };
    const result = value<
      Array<{
        payment_id: string;
        status: string;
        redirect_url: string | null;
      }>
    >(
      await withTimeout(
        rpc("prepare_my_licence_payment", {
          target_request_id: requestId,
        }),
        "la préparation de la licence",
      ),
    );
    const paymentId = result[0]?.payment_id;
    if (!paymentId) throw new Error("Paiement introuvable.");

    const mode = await withTimeout(
      licenceService.getPaymentMode(paymentId),
      "la vérification du mode de paiement",
    );
    if (result[0]?.status === "paid")
      return { paymentId, mode, alreadyPaid: true };

    const existingRedirectUrl = result[0]?.redirect_url;
    if (mode === "helloasso" && existingRedirectUrl) {
      return { paymentId, mode, redirectUrl: existingRedirectUrl };
    }

    const { data, error } = await withTimeout(
      supabase.functions.invoke(
        mode === "stripe"
          ? "create-licence-stripe-checkout"
          : "create-helloasso-checkout",
        {
          body: { paymentId },
        },
      ),
      "la connexion au prestataire de paiement",
    );
    if (error) throw new Error(await edgeFunctionErrorMessage(error));
    const redirectUrl = (data as { redirectUrl?: string } | null)?.redirectUrl;
    if ((data as { status?: string } | null)?.status === "paid")
      return { paymentId, mode, alreadyPaid: true };
    if (!redirectUrl)
      throw new Error(
        "Le paiement est en cours de vérification. Actualisez votre dossier avant de réessayer.",
      );
    return { paymentId, mode, redirectUrl };
  },

  getTemplateUrl: (path: string) => signedUrl(path, 600),
  getDocumentUrl: (path: string, scopedClubId?: string) =>
    signedUrl(path, scopedClubId ? 60 : 300),

  getAdminSettings: async (scopedClubId?: string) =>
    value<AdminLicenceSettings>(
      scopedClubId
        ? await rpc("platform_admin_get_licence_settings", {
            target_club_id: scopedClubId,
          })
        : await rpc("admin_get_licence_settings"),
    ),

  saveCampaign: async (
    input: {
      seasonId: string;
      isOpen: boolean;
      renewalPriceCents: number;
      firstApplicationPriceCents: number;
      opensAt: string | null;
      closesAt: string | null;
      applicationFormPath: string | null;
      instructions: string | null;
      paymentMode: LicencePaymentMode;
    },
    scopedClubId?: string,
  ) =>
    value<string>(
      await rpc(
        scopedClubId
          ? "platform_admin_save_licence_campaign"
          : "admin_save_licence_campaign",
        {
          ...(scopedClubId ? { target_club_id: scopedClubId } : {}),
          target_season_id: input.seasonId,
          target_is_open: input.isOpen,
          target_renewal_price_cents: input.renewalPriceCents,
          target_first_application_price_cents:
            input.firstApplicationPriceCents,
          target_opens_at: input.opensAt,
          target_closes_at: input.closesAt,
          target_application_form_path: input.applicationFormPath,
          target_instructions: input.instructions,
          target_payment_mode: input.paymentMode,
        },
      ),
    ),

  uploadTemplate: async (clubId: string, seasonId: string, file: File) => {
    const path = `templates/${clubId}/${seasonId}/application-form.pdf`;
    const { error } = await supabase.storage
      .from("licence-documents")
      .upload(path, file, {
        upsert: true,
        contentType: "application/pdf",
      });
    if (error) throw new Error(error.message);
    return path;
  },

  getAdminCampaignSummary: async (clubId: string, scopedClubId?: string) => {
    if (scopedClubId && scopedClubId !== clubId)
      throw new Error("Club incorrect.");
    return value<AdminLicenceCampaignSummary[]>(
      await rpc(
        scopedClubId
          ? "platform_admin_get_licence_campaign_summary"
          : "admin_get_licence_campaign_summary",
        {
          target_club_id: clubId,
        },
      ),
    );
  },

  listAdminRequests: async (scopedClubId?: string) =>
    value<AdminLicenceRequest[]>(
      scopedClubId
        ? await rpc("platform_admin_list_licence_requests", {
            target_club_id: scopedClubId,
          })
        : await rpc("admin_list_licence_requests"),
    ),

  listMembersWithoutRequest: async (clubId: string, seasonId: string) =>
    value<LicenceMemberWithoutRequest[]>(
      await rpc("admin_list_members_without_licence_request", {
        target_club_id: clubId,
        target_season_id: seasonId,
      }),
    ),

  searchRenewalCandidates: async (
    clubId: string,
    seasonId: string,
    search: string,
  ) =>
    value<LicenceRenewalCandidate[]>(
      await rpc("admin_search_licence_renewal_candidates", {
        target_club_id: clubId,
        target_season_id: seasonId,
        search_text: search,
      }),
    ),

  createAdminRenewal: async (
    clubId: string,
    seasonId: string,
    memberId: string,
  ) =>
    value<string>(
      await rpc("admin_create_licence_renewal", {
        target_club_id: clubId,
        target_season_id: seasonId,
        target_member_id: memberId,
      }),
    ),

  setManualPayment: async (
    clubId: string,
    requestId: string,
    action: "record" | "cancel",
    method: string | null,
    paidOn: string | null,
    note: string,
  ) => {
    const result = await rpc("admin_set_licence_manual_payment", {
      target_club_id: clubId,
      target_request_id: requestId,
      target_action: action,
      target_method: method,
      target_paid_on: paidOn,
      target_note: note,
    });
    if (result.error) throw new Error(result.error.message);
  },

  uploadAdminDocument: async (
    request: AdminLicenceRequest,
    file: File,
    scopedClubId?: string,
  ) => {
    const extensionTypes: Record<string, string> = {
      pdf: "application/pdf",
      jpg: "image/jpeg",
      jpeg: "image/jpeg",
      png: "image/png",
      webp: "image/webp",
    };
    const reported = file.type.toLowerCase();
    const mimeType =
      reported === "image/jpg"
        ? "image/jpeg"
        : !reported || reported === "application/octet-stream"
          ? extensionTypes[file.name.split(".").pop()?.toLowerCase() ?? ""]
          : reported;
    if (
      !["application/pdf", "image/jpeg", "image/png", "image/webp"].includes(
        mimeType,
      )
    ) {
      throw new Error("Choisissez un PDF ou une image JPEG, PNG ou WebP.");
    }
    if (!file.name.trim() || file.size === 0 || file.size > 10 * 1024 * 1024)
      throw new Error(
        "Le document doit être non vide et ne pas dépasser 10 Mo.",
      );
    const ownerId = request.profileId ?? request.memberId;
    if (!ownerId) throw new Error("Identité du dossier introuvable.");
    const path = `requests/${ownerId}/${request.id}/admin-${crypto.randomUUID()}`;
    const { error } = await supabase.storage
      .from("licence-documents")
      .upload(path, file, { upsert: false, contentType: mimeType });
    if (error) throw new Error(error.message);
    const result = await rpc(
      scopedClubId
        ? "platform_admin_attach_licence_document"
        : "admin_attach_licence_document",
      {
        ...(scopedClubId ? { target_club_id: scopedClubId } : {}),
        target_request_id: request.id,
        target_path: path,
        original_name: file.name,
        mime_type: mimeType,
      },
    );
    if (result.error) throw new Error(result.error.message);
  },

  review: async (
    requestId: string,
    action: "approve" | "reject" | "mark_licensed",
    reason?: string,
    licenceNumber?: string,
    scopedClubId?: string,
  ) => {
    const result = await rpc(
      scopedClubId
        ? "platform_admin_review_licence_request"
        : "admin_review_licence_request",
      {
        ...(scopedClubId ? { target_club_id: scopedClubId } : {}),
        target_request_id: requestId,
        target_action: action,
        target_reason: reason ?? null,
        target_licence_number: licenceNumber ?? null,
      },
    );
    if (result.error) throw new Error(result.error.message);
  },
};
