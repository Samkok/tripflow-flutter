// deno test --allow-env supabase/functions/tests/apple_sign_in_test.ts
import {
  assert,
  assertEquals,
  assertExists,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  APPLE_CLIENT_ID,
  APPLE_TEAM_ID,
  type AppleKey,
  appleClientSecret,
  bearerRole,
  exchangeAuthorizationCode,
  jwtClaims,
  pemToDer,
  revokeRefreshToken,
} from "../_shared/apple_sign_in.ts";
import { handleStore, type StoreDeps } from "../apple-token-store/handler.ts";
import {
  backoffMinutes,
  handleRevoke,
  type QueuedToken,
  type RevokeDeps,
} from "../apple-token-revoke/handler.ts";

function b64url(s: string): string {
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

/// A JWT-shaped string with these claims (unsigned: only claims are read).
function fakeJwt(claims: Record<string, unknown>): string {
  return `${b64url('{"alg":"none"}')}.${b64url(JSON.stringify(claims))}.sig`;
}

async function testKey(): Promise<{ key: AppleKey; publicKey: CryptoKey }> {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(
    await crypto.subtle.exportKey("pkcs8", pair.privateKey),
  );
  let raw = "";
  for (const b of der) raw += String.fromCharCode(b);
  const lines = btoa(raw).match(/.{1,64}/g)!.join("\n");
  return {
    key: {
      keyId: "TESTKEY123",
      privateKeyPem: `-----BEGIN PRIVATE KEY-----\n${lines}\n-----END PRIVATE KEY-----`,
    },
    publicKey: pair.publicKey,
  };
}

function b64urlBytes(s: string): Uint8Array {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/");
  const raw = atob(b64 + "=".repeat((4 - (b64.length % 4)) % 4));
  return Uint8Array.from(raw, (c) => c.charCodeAt(0));
}

Deno.test("client secret is an ES256 JWT Apple accepts", async () => {
  const { key, publicKey } = await testKey();
  const jwt = await appleClientSecret(key, 1_800_000_000);
  const [h, p, s] = jwt.split(".");
  const header = JSON.parse(atob(h.replace(/-/g, "+").replace(/_/g, "/")));
  assertEquals(header, { alg: "ES256", kid: "TESTKEY123", typ: "JWT" });
  assertEquals(jwtClaims(jwt), {
    iss: APPLE_TEAM_ID,
    iat: 1_800_000_000,
    exp: 1_800_000_300,
    aud: "https://appleid.apple.com",
    sub: APPLE_CLIENT_ID,
  });
  const sig = b64urlBytes(s);
  assertEquals(sig.length, 64); // raw r||s, as JWS wants
  assert(
    await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      publicKey,
      sig.buffer as ArrayBuffer,
      new TextEncoder().encode(`${h}.${p}`),
    ),
  );
});

Deno.test("a key pasted with literal \\n still parses", async () => {
  const { key } = await testKey();
  const escaped = key.privateKeyPem.replace(/\n/g, "\\n");
  assertEquals(pemToDer(escaped), pemToDer(key.privateKeyPem));
  assertExists(await appleClientSecret({ ...key, privateKeyPem: escaped }));
});

Deno.test("exchange posts the code and reads the refresh token and sub", async () => {
  let sent: URLSearchParams | null = null;
  let url = "";
  const result = await exchangeAuthorizationCode("the-code", "SECRET", (u, init) => {
    url = u;
    sent = new URLSearchParams(String(init?.body));
    return Promise.resolve(
      new Response(
        JSON.stringify({
          access_token: "a",
          refresh_token: "r.1",
          id_token: fakeJwt({ sub: "001234.abc" }),
        }),
        { status: 200 },
      ),
    );
  });
  assertEquals(url, "https://appleid.apple.com/auth/token");
  assertEquals(sent!.get("client_id"), APPLE_CLIENT_ID);
  assertEquals(sent!.get("client_secret"), "SECRET");
  assertEquals(sent!.get("code"), "the-code");
  assertEquals(sent!.get("grant_type"), "authorization_code");
  assertEquals(result, { ok: true, refreshToken: "r.1", appleSub: "001234.abc" });
});

