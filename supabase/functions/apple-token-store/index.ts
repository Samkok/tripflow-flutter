// Supabase Edge Function: apple-token-store
//
// Called by the app right after a Sign in with Apple, with Apple's one-time
// authorization code. Exchanges it for an Apple refresh token and keeps it in
// public.apple_sign_in_tokens, so deleting the account can revoke it
// (App Review guideline 5.1.1(v); see _shared/apple_sign_in.ts).
//
// Access: verify_jwt = true, and the user is resolved from the JWT with
// auth.getUser. The body carries only the code.
// Responses: { ok: true } | { ok: false, reason } with reason one of
// not_authenticated | invalid_code | not_configured | no_apple_identity
// | exchange_failed | apple_id_mismatch.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.0";
import {
  appleKeyFromEnv,
  exchangeAuthorizationCode,
} from "../_shared/apple_sign_in.ts";
import { handleStore } from "./handler.ts";

const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

Deno.serve((req) =>
  handleStore(req, {
    key: appleKeyFromEnv(),
    async userFromJwt(jwt) {
      const { data, error } = await db.auth.getUser(jwt);
      if (error || !data.user) return null;
      const appleSubs = (data.user.identities ?? [])
        .filter((i) => i.provider === "apple")
        .map((i) => String(i.identity_data?.sub ?? i.id ?? ""))
        .filter((s) => s.length > 0);
      return { id: data.user.id, appleSubs };
    },
    exchange: (code, secret) => exchangeAuthorizationCode(code, secret),
    async save(userId, refreshToken) {
      const { error } = await db.from("apple_sign_in_tokens").upsert(
        {
          user_id: userId,
          refresh_token: refreshToken,
          updated_at: new Date().toISOString(),
        },
        { onConflict: "user_id" },
      );
      if (error) throw new Error(error.message);
    },
  }).catch((e) => {
    console.error(`apple-token-store: ${e}`);
    return new Response(JSON.stringify({ ok: false, reason: "server_error" }), {
      status: 500,
      headers: { "Content-Type": "application/json" },
    });
  })
);
