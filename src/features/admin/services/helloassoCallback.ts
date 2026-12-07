export const HELLOASSO_PENDING_KEY = "pilotoki.helloasso.pending.v1";

export function parseHelloAssoCallback(
  search: string,
  stored: string | null,
  now: number,
): { clubId: string; state: string; code: string } | null {
  try {
    const params = new URLSearchParams(search);
    if (
      params.has("error") ||
      params.getAll("state").length !== 1 ||
      params.getAll("code").length !== 1 ||
      !stored
    ) {
      return null;
    }
    const state = params.get("state") ?? "";
    const code = params.get("code") ?? "";
    const pending = JSON.parse(stored);
    if (
      !pending ||
      typeof pending.clubId !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(
        pending.clubId,
      ) ||
      !/^[A-Za-z0-9_-]{43}$/.test(state) ||
      pending.state !== state ||
      !code.trim() ||
      code.length > 4096 ||
      !Number.isFinite(pending.createdAt) ||
      !Number.isFinite(now) ||
      now < pending.createdAt ||
      now - pending.createdAt > 10 * 60 * 1000
    ) {
      return null;
    }
    return { clubId: pending.clubId, state, code };
  } catch {
    return null;
  }
}
