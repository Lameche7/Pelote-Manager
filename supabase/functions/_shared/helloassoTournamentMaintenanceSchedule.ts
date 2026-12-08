// Experimental internal maintenance request; no deployed endpoint or cron.
import { runSandboxHelloAssoMaintenance } from "./helloassoTournamentMaintenance.js";
import { createHelloAssoSchedulerAuthenticator } from "./helloassoSchedulerAuthentication.js";

type Dependencies = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticateScheduler: (request: Request) => Promise<boolean>;
  run: () => ReturnType<typeof runSandboxHelloAssoMaintenance>;
};

function json(value: unknown, status: number) {
  return Response.json(value, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

function validCount(value: number) {
  return Number.isSafeInteger(value) && value >= 0 && value <= 5;
}

export async function handleHelloAssoMaintenanceSchedule(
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
    if (request.body !== null) return json(unavailable, 400);
    const result = await deps.run();
    if (!result.enabled) return json(unavailable, 503);
    const p = result.payments;
    const r = result.refunds;
    const payments =
      p.status === "processed" &&
      p.enabled &&
      [
        p.processed,
        p.counts.completed,
        p.counts.deferred,
        p.counts.stale,
        p.counts.errors,
      ].every(validCount) &&
      p.counts.completed + p.counts.deferred + p.counts.stale <= p.processed
        ? {
            status: "processed",
            processed: p.processed,
            completed: p.counts.completed,
            deferred: p.counts.deferred,
            stale: p.counts.stale,
            errors: p.counts.errors,
          }
        : unavailable;
    const refunds =
      r.status === "processed" &&
      r.enabled &&
      [r.processed, r.counts.confirmed, r.counts.review].every(validCount) &&
      r.counts.confirmed + r.counts.review === r.processed
        ? {
            status: "processed",
            processed: r.processed,
            confirmed: r.counts.confirmed,
            review: r.counts.review,
          }
        : unavailable;
    const failures =
      Number(payments.status === "unavailable") +
      Number(refunds.status === "unavailable");
    return json(
      {
        status:
          failures === 0
            ? "processed"
            : failures === 1
              ? "partial"
              : "unavailable",
        payments,
        refunds,
      },
      failures === 0 ? 200 : 503,
    );
  } catch {
    return json(unavailable, 503);
  }
}

export function createSandboxHelloAssoMaintenanceHandler(
  config: Parameters<typeof runSandboxHelloAssoMaintenance>[0] & {
    schedulerSecret: string | null;
  },
) {
  const authenticateScheduler = createHelloAssoSchedulerAuthenticator(
    config.schedulerSecret,
  );
  return (request: Request) =>
    handleHelloAssoMaintenanceSchedule(request, {
      enabled: config.enabled,
      environment: config.environment,
      authenticateScheduler,
      run: () => runSandboxHelloAssoMaintenance(config),
    });
}
