// Internal scheduler boundary for isolated sandbox tests only.
// No scheduled job, public endpoint, or production secret is configured.
import type { runSandboxHelloAssoVerificationWorker } from "./helloassoTournamentVerificationWorker.js";

type WorkerResult = Awaited<
  ReturnType<typeof runSandboxHelloAssoVerificationWorker>
>;

type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticateScheduler: (request: Request) => Promise<boolean>;
  run: () => Promise<WorkerResult>;
};

function json(value: unknown, status: number) {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export async function handleHelloAssoVerificationSchedule(
  request: Request,
  deps: Dependencies,
): Promise<Response> {
  const unavailable = { status: "unavailable" };
  if (!deps.enabled || deps.environment !== "sandbox")
    return json(unavailable, 503);
  if (request.method !== "POST") return json(unavailable, 405);
  if (!request.headers.get("authorization")?.startsWith("Bearer "))
    return json(unavailable, 401);
  try {
    if ((await deps.authenticateScheduler(request)) !== true)
      return json(unavailable, 401);
    // No browser-provided club, environment, task, or batch size.
    if (request.body !== null) return json(unavailable, 400);
    const result = await deps.run();
    if (!result.enabled) return json(unavailable, 503);
    const counts = result.counts;
    const values = [
      result.processed,
      counts.completed,
      counts.deferred,
      counts.stale,
      counts.errors,
    ];
    if (
      values.some((value) => !Number.isSafeInteger(value) || value < 0) ||
      result.processed > 10
    ) {
      return json(unavailable, 503);
    }
    return json(
      {
        status: "processed",
        processed: result.processed,
        completed: counts.completed,
        deferred: counts.deferred,
        stale: counts.stale,
        errors: counts.errors,
      },
      200,
    );
  } catch {
    return json(unavailable, 503);
  }
}
