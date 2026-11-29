// The request logic of apple-token-revoke, kept apart from Deno.serve so it
// can be tested without a server, a database or Apple.

import {
  type AppleKey,
  appleClientSecret,
  bearerRole,
  json,
  type RevokeResult,
} from "../_shared/apple_sign_in.ts";

export interface QueuedToken {
  id: number;
  refresh_token: string;
  attempts: number;
}

export interface RevokeDeps {
  /// The Sign in with Apple key, or null while the secrets are not set.
  key: AppleKey | null;
  now(): Date;
  /// Queued tokens whose next attempt is due, oldest first.
  due(limit: number): Promise<QueuedToken[]>;
  revoke(refreshToken: string, clientSecret: string): Promise<RevokeResult>;
  /// Revoked: the queue row (and with it the token) goes.
  done(id: number): Promise<void>;
  failed(
    id: number,
    attempts: number,
    error: string,
    nextAttemptAt: Date,
  ): Promise<void>;
  /// Drops queue rows older than [before] (revoked or not) and says how many.
  purge(before: Date): Promise<number>;
  clientSecret?: (key: AppleKey) => Promise<string>;
}

export const BATCH = 25;
/// Tokens of deleted accounts are not kept longer than this, revoked or not.
export const KEEP_DAYS = 30;

/// Minutes until the next try after [attempts] failures: 2, 4, 8 … capped
/// at a day.
export function backoffMinutes(attempts: number): number {
  return Math.min(2 ** Math.max(1, attempts), 24 * 60);
}

export async function handleRevoke(
  req: Request,
  deps: RevokeDeps,
): Promise<Response> {
  // Only the database calls this (public.run_apple_token_revocations, with
  // the service-role key from Vault). The anon key is a valid JWT too, so
  // the gateway's check alone is not enough.
  if (bearerRole(req.headers.get("Authorization")) !== "service_role") {
    return json(403, { ok: false, reason: "forbidden" });
  }

  const now = deps.now();
  const purged = await deps.purge(
    new Date(now.getTime() - KEEP_DAYS * 24 * 60 * 60 * 1000),
  );
  if (purged > 0) {
    console.error(
      `apple-token-revoke: dropped ${purged} token(s) still unrevoked after ${KEEP_DAYS} days`,
    );
  }

  if (!deps.key) {
    console.error(
      "apple-token-revoke: APPLE_SIGNIN_KEY_ID / APPLE_SIGNIN_PRIVATE_KEY not set; queue kept",
    );
    return json(200, { ok: true, skipped: "not_configured", purged });
  }

  const rows = await deps.due(BATCH);
  if (rows.length === 0) return json(200, { ok: true, revoked: 0, purged });

  const secret = await (deps.clientSecret ?? appleClientSecret)(deps.key);
  let revoked = 0;
  let failed = 0;
  for (const row of rows) {
    let result: RevokeResult;
    try {
      result = await deps.revoke(row.refresh_token, secret);
    } catch (e) {
      result = { ok: false, error: `network: ${e}` };
    }
    if (result.ok) {
      await deps.done(row.id);
      revoked++;
    } else {
      const attempts = row.attempts + 1;
      await deps.failed(
        row.id,
        attempts,
        result.error,
        new Date(now.getTime() + backoffMinutes(attempts) * 60 * 1000),
      );
      console.error(
        `apple-token-revoke: revoke failed (${result.error}), attempt ${attempts}`,
      );
      failed++;
    }
  }
  return json(200, { ok: true, revoked, failed, purged });
}
