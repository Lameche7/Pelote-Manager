// Sandbox-only provider reads. No payment creation or live configuration.
// API reference: https://dev.helloasso.com/reference/get_orders-orderid
import { inspectHelloAssoTournamentCheckout } from "./helloassoTournamentCheckoutInspection.js";
import type { verifySandboxHelloAssoTournamentPayment } from "./helloassoTournamentPaymentVerification.js";

type Dependencies = Parameters<
  typeof verifySandboxHelloAssoTournamentPayment
>[2];
type Attempt = NonNullable<Awaited<ReturnType<Dependencies["load"]>>>;

export function createSandboxHelloAssoVerificationProvider(
  openAccessToken: (attempt: Attempt) => Promise<string>,
  request: typeof fetch,
): Pick<Dependencies, "inspect" | "readOrder"> {
  return {
    async inspect(attempt) {
      if (attempt.environment !== "sandbox") return null;
      const observation = await inspectHelloAssoTournamentCheckout(
        {
          environment: "sandbox",
          organizationSlug: attempt.organizationSlug,
          attemptId: attempt.attemptId,
          checkoutIntentId: attempt.checkoutIntentId,
          accessToken: await openAccessToken(attempt),
        },
        request,
      );
      return observation.kind === "order_present"
        ? { orderId: observation.orderId }
        : null;
    },
    async readOrder(attempt, orderId) {
      if (
        attempt.environment !== "sandbox" ||
        !Number.isSafeInteger(orderId) ||
        orderId < 1 ||
        orderId > 2147483647
      ) {
        return null;
      }
      try {
        const token = await openAccessToken(attempt);
        if (!token || /\s/.test(token)) return null;
        const response = await request(
          `https://api.helloasso-sandbox.com/v5/orders/${orderId}`,
          {
            method: "GET",
            redirect: "error",
            headers: {
              Authorization: `Bearer ${token}`,
              Accept: "application/json",
            },
            signal: AbortSignal.timeout(10000),
          },
        );
        return response.ok ? await response.json() : null;
      } catch {
        return null;
      }
    },
  };
}
