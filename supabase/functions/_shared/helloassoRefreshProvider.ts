// Experimental server-only transport. Explicit injected request required.
// https://dev.helloasso.com/docs/getting-started
// https://dev.helloasso.com/docs/mire-authorisation
export async function exchangeHelloAssoRefreshToken(
  input: {
    environment: "production" | "sandbox";
    refreshToken: string;
    organizationSlug: string;
  },
  request: typeof fetch,
  verifyAssociation: (
    accessToken: string,
    expectedOrganization: string,
  ) => Promise<boolean>,
) {
  if (
    input.environment !== "production" ||
    !input.refreshToken.trim() ||
    !/^[A-Za-z0-9][A-Za-z0-9_-]*$/.test(input.organizationSlug)
  ) {
    throw new Error("Unsupported refresh configuration");
  }
  try {
    const response = await request("https://api.helloasso.com/oauth2/token", {
      method: "POST",
      redirect: "error",
      headers: {
        "Content-Type": "application/x-www-form-urlencoded",
        Accept: "application/json",
      },
      body: new URLSearchParams({
        grant_type: "refresh_token",
        refresh_token: input.refreshToken,
      }),
      signal: AbortSignal.timeout(10000),
    });
    if (!response.ok) throw new Error("Provider rejected refresh");
    const data: unknown = await response.json();
    if (!data || typeof data !== "object") {
      throw new Error("Invalid refresh response");
    }
    const row = data as Record<string, unknown>;
    // The documented refresh response need not contain organization_slug.
    // Never infer identity from the response or an unverified JWT.
    const expiry =
      typeof row.expires_in === "string" && /^[0-9]+$/.test(row.expires_in)
        ? Number(row.expires_in)
        : row.expires_in;
    if (
      typeof row.access_token !== "string" ||
      !row.access_token.trim() ||
      typeof row.refresh_token !== "string" ||
      !row.refresh_token.trim() ||
      typeof row.token_type !== "string" ||
      row.token_type.toLowerCase() !== "bearer" ||
      typeof expiry !== "number" ||
      !Number.isSafeInteger(expiry) ||
      expiry <= 0 ||
      expiry > 1800 ||
      (row.organization_slug !== undefined &&
        row.organization_slug !== input.organizationSlug)
    ) {
      throw new Error("Invalid refresh response");
    }
    if (!(await verifyAssociation(row.access_token, input.organizationSlug))) {
      throw new Error("Unverified association");
    }
    return {
      accessToken: row.access_token,
      refreshToken: row.refresh_token,
      organizationSlug: input.organizationSlug,
      expiresIn: expiry,
      refreshLifetimeSeconds: 30 * 24 * 60 * 60,
    };
  } catch {
    // No provider body or token in the propagated error.
    throw new Error("HelloAsso refresh exchange failed");
  }
}
