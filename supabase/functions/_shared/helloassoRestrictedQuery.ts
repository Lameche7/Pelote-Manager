// Experimental server-only SQL transport boundary. No database URL or driver.
// The eventual restricted connection must use parameter binding, not interpolation.
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

type Execute = PrivateQuery;

// Only single calls to reviewed private functions, never arbitrary SQL.
const singleCall =
  /^select pilotoki_payment_private\.[a-z][a-z0-9_]*\((?:\$\d+::(?:uuid|text|jsonb|bigint|integer|boolean|timestamptz)(?:,\s*)?)*\) as value$/;
const aggregateCall =
  /^select coalesce\(jsonb_agg\(to_jsonb\(c\)\), '\[\]'::jsonb\) as value from pilotoki_payment_private\.[a-z][a-z0-9_]*\((?:\$\d+::(?:uuid|text|bigint|integer)(?:,\s*)?)*\) c$/;

export function createRestrictedHelloAssoQuery(config: {
  enabled: boolean;
  environment: "sandbox" | "production";
  allowedStatements: readonly string[];
  execute: Execute;
}): PrivateQuery {
  const allowed = new Set(config.allowedStatements);
  for (const statement of allowed) {
    if (!singleCall.test(statement) && !aggregateCall.test(statement))
      throw new Error("Invalid private operation configuration");
  }
  return async (statement, parameters) => {
    if (
      !config.enabled ||
      config.environment !== "sandbox" ||
      !allowed.has(statement)
    ) {
      throw new Error("Private payment operation unavailable");
    }
    const indices = [...statement.matchAll(/\$(\d+)::/g)].map((match) =>
      Number(match[1]),
    );
    if (
      indices.length !== parameters.length ||
      indices.some((index, position) => index !== position + 1) ||
      parameters.some(
        (value) =>
          value !== null &&
          typeof value !== "string" &&
          !(typeof value === "number" && Number.isSafeInteger(value)),
      )
    ) {
      throw new Error("Invalid private operation parameters");
    }
    try {
      const rows = await config.execute(statement, [...parameters]);
      if (
        !Array.isArray(rows) ||
        rows.length !== 1 ||
        !rows[0] ||
        !Object.prototype.hasOwnProperty.call(rows[0], "value")
      ) {
        throw new Error("Invalid private operation result");
      }
      return [{ value: rows[0].value }];
    } catch {
      throw new Error("Private payment operation failed");
    }
  };
}
