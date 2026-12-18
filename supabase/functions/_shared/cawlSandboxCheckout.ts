// Sandbox-only transport. No Edge Function, database mutation or live endpoint.
// A future caller must obtain these inputs from an authorised server-side attempt.
const origin = "https://payment.preprod.cawl-solutions.fr";
const uuid =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const identifier = /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/;
const encoder = new TextEncoder();

type Attempt = {
  environment: "sandbox";
  merchantId: string;
  apiKey: string;
  apiSecret: string;
  attemptId: string;
  amountCents: number;
};

type Dependencies = { request: typeof fetch; now: () => Date };

function validate(attempt: Attempt) {
  if (
    attempt.environment !== "sandbox" ||
    typeof attempt.merchantId !== "string" ||
    !identifier.test(attempt.merchantId) ||
    typeof attempt.apiKey !== "string" ||
    !/^[!-~]{1,256}$/.test(attempt.apiKey) ||
    attempt.apiKey.includes(":") ||
    typeof attempt.apiSecret !== "string" ||
    !attempt.apiSecret.trim() ||
    typeof attempt.attemptId !== "string" ||
    !uuid.test(attempt.attemptId) ||
    !Number.isSafeInteger(attempt.amountCents) ||
    attempt.amountCents <= 0 ||
    attempt.amountCents > 2147483647
  ) {
    throw new Error("Invalid CAWL sandbox attempt");
  }
}

function reference(attempt: Attempt) {
  return attempt.attemptId.replaceAll("-", "").toLowerCase();
}

async function call(
  attempt: Attempt,
  dependencies: Dependencies,
  method: "POST" | "GET",
  path: string,
  body?: unknown,
): Promise<unknown> {
  const date = dependencies.now().toUTCString();
  const contentType = method === "POST" ? "application/json" : "";
  const key = method === "POST" ? reference(attempt) : "";
  const extension = key ? `x-gcs-idempotence-key:${key}\n` : "";
  const canonical = `${method}\n${contentType}\n${date}\n${extension}${path}\n`;
  const secret = await crypto.subtle.importKey(
    "raw",
    encoder.encode(attempt.apiSecret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const bytes = new Uint8Array(
    await crypto.subtle.sign("HMAC", secret, encoder.encode(canonical)),
  );
  const signature = btoa(String.fromCharCode(...bytes));
  const headers: Record<string, string> = {
    Authorization: `GCS v1HMAC:${attempt.apiKey}:${signature}`,
    Date: date,
    "Content-Type": contentType,
    Accept: "application/json",
  };
  if (key) headers["X-GCS-Idempotence-Key"] = key;
  const response = await dependencies.request(`${origin}${path}`, {
    method,
    headers,
    redirect: "error",
    signal: AbortSignal.timeout(10000),
    ...(method === "POST" ? { body: JSON.stringify(body) } : {}),
  });
  if (!response.ok) throw new Error("CAWL request failed");
  return response.json();
}

function object(input: unknown): Record<string, unknown> {
  if (!input || typeof input !== "object" || Array.isArray(input)) return {};
  return input as Record<string, unknown>;
}

export async function createCawlSandboxCheckout(
  attempt: Attempt,
  dependencies: Dependencies,
): Promise<{ hostedCheckoutId: string; redirectUrl: string }> {
  validate(attempt);
  const callback = new URL(
    "https://app.pelotemanager.fr/cawl/tournament-return",
  );
  callback.searchParams.set("attempt", attempt.attemptId);
  try {
    const data = object(
      await call(
        attempt,
        dependencies,
        "POST",
        `/v2/${attempt.merchantId}/hostedcheckouts`,
        {
          order: {
            amountOfMoney: { amount: attempt.amountCents, currencyCode: "EUR" },
            references: { merchantReference: reference(attempt) },
          },
          hostedCheckoutSpecificInput: { returnUrl: callback.href },
          cardPaymentMethodSpecificInput: { authorizationMode: "SALE" },
          mobilePaymentMethodSpecificInput: { authorizationMode: "SALE" },
          redirectPaymentMethodSpecificInput: { requiresApproval: false },
        },
      ),
    );
    if (
      typeof data.hostedCheckoutId !== "string" ||
      !identifier.test(data.hostedCheckoutId) ||
      typeof data.redirectUrl !== "string" ||
      (data.merchantReference !== undefined &&
        data.merchantReference !== reference(attempt))
    ) {
      throw new Error("Invalid CAWL response");
    }
    const redirect = new URL(data.redirectUrl);
    if (
      redirect.origin !== origin ||
      redirect.username ||
      redirect.password ||
      !redirect.pathname.toLowerCase().startsWith("/hostedcheckout/")
    ) {
      throw new Error("Untrusted CAWL redirect");
    }
    return {
      hostedCheckoutId: data.hostedCheckoutId,
      redirectUrl: redirect.href,
    };
  } catch {
    // Even an ambiguous timeout may have created a checkout. Never retry here.
    throw new Error("CAWL checkout outcome requires reconciliation");
  }
}

// Read-only evidence. Does not confirm an actual registration or grant access.
// A future caller must persist the checkout ID against the original merchant,
// club, amount and attempt; a browser return alone cannot establish payment.
export async function inspectCawlSandboxCheckout(
  attempt: Attempt,
  hostedCheckoutId: string,
  dependencies: Dependencies,
): Promise<{ status: "captured" | "unverified"; paymentId?: string }> {
  validate(attempt);
  if (
    typeof hostedCheckoutId !== "string" ||
    !identifier.test(hostedCheckoutId)
  )
    throw new Error("Invalid CAWL checkout ID");
  try {
    const result = object(
      await call(
        attempt,
        dependencies,
        "GET",
        `/v2/${attempt.merchantId}/hostedcheckouts/${hostedCheckoutId}`,
      ),
    );
    const created = object(result.createdPaymentOutput);
    const payment = object(created.payment);
    const output = object(payment.paymentOutput);
    const amount = object(output.amountOfMoney);
    const refs = object(output.references);
    const state = object(payment.statusOutput);
    if (
      result.status === "PAYMENT_CREATED" &&
      created.paymentStatusCategory === "SUCCESSFUL" &&
      payment.status === "CAPTURED" &&
      state.statusCategory === "COMPLETED" &&
      state.statusCode === 9 &&
      amount.amount === attempt.amountCents &&
      amount.currencyCode === "EUR" &&
      refs.merchantReference === reference(attempt) &&
      typeof payment.id === "string" &&
      identifier.test(payment.id)
    ) {
      return { status: "captured", paymentId: payment.id };
    }
    // Pending, declined, refunded, novel or inconsistent responses are not proof.
    return { status: "unverified" };
  } catch {
    throw new Error("CAWL checkout status requires reconciliation");
  }
}
