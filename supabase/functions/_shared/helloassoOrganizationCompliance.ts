// Server-only. The association slug must come from the verified OAuth binding.
export type CashInCompliance = "eligible" | "not_eligible" | "unknown";

export async function getHelloAssoCashInCompliance(
  input: {
    environment: "sandbox" | "production";
    organizationSlug: string;
    accessToken: string;
  },
  request: typeof fetch = fetch,
): Promise<CashInCompliance> {
  const { environment, organizationSlug, accessToken } = input;
  if (
    !/^[a-zA-Z0-9][a-zA-Z0-9_-]*$/.test(organizationSlug) ||
    !accessToken.trim()
  ) {
    return "unknown";
  }
  const base =
    environment === "production"
      ? "https://api.helloasso.com/v5"
      : environment === "sandbox"
        ? "https://api.helloasso-sandbox.com/v5"
        : null;
  if (!base) return "unknown";
  try {
    const response = await request(
      base + "/organizations/" + encodeURIComponent(organizationSlug),
      {
        method: "GET",
        redirect: "error",
        headers: {
          Authorization: "Bearer " + accessToken,
          Accept: "application/json",
        },
        signal: AbortSignal.timeout(10000),
      },
    );
    if (!response.ok) return "unknown";
    const value: unknown = await response.json();
    if (!value || typeof value !== "object") return "unknown";
    const organization = value as Record<string, unknown>;
    if (organization.organizationSlug !== organizationSlug) return "unknown";
    if (organization.isCashInCompliant === true) return "eligible";
    if (organization.isCashInCompliant === false) return "not_eligible";
    return "unknown";
  } catch {
    // Never log provider response bodies or credentials.
    return "unknown";
  }
}
