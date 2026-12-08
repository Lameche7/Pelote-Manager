// Experimental sandbox-only refund worker; no deployed scheduler.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";
import { reconcileHelloAssoTournamentRefund } from "./helloassoTournamentRefundReconciliation.js";
import { createHelloAssoTournamentRefundReconciliationDatabase } from "./helloassoTournamentRefundReconciliationDatabase.js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export async function runSandboxHelloAssoRefundWorker(config: {
  enabled: boolean;
  limit: number;
  query: PrivateQuery;
  resolveKey: (version: string) => Promise<Uint8Array<ArrayBuffer>>;
  request: typeof fetch;
  now: () => number;
}) {
  const counts = { confirmed: 0, review: 0 };
  if (!config.enabled) return { enabled: false, processed: 0, counts };
  if (
    !Number.isSafeInteger(config.limit) ||
    config.limit < 1 ||
    config.limit > 10
  ) {
    throw new Error("Invalid refund batch configuration");
  }
  const rows = await config.query(
    "select pilotoki_payment_private.claim_sandbox_helloasso_refund_checks($1::integer) as value",
    [config.limit],
  );
  const value = rows[0]?.value;
  if (
    rows.length !== 1 ||
    !Array.isArray(value) ||
    value.length > config.limit
  ) {
    throw new Error("Invalid refund batch");
  }
  const claims = value.map((row: unknown) => {
    if (!row || typeof row !== "object" || Array.isArray(row))
      throw new Error("Invalid refund claim");
    const claim = row as Record<string, unknown>;
    if (
      typeof claim.refund_id !== "string" ||
      !uuid.test(claim.refund_id) ||
      typeof claim.club_id !== "string" ||
      !uuid.test(claim.club_id)
    ) {
      throw new Error("Invalid refund claim");
    }
    return { refundId: claim.refund_id, clubId: claim.club_id };
  });
  if (new Set(claims.map((claim) => claim.refundId)).size !== claims.length)
    throw new Error("Duplicate refund claim");
  const database = createHelloAssoTournamentRefundReconciliationDatabase(
    config.query,
    config.resolveKey,
  );
  await Promise.all(
    claims.map(async (claim) => {
      const result = await reconcileHelloAssoTournamentRefund(
        claim.refundId,
        claim.clubId,
        {
          enabled: true,
          environment: "sandbox",
          ...database,
          request: config.request,
          now: config.now,
        },
      );
      if (result === "confirmed") counts.confirmed++;
      else counts.review++;
    }),
  );
  return { enabled: true, processed: claims.length, counts };
}
