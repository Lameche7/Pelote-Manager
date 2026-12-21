import { createClient } from "npm:@supabase/supabase-js@2";
import {
  classifySharedAccess,
  coordinateSharedAccessTransition,
  deriveSharedAccessCommand,
  matchesSharedAccessCommand,
  parseAccessState,
} from "./accessTransition.ts";

const origin = "https://app.pelotemanager.fr";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const moduleKeys = [
  "tournaments",
  "tournamentPlanning",
  "registrations",
  "tournamentRefereeing",
  "payments",
  "communication",
  "reservations",
  "championships",
  "licences",
  "tv",
  "live",
  "volunteers",
];

function isProfile(value: unknown): value is Record<string, boolean> {
  if (!value || typeof value !== "object" || Array.isArray(value)) return false;
  const profile = value as Record<string, unknown>;
  return (
    Object.keys(profile).length === moduleKeys.length &&
    moduleKeys.every((key) => typeof profile[key] === "boolean") &&
    moduleKeys.some((key) => profile[key] === true)
  );
}

function cors(request: Request) {
  const requestOrigin = request.headers.get("Origin");
  const allowed = [
    origin,
    ...(Deno.env.get("PLATFORM_ALLOWED_ORIGINS") ?? "").split(","),
  ].map((item) => item.trim());
  return {
    "Access-Control-Allow-Origin":
      requestOrigin && allowed.includes(requestOrigin) ? requestOrigin : origin,
    "Access-Control-Allow-Headers":
      "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Cache-Control": "no-store",
    Vary: "Origin",
  };
}

function reply(request: Request, status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors(request), "Content-Type": "application/json" },
  });
}

