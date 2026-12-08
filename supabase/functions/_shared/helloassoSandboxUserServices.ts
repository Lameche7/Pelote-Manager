// Experimental service composition. No deployed endpoint or live connection.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { createHelloAssoUserAuthenticator } from "./helloassoUserAuthentication.js";
import {
  createHelloAssoPlayerDispatchDatabase,
  createHelloAssoPlayerRouteDatabase,
  handleHelloAssoPlayerRouteRequest,
} from "./helloassoPlayerRouteRequest.js";
import {
  createHelloAssoReturnDatabase,
  handleHelloAssoTournamentReturnRequest,
} from "./helloassoTournamentReturnRequest.js";
import { createHelloAssoActivityPreferencesDatabase } from "./helloassoActivityPreferencesDatabase.js";
import { handleHelloAssoActivityPreferencesRequest } from "./helloassoActivityPreferencesRequest.js";

import { createHelloAssoTournamentCheckoutDatabase } from "./helloassoTournamentCheckoutDatabase.js";
import { handleHelloAssoTournamentCheckoutRequest } from "./helloassoTournamentCheckoutRequest.js";
import { createHelloAssoTournamentRecoveryDatabase } from "./helloassoTournamentRecoveryDatabase.js";
import { handleHelloAssoPlayerRecoveryRequest } from "./helloassoPlayerRecoveryRequest.js";

type Config = {
  enabled: boolean;
  environment: "sandbox" | "production";
  getUser: Parameters<typeof createHelloAssoUserAuthenticator>[0];
  query: PrivateQuery;
  payments?: {
    enabled: boolean;
    resolveKey: (version: string) => Promise<Uint8Array<ArrayBuffer>>;
    request: typeof fetch;
    now: () => number;
  };
};

export function createHelloAssoSandboxUserServices(config: Config) {
  const common = {
    enabled: config.enabled && config.environment === "sandbox",
    environment: config.environment,
    authenticate: createHelloAssoUserAuthenticator(config.getUser),
  };
  const dispatch = createHelloAssoPlayerDispatchDatabase(config.query);
  const route = createHelloAssoPlayerRouteDatabase(config.query);
  const returns = createHelloAssoReturnDatabase(config.query);
  const preferences = createHelloAssoActivityPreferencesDatabase(config.query);

  // A separate opt-in is required before any provider I/O.
  const paymentEnabled = common.enabled && config.payments?.enabled === true;
  const resolveKey =
    config.payments?.resolveKey ??
    (async () => {
      throw new Error("Payment keys unavailable");
    });
  const request =
    config.payments?.request ??
    (async () => {
      throw new Error("Provider transport unavailable");
    });
  const checkout = createHelloAssoTournamentCheckoutDatabase(
    config.query,
    resolveKey,
  );
  const recovery = createHelloAssoTournamentRecoveryDatabase(
    config.query,
    resolveKey,
  );

  return {
    checkout: (incoming: Request) =>
      handleHelloAssoTournamentCheckoutRequest(incoming, {
        ...common,
        ...checkout,
        enabled: paymentEnabled,
        request,
      }),
    recovery: (incoming: Request) =>
      handleHelloAssoPlayerRecoveryRequest(incoming, {
        ...common,
        ...recovery,
        enabled: paymentEnabled,
        request,
        now: config.payments?.now ?? (() => 0),
      }),
    dispatch: (request: Request) =>
      handleHelloAssoPlayerRouteRequest(request, {
        ...common,
        ...dispatch,
        mixedDispatch: true,
      }),
    route: (request: Request) =>
      handleHelloAssoPlayerRouteRequest(request, { ...common, ...route }),
    paymentReturn: (request: Request) =>
      handleHelloAssoTournamentReturnRequest(request, {
        ...common,
        ...returns,
      }),
    preferences: (request: Request) =>
      handleHelloAssoActivityPreferencesRequest(request, {
        ...common,
        ...preferences,
      }),
  };
}
