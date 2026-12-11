import { randomUUID } from "node:crypto";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ACTIONS = new Set([
  "mediamtx_reserve",
  "mediamtx_reconnect",
  "mediamtx_start",
  "mediamtx_recover",
  "mediamtx_publish",
  "mediamtx_finish",
  "mediamtx_abort",
]);

// Structured server logs only. No raw request, provider message, token,
// stream URL, email or other identifying attributes beyond verified UUIDs.
export async function auditMediaAction(context, operation, log = console.info) {
  const { action, clubId, videoId, userId, delegated } = context;
  if (
    !ACTIONS.has(action) ||
    ![clubId, videoId, userId].every(
      (value) => typeof value === "string" && UUID.test(value),
    )
  )
    return operation();
  const event = {
    event: "pilotoki_live_action",
    operationId: randomUUID(),
    action,
    clubId,
    videoId,
    userId,
    role: delegated === true ? "delegated" : "administrator",
  };
  const emit = (outcome, status) => {
    try {
      log(
        JSON.stringify({
          ...event,
          timestamp: new Date().toISOString(),
          outcome,
          status,
        }),
      );
    } catch {
      // Logging must not interrupt a video operation.
    }
  };
  emit("requested", null);
  try {
    const result = await operation();
    emit("acknowledged", 200);
    return result;
  } catch (error) {
    const status = error?.status;
    emit(
      "not_confirmed",
      Number.isInteger(status) && status >= 400 && status <= 599 ? status : 500,
    );
    throw error;
  }
}
