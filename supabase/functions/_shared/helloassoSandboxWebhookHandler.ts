// Experimental sandbox webhook boundary. Provider authentication is injected;
// no signature algorithm is assumed before the partner contract is confirmed.
import { ingestHelloAssoTournamentWebhook } from "./helloassoTournamentWebhookIngestion.js";
import { createHelloAssoTournamentWebhookDatabase } from "./helloassoTournamentWebhookDatabase.js";
import type { PrivateQuery } from "./helloassoPrivateDatabase.js";

const maxBytes = 65536;

type Config = {
  enabled: boolean;
  environment: "sandbox" | "production";
  authenticate: (headers: Headers, body: Uint8Array) => Promise<boolean>;
  query: PrivateQuery;
};

function response(status: number) {
  return new Response(null, {
    status,
    headers: { "Cache-Control": "no-store" },
  });
}

export function createSandboxHelloAssoWebhookHandler(config: Config) {
  const database = createHelloAssoTournamentWebhookDatabase(config.query);
  return async (request: Request): Promise<Response> => {
    if (!config.enabled || config.environment !== "sandbox")
      return response(503);
    if (request.method !== "POST") return response(405);
    if (
      request.headers
        .get("content-type")
        ?.split(";")[0]
        .trim()
        .toLowerCase() !== "application/json"
    )
      return response(415);
    if (!request.body) return response(400);
    const reader = request.body.getReader();
    try {
      const chunks: Uint8Array[] = [];
      let size = 0;
      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        size += value.byteLength;
        if (size > maxBytes) {
          await reader.cancel();
          return response(413);
        }
        chunks.push(value);
      }
      const body = new Uint8Array(size);
      let offset = 0;
      for (const chunk of chunks) {
        body.set(chunk, offset);
        offset += chunk.byteLength;
      }
      if ((await config.authenticate(request.headers, body)) !== true)
        return response(401);
      let payload: unknown;
      try {
        payload = JSON.parse(
          new TextDecoder("utf-8", { fatal: true }).decode(body),
        );
      } catch {
        return response(400);
      }
      const result = await ingestHelloAssoTournamentWebhook(payload, {
        enabled: true,
        environment: "sandbox",
        enqueue: database.enqueue,
      });
      return response(result === "retry" ? 503 : 204);
    } catch {
      return response(503);
    } finally {
      reader.releaseLock();
    }
  };
}
