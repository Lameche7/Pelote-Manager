// Server-only primitive; no access to production credentials in this module.
export type CredentialContext = {
  clubId: string;
  environment: "sandbox" | "production";
  organizationSlug: string;
  credentialRef: string;
  keyVersion: string;
};

export type CredentialEnvelope = {
  version: 1;
  keyVersion: string;
  nonce: string;
  ciphertext: string;
};

const encoder = new TextEncoder();
const decoder = new TextDecoder("utf-8", { fatal: true });

function aad(context: CredentialContext): Uint8Array<ArrayBuffer> {
  const values = [
    context.clubId,
    context.environment,
    context.organizationSlug,
    context.credentialRef,
    context.keyVersion,
  ];
  if (values.some((value) => !value.trim())) {
    throw new Error("Invalid credential context");
  }
  return encoder.encode(JSON.stringify(["helloasso-credential", 1, ...values]));
}

function base64(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes));
}

function unbase64(value: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(atob(value), (char) => char.charCodeAt(0));
}

async function importKey(key: Uint8Array<ArrayBuffer>): Promise<CryptoKey> {
  if (key.byteLength !== 32) throw new Error("Invalid encryption key length");
  return crypto.subtle.importKey("raw", key, "AES-GCM", false, [
    "encrypt",
    "decrypt",
  ]);
}

export async function sealCredential(
  plaintext: string,
  context: CredentialContext,
  key: Uint8Array<ArrayBuffer>,
): Promise<CredentialEnvelope> {
  if (!plaintext || encoder.encode(plaintext).byteLength > 16384) {
    throw new Error("Invalid credential payload");
  }
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await crypto.subtle.encrypt(
    {
      name: "AES-GCM",
      iv: nonce,
      additionalData: aad(context),
      tagLength: 128,
    },
    await importKey(key),
    encoder.encode(plaintext),
  );
  return {
    version: 1,
    keyVersion: context.keyVersion,
    nonce: base64(nonce),
    ciphertext: base64(new Uint8Array(ciphertext)),
  };
}

export async function openCredential(
  envelope: CredentialEnvelope,
  context: CredentialContext,
  key: Uint8Array<ArrayBuffer>,
): Promise<string> {
  try {
    if (
      envelope.version !== 1 ||
      envelope.keyVersion !== context.keyVersion ||
      envelope.nonce.length !== 16 ||
      envelope.ciphertext.length > 22000
    ) {
      throw new Error("Invalid envelope");
    }
    const nonce = unbase64(envelope.nonce);
    if (nonce.byteLength !== 12) throw new Error("Invalid nonce");
    const plaintext = await crypto.subtle.decrypt(
      {
        name: "AES-GCM",
        iv: nonce,
        additionalData: aad(context),
        tagLength: 128,
      },
      await importKey(key),
      unbase64(envelope.ciphertext),
    );
    return decoder.decode(plaintext);
  } catch {
    // Never propagate provider data, plaintext, ciphertext or key material.
    throw new Error("Credential decryption failed");
  }
}
