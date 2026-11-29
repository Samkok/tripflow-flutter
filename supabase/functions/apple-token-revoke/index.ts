// Supabase Edge Function: apple-token-revoke
//
// Revokes the Apple refresh tokens of deleted accounts (App Review guideline
// 5.1.1(v); see _shared/apple_sign_in.ts). Deleting a user cascades to
// public.apple_sign_in_tokens, whose delete trigger moves the token to
// public.apple_token_revocations and calls this function at once through
// public.run_apple_token_revocations(); a pg_cron job calls it again every
// 30 minutes for anything that failed. Revoked rows are deleted; failures
// back off (2, 4, 8 … minutes, at most a day); rows older than 30 days are
// dropped either way.
//
// Access: verify_jwt = true AND the caller must present the service-role
// key (the database sends it from Vault). The body is ignored.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import { appleKeyFromEnv, revokeRefreshToken } from "../_shared/apple_sign_in.ts";
import { handleRevoke } from "./handler.ts";

const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const TABLE = "apple_token_revocations";

Deno.serve((req) =>
  handleRevoke(req, {
    key: appleKeyFromEnv(),
    now: () => new Date(),
    async due(limit) {
      const { data, error } = await db
        .from(TABLE)
        .select("id, refresh_token, attempts")
        .lte("next_attempt_at", new Date().toISOString())
        .order("queued_at", { ascending: true })
        .limit(limit);
      if (error) throw new Error(error.message);
      return data ?? [];
    },
    revoke: (token, secret) => revokeRefreshToken(token, secret),
    async done(id) {
      const { error } = await db.from(TABLE).delete().eq("id", id);
      if (error) throw new Error(error.message);
    },
    async failed(id, attempts, lastError, nextAttemptAt) {
      const { error } = await db
        .from(TABLE)
        .update({
          attempts,
          last_error: lastError.slice(0, 500),
          next_attempt_at: nextAttemptAt.toISOString(),
        })
        .eq("id", id);
      if (error) throw new Error(error.message);
    },
    async purge(before) {
      const { data, error } = await db
        .from(TABLE)
        .delete()
        .lt("queued_at", before.toISOString())
        .select("id");
      if (error) throw new Error(error.message);
      return data?.length ?? 0;
    },
  }).catch((e) => {
    console.error(`apple-token-revoke: ${e}`);
    return new Response(JSON.stringify({ ok: false, reason: "server_error" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  })
);