// Deploy ONLY on the platform project, with JWT verification enabled.
// Both service credentials remain in the Edge Function environment.
Deno.serve(async (request: Request): Promise<Response> => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors(request) });
  }
  if (request.method !== "POST")
    return reply(request, 405, { error: "Méthode refusée" });
  const token = /^Bearer ([^\s]+)$/i.exec(
    request.headers.get("Authorization") ?? "",
  )?.[1];
  if (!token) return reply(request, 401, { error: "Connexion requise" });

  const platformUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const platformKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const businessUrl = Deno.env.get("BUSINESS_SUPABASE_URL");
  const businessKey = Deno.env.get("BUSINESS_SUPABASE_SERVICE_ROLE_KEY");
  if (
    !platformUrl ||
    !anonKey ||
    !platformKey ||
    !businessUrl ||
    !businessKey
  ) {
    return reply(request, 503, { error: "Service non configuré" });
  }
  const enabled = Deno.env.get("PLATFORM_SHARED_ONBOARDING_ENABLED") === "true";
  const accessEnabled =
    enabled && Deno.env.get("PLATFORM_SHARED_ACCESS_ENABLED") === "true";
  try {
    const session = createClient(platformUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: `Bearer ${token}` } },
    });
    const identity = await session.auth.getUser(token);
    const actor = identity.data.user;
    if (identity.error || !actor)
      return reply(request, 401, { error: "Session invalide" });
    const role = await session.rpc("platform_is_admin");
    if (role.error || role.data !== true)
      return reply(request, 403, { error: "Super-admin requis" });

    const payload = await request.json().catch(() => null);
    if (
      !payload ||
      !["inspect", "provision", "setAccess"].includes(payload.action) ||
      typeof payload.clubId !== "string" ||
      !uuid.test(payload.clubId)
    ) {
      return reply(request, 400, { error: "Demande invalide" });
    }
    const central = createClient(platformUrl, platformKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const business = createClient(businessUrl, businessKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const checkReadiness = async (businessClubId: string): Promise<boolean> => {
      const result = await business.rpc(
        "business_get_shared_onboarding_readiness",
        {
          target_platform_club_id: payload.clubId,
          target_business_club_id: businessClubId,
        },
      );
      if (result.error || typeof result.data !== "boolean")
        throw new Error("Business readiness unavailable");
      return result.data;
    };

    if (payload.action === "inspect" || payload.action === "setAccess") {
      if (payload.action === "setAccess" && !accessEnabled)
        return reply(request, 503, { error: "Pause métier désactivée" });
      const row = await central
        .from("platform_clubs")
        .select(
          "id,status,source_registration_request_id,supabase_project_ref,deployment_url,vercel_project_name",
        )
        .eq("id", payload.clubId)
        .maybeSingle();
      if (row.error) throw row.error;
      if (!row.data) return reply(request, 404, { error: "Club introuvable" });
      const entry = await central
        .from("platform_shared_onboardings")
        .select(
          "modules,phase,business_club_id,business_access_paused,business_access_revision,pending_access_paused,pending_access_revision",
        )
        .eq("platform_club_id", payload.clubId)
        .maybeSingle();
      if (entry.error) throw entry.error;
      const eligible = Boolean(
        row.data.source_registration_request_id &&
        !row.data.supabase_project_ref &&
        !row.data.deployment_url &&
        !row.data.vercel_project_name &&
        ["provisioning", "trial"].includes(row.data.status),
      );
      const firstAdminReady = entry.data?.business_club_id
        ? await checkReadiness(entry.data.business_club_id)
        : null;
      let accessState = null;
      let pauseBlockers: number | null = null;
      let accessCommand = null;
      if (entry.data?.business_club_id) {
        const observed = await business.rpc(
          "business_get_shared_access_state",
          {
            target_platform_club_id: payload.clubId,
            target_business_club_id: entry.data.business_club_id,
          },
        );
        if (observed.error) throw observed.error;
        const actual = parseAccessState(observed.data);
        accessState = classifySharedAccess(entry.data, actual);
        if (
          entry.data.phase === "ready" &&
          ["trial", "active", "suspended"].includes(row.data.status)
        ) {
          const blockers = await business.rpc(
            "business_get_shared_pause_blocker_count",
            {
              target_platform_club_id: payload.clubId,
              target_business_club_id: entry.data.business_club_id,
            },
          );
          if (
            blockers.error ||
            typeof blockers.data !== "number" ||
            !Number.isSafeInteger(blockers.data) ||
            blockers.data < 0
          )
            throw new Error("Pause prerequisites unavailable");
          pauseBlockers = blockers.data;
          if (accessEnabled)
            accessCommand = deriveSharedAccessCommand(
              entry.data,
              actual,
              firstAdminReady === true,
              pauseBlockers,
            );
        }
      }
      if (payload.action === "setAccess") {
        if (
          !accessCommand ||
          !matchesSharedAccessCommand(payload, accessCommand)
        )
          return reply(request, 409, {
            error: "État modifié ou prérequis non satisfaits. Actualisez.",
          });
        const state = await coordinateSharedAccessTransition({
          central: async (name, args) => {
            const result = await central.rpc(name, args);
            if (result.error) throw result.error;
            return result.data;
          },
          business: async (name, args) => {
            const result = await business.rpc(name, args);
            if (result.error) throw result.error;
            return result.data;
          },
          clubId: payload.clubId,
          actorId: actor.id,
          ...accessCommand,
        });
        return reply(request, 200, state);
      }
      return reply(request, 200, {
        eligible,
        enabled,
        accessEnabled,
        onboarding: entry.data,
        firstAdminReady,
        accessState,
        pauseBlockers,
        accessCommand,
      });
    }

    if (!enabled)
      return reply(request, 503, { error: "Intégration partagée désactivée" });
    if (!isProfile(payload.modules) || payload.confirm !== true) {
      return reply(request, 400, {
        error: "Sélection explicite des modules requise",
      });
    }

    // Only the commercial club id and chosen modules originate from the
    // browser. The service obtains the approved application and slug itself.
    const preparation = await central.rpc(
      "platform_prepare_shared_onboarding",
      {
        target_club_id: payload.clubId,
        actor_id: actor.id,
        requested_modules: payload.modules,
      },
    );
    if (preparation.error)
      return reply(request, 409, {
        error: "Demande non éligible ou déjà configurée",
      });
    const plan = preparation.data;
    if (
      !plan ||
      !uuid.test(plan.requestId) ||
      typeof plan.slug !== "string" ||
      !isProfile(plan.modules)
    )
      throw new Error("Invalid preparation");
    if (plan.phase === "ready") {
      if (
        !uuid.test(plan.businessClubId) ||
        !(await checkReadiness(plan.businessClubId))
      )
        return reply(request, 409, {
          error: "Rattachement administrateur à vérifier manuellement",
        });
      return reply(request, 200, {
        phase: "ready",
        businessClubId: plan.businessClubId,
      });
    }
    const created = await business.rpc("business_prepare_shared_club", {
      target_platform_club_id: payload.clubId,
      target_request_id: plan.requestId,
      target_slug: plan.slug,
      requested_modules: plan.modules,
    });
    if (created.error)
      return reply(request, 409, {
        error: "Création métier refusée. Vérification requise.",
      });
    if (
      !created.data ||
      !uuid.test(created.data.clubId) ||
      typeof created.data.firstAdminReady !== "boolean"
    )
      throw new Error("Invalid business response");
    // On partial failure, retry the same immutable preparation. Neither the
    // business club nor its administrator is duplicated or overwritten.
    const finish = await central.rpc("platform_finish_shared_onboarding", {
      target_club_id: payload.clubId,
      actor_id: actor.id,
      target_business_club_id: created.data.clubId,
      first_admin_ready: created.data.firstAdminReady,
    });
    if (finish.error) throw finish.error;
    return reply(request, 200, finish.data);
  } catch {
    // No credentials, emails or database details are returned or logged.
    return reply(request, 503, {
      error:
        "Intégration indisponible. Réessayer ou vérifier la configuration.",
    });
  }
});
