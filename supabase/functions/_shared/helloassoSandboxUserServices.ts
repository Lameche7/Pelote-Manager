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

type Config = {
  enabled: boolean;
  environment: "sandbox" | "production";
  getUser: Parameters<typeof createHelloAssoUserAuthenticator>[0];
  query: PrivateQuery;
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

  return {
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
