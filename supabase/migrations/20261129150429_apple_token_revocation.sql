-- Sign in with Apple: revoke the Apple token when an account is deleted.
--
-- App Review guideline 5.1.1(v): an app offering Sign in with Apple must
-- revoke the user's Apple tokens when the account is deleted (this removes
-- the app from Settings → Apple ID → Sign in with Apple). Supabase checks
-- only Apple's ID token and keeps no Apple token, so:
--   1. the app sends Apple's one-time authorization code to the Edge
--      Function apple-token-store, which exchanges it for a refresh token
--      and keeps it in apple_sign_in_tokens (one row per account);
--   2. deleting the account (delete_user_account(), or a deletion from the
--      dashboard) cascades to that row; its delete trigger moves the token
--      to apple_token_revocations and calls apple-token-revoke at once
--      (only when the account is gone: removing the row alone revokes
--      nothing);
--   3. apple-token-revoke revokes it at Apple and deletes the queue row.
--      Failures back off; a cron job retries every 30 minutes; rows older
--      than 30 days are dropped revoked or not.
-- Nothing here can make an account deletion fail.
--
-- Both tables are closed to app roles (RLS on, no policies, no grants): only
-- the service role, used by the two Edge Functions, reads or writes them.
-- The app asks apple_token_stored() whether a token is on file.

-- ── 1. One Apple refresh token per account ───────────────────────────────
create table if not exists public.apple_sign_in_tokens (
  user_id uuid primary key references auth.users (id) on delete cascade,
  refresh_token text not null,
  updated_at timestamptz not null default now()
);

alter table public.apple_sign_in_tokens enable row level security;
revoke all on table public.apple_sign_in_tokens from anon, authenticated;

comment on table public.apple_sign_in_tokens is
  'Newest Sign in with Apple refresh token per account, kept only to revoke it when the account is deleted (App Review 5.1.1(v)). Written by the apple-token-store Edge Function. Service role only.';

-- ── 2. Tokens of deleted accounts, waiting to be revoked ─────────────────
create table if not exists public.apple_token_revocations (
  id bigint generated always as identity primary key,
  refresh_token text not null,
  queued_at timestamptz not null default now(),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default now(),
  last_error text
);

create index if not exists apple_token_revocations_due_idx
  on public.apple_token_revocations (next_attempt_at);

alter table public.apple_token_revocations enable row level security;
revoke all on table public.apple_token_revocations from anon, authenticated;

comment on table public.apple_token_revocations is
  'Apple refresh tokens of deleted accounts until apple-token-revoke has revoked them (row deleted on success; dropped after 30 days either way). Service role only.';

-- ── 3. Ask apple-token-revoke to work through the queue ──────────────────
-- Same call pattern as run_lifecycle_emails(): the service-role key comes
-- from Vault ("service_role_key"). Never raises: a failure only leaves the
-- queue for the cron job.
create or replace function public.run_apple_token_revocations()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_key text;
begin
  if not exists (
    select 1 from public.apple_token_revocations where next_attempt_at <= now()
  ) then
    return;
  end if;

  select decrypted_secret into v_key
    from vault.decrypted_secrets
   where name = 'service_role_key'
   limit 1;
  if v_key is null then
    raise warning 'run_apple_token_revocations: Vault secret "service_role_key" not set; queue kept';
    return;
  end if;

  perform net.http_post(
    url := 'https://dkbibfjszsohtixjxlle.supabase.co/functions/v1/apple-token-revoke',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'Authorization', 'Bearer ' || v_key
    ),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
exception when others then
  raise warning 'run_apple_token_revocations: %', sqlerrm;
end;
$$;

revoke all on function public.run_apple_token_revocations() from public, anon, authenticated;

-- ── 4. A deleted account's token joins the queue ─────────────────────────
-- Fires for the cascade from auth.users, inside the deletion's transaction:
-- if the deletion rolls back, so do the queue row and the HTTP request
-- (pg_net sends only committed requests). Only when the account itself is
-- gone: during the cascade its auth.users row is already invisible, while a
-- token row removed on its own (by hand, or by a later feature) leaves a
-- live account that must stay connected to Apple.
create or replace function public.queue_apple_token_revocation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from auth.users where id = old.user_id) then
    return old;
  end if;
  insert into public.apple_token_revocations (refresh_token)
  values (old.refresh_token);
  perform public.run_apple_token_revocations();
  return old;
end;
$$;

revoke all on function public.queue_apple_token_revocation() from public, anon, authenticated;

drop trigger if exists on_apple_sign_in_token_deleted on public.apple_sign_in_tokens;
create trigger on_apple_sign_in_token_deleted
  after delete on public.apple_sign_in_tokens
  for each row
  execute function public.queue_apple_token_revocation();

-- ── 5. Whether the caller's account has a token on file ──────────────────
-- The app asks before deleting an Apple account; with no token it has the
-- person confirm with Apple once more so there is one to revoke.
create or replace function public.apple_token_stored()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.apple_sign_in_tokens where user_id = auth.uid()
  );
$$;

revoke all on function public.apple_token_stored() from public, anon;
grant execute on function public.apple_token_stored() to authenticated;

-- ── 6. Retry ─────────────────────────────────────────────────────────────
select cron.schedule(
  'apple-token-revocations',
  '*/30 * * * *',
  $$ select public.run_apple_token_revocations(); $$
);
