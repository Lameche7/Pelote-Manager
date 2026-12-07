import assert from "node:assert/strict";
import { test } from "node:test";
import {
  resolvePaymentRoute,
  samePaymentRoute,
} from "../.test-dist/supabase/functions/_shared/paymentProviderRouting.js";

const lourdes = {
  clubId: "lourdes",
  provider: "helloasso",
  environment: "production",
  beneficiaryId: "association-lourdes",
  verified: true,
  chargesEnabled: true,
  activities: ["licence", "reservation", "tournament"],
};
const morlaas = {
  ...lourdes,
  clubId: "morlaas",
  provider: "stripe",
  beneficiaryId: "acct_morlaas",
  activities: ["tournament"],
};
const input = {
  clubId: "morlaas",
  activity: "tournament",
  environment: "production",
  selectedProvider: "stripe",
  connections: [lourdes, morlaas],
};

test("sélectionne uniquement le bénéficiaire du club et du prestataire", () => {
  assert.deepEqual(resolvePaymentRoute(input), {
    ok: true,
    route: {
      clubId: "morlaas",
      activity: "tournament",
      environment: "production",
      provider: "stripe",
      beneficiaryId: "acct_morlaas",
    },
  });
});

test("ne bascule jamais sur HelloAsso Lourdes pour Morlaàs", () => {
  assert.deepEqual(
    resolvePaymentRoute({ ...input, selectedProvider: "helloasso" }),
    { ok: false, reason: "connection_missing" },
  );
});

test("ne bascule jamais du sandbox vers la production", () => {
  assert.deepEqual(
    resolvePaymentRoute({ ...input, environment: "sandbox" }),
    { ok: false, reason: "connection_missing" },
  );
});

test("refuse les configurations ambiguës", () => {
  assert.deepEqual(
    resolvePaymentRoute({ ...input, connections: [morlaas, morlaas] }),
    { ok: false, reason: "connection_ambiguous" },
  );
});

test("refuse un compte non vérifié, désactivé ou sans bénéficiaire", () => {
  for (const patch of [
    { verified: false },
    { chargesEnabled: false },
    { beneficiaryId: " " },
    { activities: ["licence"] },
  ]) {
    assert.deepEqual(
      resolvePaymentRoute({
        ...input,
        connections: [{ ...morlaas, ...patch }],
      }),
      { ok: false, reason: "connection_unavailable" },
    );
  }
});

test("aucun prestataire implicite", () => {
  assert.deepEqual(resolvePaymentRoute({ ...input, selectedProvider: null }), {
    ok: false,
    reason: "provider_not_selected",
  });
});

test("une tentative garde son bénéficiaire et son routage d'origine", () => {
  const resolved = resolvePaymentRoute(input);
  assert.equal(resolved.ok, true);
  const route = resolved.route;
  assert.equal(samePaymentRoute(route, { ...route }), true);
  for (const patch of [
    { clubId: "lourdes" },
    { beneficiaryId: "another-account" },
    { provider: "helloasso" },
    { environment: "sandbox" },
    { activity: "licence" },
  ]) {
    assert.equal(samePaymentRoute(route, { ...route, ...patch }), false);
  }
});
