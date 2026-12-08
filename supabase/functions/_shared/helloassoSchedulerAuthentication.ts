// Dedicated scheduler authentication. No default or embedded secret.
// The configured token must be a randomly generated 32-byte hexadecimal value.
const tokenPattern = /^[a-f0-9]{64}$/;
const encoder = new TextEncoder();

export function createHelloAssoSchedulerAuthenticator(secret: string | null) {
  const valid = typeof secret === "string" && tokenPattern.test(secret);
  const expected = valid ? encoder.encode(secret) : null;

  return async (request: Request): Promise<boolean> => {
    if (!expected) return false;
    const token = request.headers
      .get("authorization")
      ?.match(/^Bearer ([a-f0-9]{64})$/)?.[1];
    if (!token) return false;
    try {
      // Verify a fixed message with HMAC rather than comparing secret strings.
      const algorithm = { name: "HMAC", hash: "SHA-256" };
      const key = await crypto.subtle.importKey(
        "raw",
        expected,
        algorithm,
        false,
        ["sign"],
      );
      const candidate = await crypto.subtle.importKey(
        "raw",
        encoder.encode(token),
        algorithm,
        false,
        ["verify"],
      );
      const message = encoder.encode("pilotoki:helloasso:sandbox:maintenance");
      const signature = await crypto.subtle.sign("HMAC", key, message);
      return await crypto.subtle.verify("HMAC", candidate, signature, message);
    } catch {
      return false;
    }
  };
}
