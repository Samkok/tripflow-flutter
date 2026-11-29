-- Sign in with Google / Apple (2026-11-29).
--
-- 1. Pre-account-takeover guard.
--    "Confirm email" is OFF, so gotrue confirms every password sign-up on
--    the spot (email_confirmed_at) without anyone proving the inbox. When
--    someone later signs in with Google or Apple using the same address,
--    gotrue links the new identity to that existing account and, because
--    the account counts as confirmed, keeps its password. Someone who
--    signed up with another person's address could then still enter the
--    account the real owner now uses.
--    VoyZa's own proof of the inbox is user_profiles.email_verified_at (the
--    6-digit code). When a Google/Apple identity attaches to an account that
--    never passed it, this trigger removes the password, the email/password
--    identity and every older login session. The provider has just proved
--    the inbox, so the person signing in now keeps the account. Accounts
--    that did pass the code keep both ways in.
--    (Accounts gotrue itself sees as unconfirmed get the same clean-up from
--    gotrue, RemoveUnconfirmedIdentities, so they are left to it.)
--
--    Order inside gotrue's transaction (createAccountFromExternalIdentity,
--    LinkAccount): the identity row is inserted (this trigger runs), the
--    provider list is re-read from auth.identities, and only then is the
--    new session issued. Deleting sessions older than 10 seconds therefore
--    never touches the sign-in in progress.
--
-- 2. The provider vouched for the address (email_verified): record it in
--    VoyZa's own layer, creating the profile row of a brand-new account.
--
-- 3. user_profiles INSERT is closed to app roles. The app creates profiles
--    only through create_user_profile() (SECURITY DEFINER); the direct
--    insert path let a client write server-owned columns such as
--    email_verified_at or referral_bonus_places, which the guard above
--    relies on. create_user_profile() now also only creates the caller's
--    own row.

begin;

-- 1 + 2 -----------------------------------------------------------------
create or replace function public.handle_social_identity()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user auth.users%rowtype;
  v_email text := lower(nullif(new.identity_data->>'email', ''));
  v_provider_verified boolean :=
    lower(coalesce(new.identity_data->>'email_verified', 'false')) = 'true';
  v_app_verified boolean;
  v_full_name text :=
    nullif(trim(coalesce(new.identity_data->>'full_name',
                         new.identity_data->>'name', '')), '');
  v_first text := nullif(trim(coalesce(new.identity_data->>'given_name', '')), '');
  v_last text := nullif(trim(coalesce(new.identity_data->>'family_name', '')), '');
begin
  select * into v_user from auth.users where id = new.user_id;
  if not found then
    return new;
  end if;

  select p.email_verified_at is not null into v_app_verified
    from public.user_profiles p
   where p.user_id = new.user_id;
  v_app_verified := coalesce(v_app_verified, false);

  -- 1. Guard.
  if not v_app_verified
     and v_user.email_confirmed_at is not null
     and exists (select 1 from auth.identities i
                  where i.user_id = new.user_id and i.provider = 'email') then
    update auth.users set encrypted_password = null where id = new.user_id;
    delete from auth.identities
     where user_id = new.user_id and provider = 'email';
    -- Refresh tokens go with their sessions (ON DELETE CASCADE).
    delete from auth.sessions
     where user_id = new.user_id
       and created_at < now() - interval '10 seconds';
  end if;

  -- 2. Verified by the provider.
  if v_provider_verified and v_email is not null
     and v_email = lower(v_user.email) then
    if v_first is null and v_full_name is not null then
      v_first := split_part(v_full_name, ' ', 1);
      v_last := coalesce(v_last,
        nullif(trim(substr(v_full_name, length(v_first) + 1)), ''));
    end if;
    insert into public.user_profiles
      (user_id, email, first_name, last_name, email_verified_at)
    values
      (new.user_id, v_user.email, v_first, v_last, now())
    on conflict (user_id) do update
      set email_verified_at =
            coalesce(public.user_profiles.email_verified_at, now()),
          updated_at = now();
  end if;

  return new;
end;
$$;

revoke all on function public.handle_social_identity() from public, anon, authenticated;

drop trigger if exists on_social_identity_created on auth.identities;
create trigger on_social_identity_created
  after insert on auth.identities
  for each row
  when (new.provider in ('google', 'apple'))
  execute function public.handle_social_identity();

-- 3 ---------------------------------------------------------------------
revoke insert on public.user_profiles from anon, authenticated;

drop policy if exists "Users can insert their own profile" on public.user_profiles;
create policy "Users can insert their own profile"
  on public.user_profiles for insert to authenticated
  with check (auth.uid() = user_id);

create or replace function public.create_user_profile(
  p_user_id uuid,
  p_email text,
  p_first_name text default null,
  p_last_name text default null,
  p_phone_number text default null,
  p_profile_picture_url text default null,
  p_bio text default null,
  p_date_of_birth date default null,
  p_gender text default null,
  p_address text default null,
  p_city text default null,
  p_country text default null,
  p_preferences jsonb default '{}'::jsonb
)
returns public.user_profiles
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.user_profiles;
begin
  if auth.uid() is null or p_user_id is distinct from auth.uid() then
    raise exception 'not_allowed' using errcode = '42501';
  end if;

  insert into public.user_profiles (
    user_id, email, first_name, last_name, phone_number,
    profile_picture_url, bio, date_of_birth, gender, address, city,
    country, preferences
  ) values (
    p_user_id, p_email, p_first_name, p_last_name, p_phone_number,
    p_profile_picture_url, p_bio, p_date_of_birth, p_gender, p_address,
    p_city, p_country, p_preferences
  ) returning * into v_profile;

  return v_profile;
end;
$$;

revoke all on function public.create_user_profile(uuid, text, text, text, text, text, text, date, text, text, text, text, jsonb) from public, anon;
grant execute on function public.create_user_profile(uuid, text, text, text, text, text, text, date, text, text, text, text, jsonb) to authenticated, service_role;

commit;

-- Checks:
--   select tgname, pg_get_triggerdef(t.oid) from pg_trigger t
--     where tgrelid = 'auth.identities'::regclass and not tgisinternal;
--   select has_table_privilege('authenticated', 'public.user_profiles', 'INSERT');  -- false
--   select has_table_privilege('anon', 'public.user_profiles', 'INSERT');           -- false
--   select pg_get_functiondef('public.create_user_profile(uuid,text,text,text,text,text,text,date,text,text,text,text,jsonb)'::regprocedure);