Deno.test("exchange reports Apple's error", async () => {
  const result = await exchangeAuthorizationCode("old", "S", () =>
    Promise.resolve(
      new Response(JSON.stringify({ error: "invalid_grant" }), { status: 400 }),
    ));
  assertEquals(result, { ok: false, error: "invalid_grant" });
});

Deno.test("revoke posts the refresh token", async () => {
  let sent: URLSearchParams | null = null;
  let url = "";
  const ok = await revokeRefreshToken("r.1", "S", (u, init) => {
    url = u;
    sent = new URLSearchParams(String(init?.body));
    return Promise.resolve(new Response(null, { status: 200 }));
  });
  assertEquals(ok, { ok: true });
  assertEquals(url, "https://appleid.apple.com/auth/revoke");
  assertEquals(sent!.get("token"), "r.1");
  assertEquals(sent!.get("token_type_hint"), "refresh_token");
  assertEquals(sent!.get("client_id"), APPLE_CLIENT_ID);

  const bad = await revokeRefreshToken("r.1", "S", () =>
    Promise.resolve(
      new Response(JSON.stringify({ error: "invalid_client" }), { status: 400 }),
    ));
  assertEquals(bad, { ok: false, error: "invalid_client" });
});

Deno.test("bearerRole reads the role claim", () => {
  assertEquals(bearerRole(`Bearer ${fakeJwt({ role: "service_role" })}`), "service_role");
  assertEquals(bearerRole("Bearer nonsense"), null);
  assertEquals(bearerRole(null), null);
});

// ── apple-token-store ─────────────────────────────────────────────────────

function storeDeps(over: Partial<StoreDeps> = {}) {
  const saved: Array<[string, string]> = [];
  const deps: StoreDeps = {
    key: { keyId: "K", privateKeyPem: "unused" },
    clientSecret: () => Promise.resolve("SECRET"),
    userFromJwt: (jwt) =>
      Promise.resolve(
        jwt === "user-jwt" ? { id: "user-1", appleSubs: ["001234.abc"] } : null,
      ),
    exchange: () =>
      Promise.resolve({ ok: true, refreshToken: "r.1", appleSub: "001234.abc" }),
    save: (u, t) => {
      saved.push([u, t]);
      return Promise.resolve();
    },
    ...over,
  };
  return { deps, saved };
}

