// Composition root for the partner connection service. No live endpoint.
import {
  beginHelloAssoConnection,
  finishHelloAssoConnection,
} from "./helloassoConnectionFlow.js";
import type { ConnectionDependencies } from "./helloassoConnectionFlow.js";
import { handleHelloAssoConnectionRequest } from "./helloassoConnectionRequest.js";
import { createHelloAssoPrivateDatabase } from "./helloassoPrivateDatabase.js";
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

type ProviderDependencies = Omit<
  ConnectionDependencies,
  "authorize" | "saveState" | "consumeState" | "resolveTarget" | "persist"
>;

type ServiceConfig = {
  enabled: boolean;
  environment: "sandbox" | "production";
  redirectUri: string;
  authenticate: (request: Request) => Promise<string | null>;
  query: PrivateQuery;
  provider: ProviderDependencies;
  // Must come from verified provider policy; not supplied by the browser.
  refreshLifetimeSeconds: number | null;
};

export function createHelloAssoConnectionService(config: ServiceConfig) {
  const db = createHelloAssoPrivateDatabase(config.query);
  const lifetime = config.refreshLifetimeSeconds;
  const enabled =
    config.enabled &&
    typeof lifetime === "number" &&
    Number.isSafeInteger(lifetime) &&
    lifetime > 0;
  return async (request: Request): Promise<Response> => {
    const startedAt = config.provider.now();
    const requestDeps: ConnectionDependencies = {
      ...config.provider,
      authorize: db.authorize,
      saveState: db.saveState,
      consumeState: db.consumeState,
      resolveTarget: db.resolveTarget,
      persist: async (candidate) => {
        if (!enabled || lifetime === null) return false;
        const expiryMs = startedAt + lifetime * 1000;
        if (!Number.isFinite(expiryMs) || Math.abs(expiryMs) > 8.64e15) {
          return false;
        }
        const expiry = new Date(expiryMs).toISOString();
        return candidate.expectedRevision === null
          ? db.persistFirst(candidate, expiry)
          : db.persistReconnect(candidate, expiry, candidate.expectedRevision);
      },
    };
    return handleHelloAssoConnectionRequest(request, {
      enabled,
      environment: config.environment,
      redirectUri: config.redirectUri,
      authenticate: config.authenticate,
      authorize: db.authorize,
      begin: (binding) => beginHelloAssoConnection(binding, requestDeps),
      finish: (binding, state, code) =>
        finishHelloAssoConnection(binding, state, code, requestDeps),
      status: async (binding) => {
        const status = await db.status(binding);
        if (!status) throw new Error("Access denied");
        return status;
      },
    });
  };
}
