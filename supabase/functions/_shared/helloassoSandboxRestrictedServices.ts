// Experimental service assembly with distinct restricted SQL transports.
// No live driver, secrets, public endpoints or scheduler installation.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { createSandboxBoundaryQuery } from "./helloassoSandboxBoundaryQuery.js";
import { createHelloAssoSandboxUserServices } from "./helloassoSandboxUserServices.js";
import { createSandboxHelloAssoWebhookHandler } from "./helloassoSandboxWebhookHandler.js";
import { createSandboxHelloAssoMaintenanceHandler } from "./helloassoTournamentMaintenanceSchedule.js";

type UserConfig = Parameters<typeof createHelloAssoSandboxUserServices>[0];
type WebhookConfig = Parameters<typeof createSandboxHelloAssoWebhookHandler>[0];
type MaintenanceConfig = Parameters<
  typeof createSandboxHelloAssoMaintenanceHandler
>[0];

export function createRestrictedSandboxUserServices(
  config: Omit<UserConfig, "query"> & { execute: PrivateQuery },
) {
  return createHelloAssoSandboxUserServices({
    ...config,
    query: createSandboxBoundaryQuery({ ...config, scope: "user" }),
  });
}

export function createRestrictedSandboxWebhookHandler(
  config: Omit<WebhookConfig, "query"> & { execute: PrivateQuery },
) {
  return createSandboxHelloAssoWebhookHandler({
    ...config,
    query: createSandboxBoundaryQuery({ ...config, scope: "webhook" }),
  });
}

export function createRestrictedSandboxMaintenanceHandler(
  config: Omit<MaintenanceConfig, "query"> & { execute: PrivateQuery },
) {
  return createSandboxHelloAssoMaintenanceHandler({
    ...config,
    query: createSandboxBoundaryQuery({ ...config, scope: "maintenance" }),
  });
}
