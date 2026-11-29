// Sign in with Apple, server side: the client secret, the code exchange and
// token revocation (https://appleid.apple.com/auth/token and /auth/revoke).
//
// Why: App Review guideline 5.1.1(v). An app that offers Sign in with Apple
// must revoke the user's Apple tokens when the account is deleted, which
// removes the app from Settings → Apple ID → Sign in with Apple. Supabase
// only checks Apple's ID token at sign-in and keeps no Apple token, so the
// app hands Apple's one-time authorization code to apple-token-store, which
// exchanges it for a refresh token kept in public.apple_sign_in_tokens.
// Deleting the account queues that token (public.apple_token_revocations)
// and apple-token-revoke revokes it.
//
// Secrets (Edge Function secrets, never in the repo):
//   APPLE_SIGNIN_KEY_ID       the 10-character ID of a "Sign in with Apple" key
//   APPLE_SIGNIN_PRIVATE_KEY  that key's .p8 file, PEM text as downloaded
// The team ID and the client ID (the app's bundle ID) are public.

export const APPLE_TEAM_ID = "J57YQ6F7J9";
export const APPLE_CLIENT_ID = "com.superiordev.voyza";
const APPLE_AUDIENCE = "https://appleid.apple.com";
const TOKEN_URL = "https://appleid.apple.com/auth/token";
const REVOKE_URL = "https://appleid.apple.com/auth/revoke";

export interface AppleKey {
  keyId: string;
  privateKeyPem: string;
}

/// The key from the Edge Function secrets, or null while it is not set.
export function appleKeyFromEnv(): AppleKey | null {
  const keyId = Deno.env.get("APPLE_SIGNIN_KEY_ID")?.trim();
  const privateKeyPem = Deno.env.get("APPLE_SIGNIN_PRIVATE_KEY")?.trim();
  if (!keyId || !privateKeyPem) return null;
  return { keyId, privateKeyPem };
}

function base64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64urlJson(value: unknown): string {
  return base64url(new TextEncoder().encode(JSON.stringify(value)));
}

/// PKCS#8 PEM (Apple's .p8) → DER bytes. Accepts the text pasted with real
/// line breaks or with literal "\n" sequences.
export function pemToDer(pem: string): Uint8Array {
  const body = pem
    .replace(/\\n/g, "\n")
    .replace(/-----BEGIN [A-Z ]+-----/, "")
    .replace(/-----END [A-Z ]+-----/, "")
    .replace(/\s+/g, "");
  const raw = atob(body);
  const der = new Uint8Array(raw.length);
  for (let i = 0; i < raw.length; i++) der[i] = raw.charCodeAt(i);
  return der;
}

/// The client_secret Apple's endpoints take: an ES256 JWT signed with the
/// Sign in with Apple key. WebCrypto's ECDSA signature is already the raw
/// r||s form JWS uses, so no JWT library is needed. Valid for 5 minutes;
/// a fresh one is made per run.
export async function appleClientSecret(
  key: AppleKey,
  nowSeconds = Math.floor(Date.now() / 1000),
): Promise<string> {
  const header = { alg: "ES256", kid: key.keyId, typ: "JWT" };
  const claims = {
    iss: APPLE_TEAM_ID,
    iat: nowSeconds,
    exp: nowSeconds + 300,
    aud: APPLE_AUDIENCE,
    sub: APPLE_CLIENT_ID,
  };
  const signingInput = `${base64urlJson(header)}.${base64urlJson(claims)}`;
  const cryptoKey = await crypto.subtle.importKey(
    "pkcs8",
    // A fresh, unshared buffer (newer TypeScript wants an ArrayBuffer here).
    pemToDer(key.privateKeyPem).buffer as ArrayBuffer,
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    cryptoKey,
    new TextEncoder().encode(signingInput),
  );
  return `${signingInput}.${base64url(new Uint8Array(signature))}`;
}

/// The claims of a JWT, without checking its signature. Only used on the
/// id_token Apple returns from the token endpoint, over TLS, to a request
/// signed with our own key.
export function jwtClaims(jwt: string): Record<string, unknown> | null {
  const parts = jwt.split(".");
  if (parts.length !== 3) return null;
  try {
    const b64 = parts[1].replace(/-/g, "+").replace(/_/g, "/");
    const pad = b64.length % 4 ? "=".repeat(4 - (b64.length % 4)) : "";
    return JSON.parse(atob(b64 + pad));
  } catch {
    return null;
  }
}

export type Fetch = (input: string, init?: RequestInit) => Promise<Response>;

export type ExchangeResult =
  | { ok: true; refreshToken: string; appleSub: string }
  | { ok: false; error: string };

/// Exchanges the app's one-time authorization code (valid 5 minutes, single
/// use) for a refresh token, and reads the Apple user ID (sub) it belongs to.
export async function exchangeAuthorizationCode(
  code: string,
  clientSecret: string,
  fetchFn: Fetch = fetch,
): Promise<ExchangeResult> {
  const res = await fetchFn(TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: APPLE_CLIENT_ID,
      client_secret: clientSecret,
      code,
      grant_type: "authorization_code",
    }).toString(),
  });
  let body: Record<string, unknown> = {};
  try {
    body = await res.json();
  } catch {
    // Apple answered with something that is not JSON.
  }
  if (!res.ok) {
    return { ok: false, error: String(body.error ?? `http_${res.status}`) };
  }
  const refreshToken = body.refresh_token;
  const sub = typeof body.id_token === "string"
    ? jwtClaims(body.id_token)?.sub
    : undefined;
  if (typeof refreshToken !== "string" || !refreshToken) {
    return { ok: false, error: "no_refresh_token" };
  }
  if (typeof sub !== "string" || !sub) {
    return { ok: false, error: "no_subject" };
  }
  return { ok: true, refreshToken, appleSub: sub };
}

export type RevokeResult = { ok: true } | { ok: false; error: string };

/// Revokes a refresh token. Apple answers 200 both when it revoked the
/// token and when the token was already invalid, so a retry is harmless.
export async function revokeRefreshToken(
  refreshToken: string,
  clientSecret: string,
  fetchFn: Fetch = fetch,
): Promise<RevokeResult> {
  const res = await fetchFn(REVOKE_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: APPLE_CLIENT_ID,
      client_secret: clientSecret,
      token: refreshToken,
      token_type_hint: "refresh_token",
    }).toString(),
  });
  if (res.ok) {
    await res.body?.cancel();
    return { ok: true };
  }
  let error = `http_${res.status}`;
  try {
    const body = await res.json();
    if (body?.error) error = String(body.error);
  } catch {
    // keep the status code
  }
  return { ok: false, error };
}

/// The `role` claim of a bearer JWT, or null. The gateway (verify_jwt)
/// checks the signature.
export function bearerRole(authHeader: string | null): string | null {
  const token = (authHeader ?? "").replace(/^Bearer\s+/i, "");
  const role = jwtClaims(token)?.role;
  return typeof role === "string" ? role : null;
}

export function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
