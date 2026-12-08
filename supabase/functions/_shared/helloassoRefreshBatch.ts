// Experimental batch orchestration; no cron registration or live connection.
import { refreshHelloAssoCredential } from "./helloassoRefreshFlow.js";

type Credential = Parameters<typeof refreshHelloAssoCredential>[0];
type Dependencies = Parameters<typeof refreshHelloAssoCredential>[1];
type Result = Awaited<ReturnType<typeof refreshHelloAssoCredential>>;

export async function runHelloAssoRefreshBatch(config: {
  enabled: boolean;
  environment: Credential["environment"];
  limit: number;
  now: () => number;
  loadDue: (
    environment: Credential["environment"],
    dueBefore: number,
    limit: number,
  ) => Promise<readonly Credential[]>;
  dependencies: Dependencies;
}) {
  const counts: Record<Result | "error", number> = {
    not_due: 0,
    expired: 0,
    busy: 0,
    renewed: 0,
    reconnect: 0,
    uncertain: 0,
    error: 0,
  };
  if (!config.enabled) return { enabled: false, processed: 0, counts };
  if (
    !Number.isSafeInteger(config.limit) ||
    config.limit < 1 ||
    config.limit > 10
  ) {
    throw new Error("Invalid refresh batch limit");
  }
  const credentials = await config.loadDue(
    config.environment,
    config.now() + 5 * 60 * 1000,
    config.limit,
  );
  if (credentials.length > config.limit) {
    throw new Error("Refresh batch exceeds configured limit");
  }
  const seen = new Set<string>();
  let processed = 0;
  for (const credential of credentials) {
    if (
      credential.environment !== config.environment ||
      seen.has(credential.credentialRef)
    ) {
      counts.error++;
      continue;
    }
    seen.add(credential.credentialRef);
    processed++;
    try {
      const result = await refreshHelloAssoCredential(
        credential,
        config.dependencies,
      );
      counts[result]++;
    } catch {
      // Continue with the next club. Do not log credentials or provider data.
      counts.error++;
    }
  }
  return { enabled: true, processed, counts };
}
