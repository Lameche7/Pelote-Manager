// Server-only helpers. No legacy credentials or live checkout integration.
const encoder = new TextEncoder();

function base64Url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");
}

export async function createPartnerAuthorizationProof() {
  const state = base64Url(crypto.getRandomValues(new Uint8Array(32)));
  const verifier = base64Url(crypto.getRandomValues(new Uint8Array(32)));
  const challenge = base64Url(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", encoder.encode(verifier)),
    ),
  );
  const stateHash = Array.from(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", encoder.encode(state)),
    ),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  return { state, stateHash, verifier, challenge };
}

export function productionAuthorizationUrl(input: {
  clientId: string;
  redirectUri: string;
  state: string;
  challenge: string;
}): string {
  const redirect = new URL(input.redirectUri);
  if (
    redirect.protocol !== "https:" ||
    redirect.username ||
    redirect.password ||
    redirect.hash ||
    !input.clientId.trim() ||
    !/^[A-Za-z0-9_-]{43}$/.test(input.state) ||
    !/^[A-Za-z0-9_-]{43}$/.test(input.challenge)
  ) {
    throw new Error("Invalid authorization configuration");
  }
  // redirectUri must additionally be selected from a server-side allowlist.
  // Sandbox authorization host must be confirmed before enabling that flow.
  const url = new URL("https://auth.helloasso.com/authorize");
  url.search = new URLSearchParams({
    client_id: input.clientId,
    redirect_uri: input.redirectUri,
    code_challenge: input.challenge,
    code_challenge_method: "S256",
    state: input.state,
  }).toString();
  return url.toString();
}

export function parsePartnerTokenResponse(value: unknown) {
  if (!value || typeof value !== "object") {
    throw new Error("Invalid partner token response");
  }
  const row = value as Record<string, unknown>;
  if (
    typeof row.access_token !== "string" ||
    !row.access_token.trim() ||
    typeof row.refresh_token !== "string" ||
    !row.refresh_token.trim() ||
    typeof row.organization_slug !== "string" ||
    !row.organization_slug.trim() ||
    typeof row.token_type !== "string" ||
    row.token_type.toLowerCase() !== "bearer" ||
    typeof row.expires_in !== "number" ||
    !Number.isSafeInteger(row.expires_in) ||
    row.expires_in <= 0 ||
    row.expires_in > 86400
  ) {
    throw new Error("Invalid partner token response");
  }
  return {
    accessToken: row.access_token,
    refreshToken: row.refresh_token,
    organizationSlug: row.organization_slug,
    expiresIn: row.expires_in,
  };
}

export async function exchangePartnerAuthorizationCode(
  input: {
    clientId: string;
    clientSecret: string;
    redirectUri: string;
    code: string;
    verifier: string;
  },
  request: typeof fetch = fetch,
) {
  if (
    !input.clientId.trim() ||
    !input.clientSecret.trim() ||
    !input.code.trim() ||
    input.code.length > 4096 ||
    !/^[A-Za-z0-9._~-]{43,128}$/.test(input.verifier)
  ) {
    throw new Error("Invalid authorization exchange");
  }
  const redirect = new URL(input.redirectUri);
  if (
    redirect.protocol !== "https:" ||
    redirect.username ||
    redirect.password ||
    redirect.hash
  ) {
    throw new Error("Invalid authorization redirect");
  }
  // The caller must use the exact server-configured redirect stored at initiation.
  // Production endpoint only; sandbox remains disabled pending partner access.
  try {
    const response = await request("https://api.helloasso.com/oauth2/token", {
      method: "POST",
      redirect: "error",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        Accept: "application/json",
      },
      body: new URLSearchParams({
        grant_type: "authorization_code",
        client_id: input.clientId,
        client_secret: input.clientSecret,
        code: input.code,
        code_verifier: input.verifier,
        redirect_uri: input.redirectUri,
      }),
      signal: AbortSignal.timeout(10000),
    });
    if (!response.ok) throw new Error("Provider rejected authorization");
    return parsePartnerTokenResponse(await response.json());
  } catch {
    // No provider body, authorization code, verifier or secret in errors.
    throw new Error("HelloAsso authorization exchange failed");
  }
}