function storeReq(body: unknown, jwt = "user-jwt"): Request {
  return new Request("https://x/functions/v1/apple-token-store", {
    method: "POST",
    headers: { Authorization: `Bearer ${jwt}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

Deno.test("store keeps the token of the account's own Apple ID", async () => {
  const { deps, saved } = storeDeps();
  const res = await handleStore(storeReq({ code: "c".repeat(40) }), deps);
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true });
  assertEquals(saved, [["user-1", "r.1"]]);
});

Deno.test("store refuses without a signed-in user", async () => {
  const { deps, saved } = storeDeps();
  const res = await handleStore(storeReq({ code: "c".repeat(40) }, "anon"), deps);
  assertEquals(res.status, 401);
  assertEquals(saved.length, 0);
});

Deno.test("store refuses a code of another Apple ID", async () => {
  const { deps, saved } = storeDeps({
    exchange: () =>
      Promise.resolve({ ok: true, refreshToken: "r.2", appleSub: "999.other" }),
  });
  const res = await handleStore(storeReq({ code: "c".repeat(40) }), deps);
  assertEquals(res.status, 403);
  assertEquals((await res.json()).reason, "apple_id_mismatch");
  assertEquals(saved.length, 0);
});

Deno.test("store says when the key is not set, and never exchanges", async () => {
  let exchanged = false;
  const { deps } = storeDeps({
    key: null,
    exchange: () => {
      exchanged = true;
      return Promise.resolve({ ok: false, error: "x" });
    },
  });
  const res = await handleStore(storeReq({ code: "c".repeat(40) }), deps);
  assertEquals(res.status, 503);
  assertEquals((await res.json()).reason, "not_configured");
  assertEquals(exchanged, false);
});

Deno.test("store rejects a missing code and a non-Apple account", async () => {
  const { deps } = storeDeps();
  assertEquals((await handleStore(storeReq({}), deps)).status, 400);
  const { deps: noApple } = storeDeps({
    userFromJwt: () => Promise.resolve({ id: "user-1", appleSubs: [] }),
  });
  const res = await handleStore(storeReq({ code: "c".repeat(40) }), noApple);
  assertEquals((await res.json()).reason, "no_apple_identity");
});

// ── apple-token-revoke ────────────────────────────────────────────────────

const NOW = new Date("2026-12-01T10:00:00Z");

function revokeDeps(rows: QueuedToken[], over: Partial<RevokeDeps> = {}) {
  const log = {
    done: [] as number[],
    failed: [] as Array<[number, number, string, string]>,
    purgedBefore: [] as string[],
    revoked: [] as string[],
  };
  const deps: RevokeDeps = {
    key: { keyId: "K", privateKeyPem: "unused" },
    clientSecret: () => Promise.resolve("SECRET"),
    now: () => NOW,
    due: () => Promise.resolve(rows),
    revoke: (t) => {
      log.revoked.push(t);
      return Promise.resolve(
        t === "bad" ? { ok: false, error: "invalid_client" } : { ok: true },
      );
    },
    done: (id) => {
      log.done.push(id);
      return Promise.resolve();
    },
    failed: (id, attempts, error, next) => {
      log.failed.push([id, attempts, error, next.toISOString()]);
      return Promise.resolve();
    },
    purge: (before) => {
      log.purgedBefore.push(before.toISOString());
      return Promise.resolve(0);
    },
    ...over,
  };
  return { deps, log };
}

function revokeReq(role: string): Request {
  return new Request("https://x/functions/v1/apple-token-revoke", {
    method: "POST",
    headers: { Authorization: `Bearer ${fakeJwt({ role })}` },
    body: "{}",
  });
}

Deno.test("revoke runs only for the service role", async () => {
  const { deps, log } = revokeDeps([{ id: 1, refresh_token: "r.1", attempts: 0 }]);
  const res = await handleRevoke(revokeReq("anon"), deps);
  assertEquals(res.status, 403);
  assertEquals(log.revoked.length, 0);
});

Deno.test("revoke clears revoked rows and backs off failures", async () => {
  const { deps, log } = revokeDeps([
    { id: 1, refresh_token: "r.1", attempts: 0 },
    { id: 2, refresh_token: "bad", attempts: 2 },
  ]);
  const res = await handleRevoke(revokeReq("service_role"), deps);
  assertEquals(await res.json(), { ok: true, revoked: 1, failed: 1, purged: 0 });
  assertEquals(log.done, [1]);
  // third failure → 8 minutes
  assertEquals(log.failed, [[2, 3, "invalid_client", "2026-12-01T10:08:00.000Z"]]);
  assertEquals(log.purgedBefore, ["2026-11-01T10:00:00.000Z"]);
});

Deno.test("revoke keeps the queue while the key is not set", async () => {
  const { deps, log } = revokeDeps(
    [{ id: 1, refresh_token: "r.1", attempts: 0 }],
    { key: null },
  );
  const res = await handleRevoke(revokeReq("service_role"), deps);
  assertEquals((await res.json()).skipped, "not_configured");
  assertEquals(log.revoked.length, 0);
  assertEquals(log.failed.length, 0);
  assertEquals(log.purgedBefore.length, 1); // old rows still go
});

Deno.test("backoff doubles up to a day", () => {
  assertEquals(backoffMinutes(1), 2);
  assertEquals(backoffMinutes(5), 32);
  assertEquals(backoffMinutes(20), 1440);
});
