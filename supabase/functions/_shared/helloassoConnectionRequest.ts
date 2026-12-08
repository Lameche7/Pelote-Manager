// Request boundary only. Not deployed as an Edge Function.
type Environment = "sandbox" | "production";
type Binding = {
  actorId: string;
  clubId: string;
  environment: Environment;
  redirectUri: string;
};
type Dependencies = {
  enabled: boolean;
  environment: Environment;
  redirectUri: string;
  authenticate: (request: Request) => Promise<string | null>;
  authorize: (binding: Binding) => Promise<boolean>;
  begin: (binding: Binding) => Promise<{ authorizationUrl: string }>;
  finish: (
    binding: Binding,
    state: string,
    code: string,
  ) => Promise<{ compliance: "eligible" | "not_eligible" | "unknown" }>;
  status: (binding: Binding) => Promise<{
    connected: boolean;
    compliance: "eligible" | "not_eligible" | "unknown";
    chargesEnabled: boolean;
    refundsEnabled: boolean;
  }>;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(value: unknown, status: number): Response {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" },
  });
}

export async function handleHelloAssoConnectionRequest(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  if (!deps.enabled) return json({ error: "Connection unavailable" }, 503);
  if (request.method !== "POST")
    return json({ error: "Method not allowed" }, 405);
  if (!request.headers.get("authorization")?.startsWith("Bearer ")) {
    return json({ error: "Authentication required" }, 401);
  }
  try {
    const actorId = await deps.authenticate(request);
    if (!actorId || !uuid.test(actorId)) {
      return json({ error: "Authentication required" }, 401);
    }
    const raw = await request.text();
    if (raw.length > 8192) return json({ error: "Invalid request" }, 400);
    let value: unknown;
    try {
      value = JSON.parse(raw);
    } catch {
      return json({ error: "Invalid request" }, 400);
    }
    if (!value || typeof value !== "object" || Array.isArray(value)) {
      return json({ error: "Invalid request" }, 400);
    }
    const body = value as Record<string, unknown>;
    const { action, clubId } = body;
    if (
      typeof clubId !== "string" ||
      !uuid.test(clubId) ||
      (action !== "begin" && action !== "finish" && action !== "status")
    ) {
      return json({ error: "Invalid request" }, 400);
    }
    const allowed =
      action === "finish"
        ? ["action", "clubId", "state", "code"]
        : ["action", "clubId"];
    if (Object.keys(body).some((key) => !allowed.includes(key))) {
      return json({ error: "Invalid request" }, 400);
    }
    const binding: Binding = {
      actorId,
      clubId,
      environment: deps.environment,
      redirectUri: deps.redirectUri,
    };
    if (!(await deps.authorize(binding))) {
      return json({ error: "Access denied" }, 403);
    }
    if (action === "begin") {
      const result = await deps.begin(binding);
      return json({ authorizationUrl: result.authorizationUrl }, 200);
    }
    if (action === "finish") {
      if (
        typeof body.state !== "string" ||
        !/^[A-Za-z0-9_-]{43}$/.test(body.state) ||
        typeof body.code !== "string" ||
        !body.code.trim() ||
        body.code.length > 4096
      ) {
        return json({ error: "Invalid request" }, 400);
      }
      const result = await deps.finish(binding, body.state, body.code);
      return json({ compliance: result.compliance }, 200);
    }
    const result = await deps.status(binding);
    // Explicit projection: no secret fields can leak via an adapter response.
    return json(
      {
        connected: result.connected,
        compliance: result.compliance,
        chargesEnabled: result.chargesEnabled,
        refundsEnabled: result.refundsEnabled,
      },
      200,
    );
  } catch {
    return json({ error: "Connection operation failed" }, 400);
  }
}
