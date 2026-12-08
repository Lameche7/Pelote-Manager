// Experimental shared scheduler. No cron job, endpoint, or live credentials.
import { runSandboxHelloAssoVerificationWorker } from "./helloassoTournamentVerificationWorker.js";
import { runSandboxHelloAssoRefundWorker } from "./helloassoTournamentRefundWorker.js";

type Config = Omit<
  Parameters<typeof runSandboxHelloAssoRefundWorker>[0],
  "limit"
> & {
  environment: "sandbox" | "production";
};

export async function runSandboxHelloAssoMaintenance(config: Config) {
  if (!config.enabled || config.environment !== "sandbox") {
    return { enabled: false as const, payments: null, refunds: null };
  }
  // Separate fixed budgets. Run sequentially to bound simultaneous API reads.
  // A failure in either batch does not prevent the other from running.
  const payments = await runSandboxHelloAssoVerificationWorker({
    ...config,
    limit: 5,
  }).then(
    (result) => ({ status: "processed" as const, ...result }),
    () => ({ status: "unavailable" as const }),
  );
  const refunds = await runSandboxHelloAssoRefundWorker({
    ...config,
    limit: 5,
  }).then(
    (result) => ({ status: "processed" as const, ...result }),
    () => ({ status: "unavailable" as const }),
  );
  return { enabled: true as const, payments, refunds };
}
