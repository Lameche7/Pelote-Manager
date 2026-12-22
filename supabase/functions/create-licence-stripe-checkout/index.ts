import { createClient } from "npm:@supabase/supabase-js@2.49.4";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: cors });
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (request) => {
  if (request.method === "OPTIONS")
    return new Response(null, { headers: cors });
  if (request.method !== "POST")
    return json({ error: "Méthode interdite." }, 405);
  try {
    // Reuse the already configured, live Stripe Connect integration. No test
    // charges, no client-provided account, amount, product or redirect.
    const mode = Deno.env.get("TOURNAMENT_STRIPE_MODE");
    const key = Deno.env.get("TOURNAMENT_STRIPE_SECRET_KEY");
    const url = Deno.env.get("SUPABASE_URL");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const applicationUrl = Deno.env.get("APPLICATION_URL");
    if (
      mode !== "live" ||
      !key ||
      !/^(sk|rk)_live_/.test(key) ||
      !url ||
      !serviceKey ||
      !applicationUrl
    )
      return json({ error: "Paiement Stripe indisponible." }, 503);
    const origin = new URL(applicationUrl);
    if (origin.protocol !== "https:" || origin.username || origin.password)
      return json({ error: "Paiement Stripe indisponible." }, 503);
    const token = request.headers
      .get("authorization")
      ?.match(/^Bearer (\S+)$/i)?.[1];
    if (!token) return json({ error: "Authentification requise." }, 401);
    const admin = createClient(url, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: auth, error: authError } = await admin.auth.getUser(token);
    if (authError || !auth.user || auth.user.is_anonymous)
      return json({ error: "Authentification requise." }, 401);
    const { paymentId } = await request.json();
    if (typeof paymentId !== "string" || !uuid.test(paymentId))
      return json({ error: "Paiement invalide." }, 400);
    const { data: attempt, error } = await admin.rpc(
      "get_licence_stripe_checkout",
      {
        target_actor_id: auth.user.id,
        target_payment_id: paymentId,
      },
    );
    if (error || !attempt)
      return json({ error: "Paiement indisponible pour cette licence." }, 409);
    if (attempt.status === "paid") return json({ status: "paid" });
    if (attempt.status !== "pending")
      return json({ error: "Paiement en cours de vérification." }, 409);
    if (
      !uuid.test(attempt.club_id) ||
      attempt.payment_id !== paymentId ||
      !/^acct_[A-Za-z0-9]+$/.test(attempt.stripe_account_id) ||
      !Number.isSafeInteger(attempt.amount_cents) ||
      attempt.amount_cents <= 0
    )
      return json({ error: "Paiement incohérent." }, 502);
    const headers = {
      Authorization: "Bearer " + key,
      "Stripe-Account": attempt.stripe_account_id,
      "Stripe-Version": "2025-02-24.acacia",
    };
    const returnUrl = new URL("/mon-espace/licence", origin);
    returnUrl.searchParams.set("clubId", attempt.club_id);
    const form = new URLSearchParams({
      mode: "payment",
      "payment_method_types[0]": "card",
      "line_items[0][price_data][currency]": "eur",
      "line_items[0][price_data][unit_amount]": String(attempt.amount_cents),
      "line_items[0][price_data][product_data][name]": "Licence Pilotoki",
      "line_items[0][quantity]": "1",
      "metadata[attempt_id]": paymentId,
      "metadata[pilotoki_licence]": "1",
      "payment_intent_data[metadata][attempt_id]": paymentId,
      "payment_intent_data[metadata][pilotoki_licence]": "1",
      client_reference_id: paymentId,
      success_url: returnUrl.href,
      cancel_url: returnUrl.href,
      "adaptive_pricing[enabled]": "false",
    });
    const sessionId = attempt.stripe_session_id;
    const age = Date.now() - Date.parse(attempt.created_at);
    if (!sessionId && (!Number.isFinite(age) || age < 0 || age > 20 * 3600000))
      return json(
        {
          error:
            "Vérification nécessaire. Contactez votre club avant tout nouveau paiement.",
        },
        409,
      );
    // A session remains unique even if creation timed out. Use the same key
    // within Stripe's guaranteed idempotency window, never replace blindly.
    const stripeResponse = sessionId
      ? await fetch(
          "https://api.stripe.com/v1/checkout/sessions/" +
            encodeURIComponent(sessionId),
          { headers, signal: AbortSignal.timeout(15000) },
        )
      : await fetch("https://api.stripe.com/v1/checkout/sessions", {
          method: "POST",
          headers: {
            ...headers,
            "Content-Type": "application/x-www-form-urlencoded",
            "Idempotency-Key": "pilotoki-licence-" + paymentId,
          },
          body: form,
          signal: AbortSignal.timeout(15000),
        });
    if (!stripeResponse.ok)
      return json({ error: "Session de paiement indisponible." }, 502);
    const session = await stripeResponse.json();
    if (
      session.object !== "checkout.session" ||
      session.mode !== "payment" ||
      session.livemode !== true ||
      session.amount_total !== attempt.amount_cents ||
      session.currency !== "eur" ||
      session.client_reference_id !== paymentId ||
      session.metadata?.attempt_id !== paymentId ||
      session.metadata?.pilotoki_licence !== "1" ||
      typeof session.id !== "string" ||
      !session.id.startsWith("cs_live_") ||
      (sessionId && session.id !== sessionId)
    )
      return json({ error: "Session de paiement incohérente." }, 502);
    if (session.status !== "open" || session.payment_status !== "unpaid")
      return json(
        {
          error: "Paiement en cours de vérification. Actualisez votre dossier.",
        },
        409,
      );
    const redirect = new URL(session.url);
    if (
      redirect.protocol !== "https:" ||
      redirect.hostname !== "checkout.stripe.com"
    )
      return json({ error: "Lien de paiement invalide." }, 502);
    const { data: saved, error: saveError } = await admin.rpc(
      "register_licence_stripe_checkout",
      {
        target_payment_id: paymentId,
        account_id: attempt.stripe_account_id,
        session_id: session.id,
      },
    );
    if (saveError || !saved)
      return json({ error: "Vérification du paiement nécessaire." }, 409);
    return json({ status: "open", redirectUrl: redirect.href });
  } catch {
    return json({ error: "Impossible de préparer le paiement." }, 500);
  }
});
