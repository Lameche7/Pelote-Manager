import assert from "node:assert/strict";
import test from "node:test";
import {
  verifiedLiveBroadcaster,
  verifiedLiveClubAdmin,
} from "../api/_live-youtube-broadcast.mjs";
import { handleMediaAction } from "../api/_live-mediamtx.mjs";

const clubId = "188029a8-3e6a-41cd-821f-01984a703552";
const profileId = "22222222-2222-4222-8222-222222222222";
const videoId = "33333333-3333-4333-8333-333333333333";
const env = {
  VITE_SUPABASE_URL: "https://example.test",
  VITE_SUPABASE_ANON_KEY: "test-anon",
  SUPABASE_SERVICE_ROLE_KEY: "test-service",
  PILOTOKI_MEDIA_ENABLED: "true",
  PILOTOKI_MEDIA_PILOT_CLUB_ID: clubId,
};
const request = { headers: { authorization: "Bearer test-user" } };
const access = {
  club_id: clubId,
  youtube_channel_id: "test-channel",
  connection_status: "connected",
};
const mock =
  (grant, calls, admin = false) =>
  async (url, options) => {
    calls.push(url);
    assert.equal(options.headers.authorization, "Bearer test-user");
    if (url.endsWith("/auth/v1/user")) return Response.json({ id: profileId });
    if (url.endsWith("/admin_get_club_live_settings"))
      return admin
        ? Response.json({ ...access, can_connect_google: true })
        : Response.json({}, { status: 403 });
    if (url.endsWith("/get_my_live_broadcaster_access"))
      return Response.json(grant);
    throw new Error("Unexpected request");
  };

test("An explicit broadcaster grant authorizes only the live operator, not Google settings", async () => {
  const calls = [];
  const fetchMock = mock(access, calls);
  const result = await verifiedLiveBroadcaster(request, env, fetchMock);
  assert.equal(result.clubId, clubId);
  assert.equal(result.delegated, true);
  assert.equal(result.userId, profileId);
  assert.equal(result.canConnectGoogle, false);
  assert.equal(calls.length, 3);
  await assert.rejects(verifiedLiveClubAdmin(request, env, fetchMock), {
    status: 403,
  });
});

test("Existing administrators do not depend on the delegation migration", async () => {
  const calls = [];
  const result = await verifiedLiveBroadcaster(
    request,
    env,
    mock(null, calls, true),
  );
  assert.equal(result.delegated, false);
  assert.equal(result.userId, profileId);
  assert.equal(result.canConnectGoogle, true);
  assert.equal(calls.length, 2);
});

test("Missing, expired, wrong-club or disconnected grant fails closed", async () => {
  for (const grant of [
    null,
    { ...access, club_id: videoId },
    { ...access, connection_status: "awaiting_google_authorization" },
  ]) {
    await assert.rejects(
      verifiedLiveBroadcaster(request, env, mock(grant, [])),
      { status: 403 },
    );
  }
  await assert.rejects(
    verifiedLiveBroadcaster(
      request,
      { ...env, PILOTOKI_MEDIA_ENABLED: "false" },
      mock(access, []),
    ),
    { status: 403 },
  );
  await assert.rejects(
    verifiedLiveBroadcaster({ headers: {} }, env, mock(access, [])),
    { status: 401 },
  );
});

test("Delegated camera commands cannot access unlinked videos or another club", async () => {
  for (const rows of [
    [],
    [{ id: videoId, status: "scheduled", source_id: null }],
  ]) {
    const calls = [];
    const auth = mock(access, calls);
    const fetchMock = async (url, options) => {
      if (url.includes("/pilotoki_live_videos?")) {
        assert.equal(new URL(url).searchParams.get("club_id"), `eq.${clubId}`);
        return Response.json(rows);
      }
      return auth(url, options);
    };
    await assert.rejects(
      handleMediaAction(
        {
          ...request,
          body: { action: "mediamtx_reserve", videoId, confirmed: true },
        },
        env,
        fetchMock,
      ),
      { status: rows.length ? 403 : 404 },
    );
  }
});
