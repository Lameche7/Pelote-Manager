import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { test } from "node:test";
import {
  createCawlSandboxCheckout,
  inspectCawlSandboxCheckout,
} from "../supabase/functions/_shared/cawlSandboxCheckout.ts";

const attempt = {
  environment: "sandbox",
  merchantId: "fixture-club-A",
  apiKey: "fixture-key",
  apiSecret: "fixture-secret",
  attemptId: "00000000-0000-4000-8000-000000000001",
  amountCents: 3000,
};
const now = () => new Date("2026-12-18T12:00:00Z");
const ref = "00000000000040008000000000000001";
const path = "/v2/fixture-club-A/hostedcheckouts";
const checkout = {
  hostedCheckoutId: "checkout-fixture",
  merchantReference: ref,
  redirectUrl:
    "https://payment.preprod.cawl-solutions.fr/hostedcheckout/fixture",
};
const deps = (request) => ({ request, now });

function expectedAuthorization(subject) {
  const signed = createHmac("sha256", attempt.apiSecret)
    .update(subject)
    .digest("base64");
  return `GCS v1HMAC:${attempt.apiKey}:${signed}`;
}

test("checkout signs exact merchant, amount and reference", async () => {
  const result = await createCawlSandboxCheckout(
    attempt,
    deps(async (url, options) => {
      assert.equal(url, `https://payment.preprod.cawl-solutions.fr${path}`);
      assert.equal(options.method, "POST");
      assert.equal(options.redirect, "error");
      assert.equal(options.headers.Date, now().toUTCString());
      assert.equal(options.headers["X-GCS-Idempotence-Key"], ref);
      assert.equal(
        options.headers.Authorization,
        expectedAuthorization(
          `POST\napplication/json\n${now().toUTCString()}\nx-gcs-idempotence-key:${ref}\n${path}\n`,
        ),
      );
      const body = JSON.parse(options.body);
      assert.deepEqual(body.order, {
        amountOfMoney: { amount: 3000, currencyCode: "EUR" },
        references: { merchantReference: ref },
      });
      assert.equal(
        body.cardPaymentMethodSpecificInput.authorizationMode,
        "SALE",
      );
      const callback = new URL(body.hostedCheckoutSpecificInput.returnUrl);
      assert.equal(callback.origin, "https://app.pelotemanager.fr");
      assert.equal(callback.searchParams.get("attempt"), attempt.attemptId);
      return Response.json(checkout);
    }),
  );
  assert.deepEqual(result, {
    hostedCheckoutId: checkout.hostedCheckoutId,
    redirectUrl: checkout.redirectUrl,
  });
});

test("invalid inputs never reach the provider", async () => {
  for (const change of [
    { environment: "production" },
    { merchantId: "../other" },
    { amountCents: 0 },
    { amountCents: 1.5 },
    { attemptId: "not-an-id" },
    { apiKey: "bad:key" },
    { apiSecret: " " },
  ]) {
    let calls = 0;
    await assert.rejects(
      createCawlSandboxCheckout(
        { ...attempt, ...change },
        deps(async () => {
          calls++;
          return Response.json({});
        }),
      ),
      /Invalid CAWL sandbox attempt/,
    );
    assert.equal(calls, 0);
  }
});

test("unsafe responses require reconciliation", async () => {
  for (const response of [
    {
      ...checkout,
      redirectUrl:
        "https://payment.cawl-solutions.fr/hostedcheckout/live",
    },
    {
      ...checkout,
      redirectUrl:
        "https://payment.preprod.cawl-solutions.fr.evil.example/hostedcheckout/fixture",
    },
    {
      ...checkout,
      redirectUrl:
        "http://payment.preprod.cawl-solutions.fr/hostedcheckout/fixture",
    },
    {
      ...checkout,
      redirectUrl:
        "https://user@payment.preprod.cawl-solutions.fr/hostedcheckout/fixture",
    },
    { ...checkout, merchantReference: "other" },
    { ...checkout, hostedCheckoutId: "../other" },
  ]) {
    await assert.rejects(
      createCawlSandboxCheckout(
        attempt,
        deps(async () => Response.json(response)),
      ),
      /requires reconciliation/,
    );
  }
  let calls = 0;
  await assert.rejects(
    createCawlSandboxCheckout(
      attempt,
      deps(async () => {
        calls++;
        throw new Error("network error");
      }),
    ),
    /requires reconciliation/,
  );
  assert.equal(calls, 1);
});

const captured = () => ({
  status: "PAYMENT_CREATED",
  createdPaymentOutput: {
    paymentStatusCategory: "SUCCESSFUL",
    payment: {
      id: "payment-fixture",
      status: "CAPTURED",
      statusOutput: { statusCategory: "COMPLETED", statusCode: 9 },
      paymentOutput: {
        amountOfMoney: { amount: 3000, currencyCode: "EUR" },
        references: { merchantReference: ref },
      },
    },
  },
});

test("status check requires matching capture evidence", async () => {
  const statusPath = `${path}/${checkout.hostedCheckoutId}`;
  const result = await inspectCawlSandboxCheckout(
    attempt,
    checkout.hostedCheckoutId,
    deps(async (url, options) => {
      assert.equal(url, `https://payment.preprod.cawl-solutions.fr${statusPath}`);
      assert.equal(options.method, "GET");
      assert.equal(
        options.headers.Authorization,
        expectedAuthorization(`GET\n\n${now().toUTCString()}\n${statusPath}\n`),
      );
      assert.equal(options.headers["X-GCS-Idempotence-Key"], undefined);
      assert.equal(options.body, undefined);
      return Response.json(captured());
    }),
  );
  assert.deepEqual(result, {
    status: "captured",
    paymentId: "payment-fixture",
  });
});

test("inconsistent or incomplete payments stay unverified", async () => {
  for (const mutate of [
    (p) => {
      p.status = "PENDING_CAPTURE";
    },
    (p) => {
      p.status = "REFUNDED";
    },
    (p) => {
      p.statusOutput.statusCode = 5;
    },
    (p) => {
      p.statusOutput.statusCategory = "UNSUCCESSFUL";
    },
    (p) => {
      p.paymentOutput.amountOfMoney.amount = 2999;
    },
    (p) => {
      p.paymentOutput.amountOfMoney.currencyCode = "USD";
    },
    (p) => {
      p.paymentOutput.references.merchantReference = "other";
    },
    (p) => {
      delete p.paymentOutput.references;
    },
  ]) {
    const data = captured();
    mutate(data.createdPaymentOutput.payment);
    assert.deepEqual(
      await inspectCawlSandboxCheckout(
        attempt,
        checkout.hostedCheckoutId,
        deps(async () => Response.json(data)),
      ),
      { status: "unverified" },
    );
  }
  assert.deepEqual(
    await inspectCawlSandboxCheckout(
      attempt,
      checkout.hostedCheckoutId,
      deps(async () => Response.json({ status: "IN_PROGRESS" })),
    ),
    { status: "unverified" },
  );
});
