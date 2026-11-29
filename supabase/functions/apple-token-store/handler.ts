// The request logic of apple-token-store, kept apart from Deno.serve so it
// can be tested without a server, a database or Apple.

import {
  type AppleKey,
  appleClientSecret,
  type ExchangeResult,
  json,
} from "../_shared/apple_sign_in.ts";

export interface StoreDeps {
  /// The Sign in with Apple key, or null while the secrets are not set.
  key: AppleKey | null;
  /// The user behind the request's JWT with the Apple user IDs (sub) of
  /// their Apple identities, or null when the JWT is not a signed-in user.
  userFromJwt(jwt: string): Promise<{ id: string; appleSubs: string[] } | null>;
  exchange(code: string, clientSecret: string): Promise<ExchangeResult>;
  /// Keeps the newest refresh token of the user (one row per user).
  save(userId: string, refreshToken: string): Promise<void>;
  clientSecret?: (key: AppleKey) => Promise<string>;
}

export async function handleStore(
  req: Request,
  deps: StoreDeps,
): Promise<Response> {
  if (req.method !== "POST") {
    return json(405, { ok: false, reason: "method_not_allowed" });
  }

  // verify_jwt proves only that this is a project JWT (the anon key is one
  // too), so the user comes from auth.getUser, never from the body.
  const jwt = (req.headers.get("Authorization") ?? "").replace(
    /^Bearer\s+/i,
    "",
  );
  const user = jwt ? await deps.userFromJwt(jwt) : null;
  if (!user) return json(401, { ok: false, reason: "not_authenticated" });

  let code: unknown;
  try {
    code = (await req.json())?.code;
  } catch {
    code = undefined;
  }
  if (typeof code !== "string" || code.length < 10 || code.length > 2048) {
    return json(400, { ok: false, reason: "invalid_code" });
  }

  if (!deps.key) {
    console.error(
      "apple-token-store: APPLE_SIGNIN_KEY_ID / APPLE_SIGNIN_PRIVATE_KEY not set",
    );
    return json(503, { ok: false, reason: "not_configured" });
  }
  if (user.appleSubs.length === 0) {
    return json(400, { ok: false, reason: "no_apple_identity" });
  }

  const secret = await (deps.clientSecret ?? appleClientSecret)(deps.key);
  const exchanged = await deps.exchange(code, secret);
  if (!exchanged.ok) {
    console.error(`apple-token-store: exchange failed (${exchanged.error})`);
    return json(400, {
      ok: false,
      reason: "exchange_failed",
      error: exchanged.error,
    });
  }

  // The code must belong to this account's Apple ID: never keep a token of
  // another Apple ID against this user.
  if (!user.appleSubs.includes(exchanged.appleSub)) {
    console.error("apple-token-store: Apple ID does not match the account");
    return json(403, { ok: false, reason: "apple_id_mismatch" });
  }

  await deps.save(user.id, exchanged.refreshToken);
  return json(200, { ok: true });
}
