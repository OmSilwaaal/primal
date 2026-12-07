-- Hardening for the social tables, avatars and Pro entitlements (security review, December 2026).
--
--   1. A friendship's two people can never change: accepting may only set the status. Before this, whoever was
--      asked could rewrite who asked, and so make themselves friends with anyone.
--   2. Only real accounts (not the anonymous ones guests get for AI) can create profiles, send requests, share
--      meals, upload avatars, block or report. Reading needs a sign-in too.
--   3. Blocking and reporting (App Store guideline 1.2 for apps with user content). A block hides each person
--      from the other everywhere and ends any friendship or request between them.
--   4. Limits on what people can write: lengths, no hidden characters, reserved usernames, a basic word filter,
--      avatars only from our own storage, sane meal values, and rate limits on requests, search, meals and reports.
--   5. A refunded or revoked subscription stops unlocking Pro (see the app-store-notifications function).
--
-- New CHECK constraints are NOT VALID: they apply to every new or changed row without failing on old ones.

-- ── Who is calling ──────────────────────────────────────────────────────────────────────────────────────────

/** A signed-in, non-anonymous account. */
create or replace function public.is_real_user() returns boolean
language sql stable set search_path = public as $$
  select auth.uid() is not null and coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false;
$$;

-- ── Rate limits (the same atomic counters as AI, under their own bucket names) ─────────────────────────────

/** Takes one unit from the caller's `kind` bucket for this UTC day (or minute); raises when it's used up.
 *  The server itself (service role, no signed-in user) isn't limited; signed-out visitors can't write at all. */
create or replace function public.social_take(p_kind text, p_limit integer, p_per_minute boolean default false)
returns void
language plpgsql security definer set search_path = public as $$
declare
  w timestamptz := date_trunc(case when p_per_minute then 'minute' else 'day' end, now(), 'UTC');
begin
  if auth.uid() is null then return; end if;
  if ai_take(array['social:' || p_kind || ':' || auth.uid()::text], array[w], array[p_limit]) <> 0 then
    raise exception 'rate limit: %', p_kind using errcode = 'P0001', hint = 'Try again later.';
  end if;
end;
$$;
revoke all on function public.social_take(text, integer, boolean) from public, anon, authenticated;

-- ── Text rules ──────────────────────────────────────────────────────────────────────────────────────────────

/** No control characters, zero-width characters, direction overrides or byte-order marks. */
create or replace function public.is_plain_text(t text) returns boolean
language sql immutable set search_path = public as $$
  select t is null or t !~ '[\x01-\x1f\x7f​-‏‪-‮⁠-⁤﻿]';
$$;

/** A basic word filter: slurs anywhere (also inside usernames), strong profanity as whole words. Common
 *  look-alike characters (0→o, 1→i, 3→e, 4→a, 5→s, 7→t, @→a, $→s) are read as letters first. A starting point;
 *  reports catch the rest. */
create or replace function public.is_clean(t text) returns boolean
language sql immutable set search_path = public as $$
  with s as (select translate(lower(coalesce(t, '')), '013457@$', 'oieastas') as v)
  select v !~ '(nigg|faggot|retard|tranny|kike|spic\M|chink|wetback|coon\M)'
     and v !~ '\m(fuck\w*|shit\w*|cunt\w*|bitch\w*|whore\w*|slut\w*|cock|dick|pussy|rape\w*)\M'
  from s;
$$;

-- ── 1. Friendships: accepting may only change the status ──────────────────────────────────────────────────

revoke update on public.friendships from anon, authenticated;
grant update (status) on public.friendships to authenticated;

create or replace function public.friendships_guard() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.id <> old.id or new.requester_id <> old.requester_id or new.addressee_id <> old.addressee_id
     or new.created_at <> old.created_at then
    raise exception 'a friendship''s people can''t change' using errcode = '42501';
  end if;
  return new;
end;
$$;
drop trigger if exists friendships_guard on public.friendships;
create trigger friendships_guard before update on public.friendships
  for each row execute function public.friendships_guard();

-- ── 3. Blocks and reports ───────────────────────────────────────────────────────────────────────────────────

create table if not exists public.blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
alter table public.blocks enable row level security;

/** True when either has blocked the other. Only answers about the caller, so it can't map anyone else's blocks. */
create or replace function public.is_blocked(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() in (a, b) and exists (
    select 1 from blocks where (blocker_id = a and blocked_id = b) or (blocker_id = b and blocked_id = a));
$$;

drop policy if exists "see own blocks" on public.blocks;
drop policy if exists "block someone" on public.blocks;
drop policy if exists "unblock" on public.blocks;
create policy "see own blocks" on public.blocks for select to authenticated using (blocker_id = auth.uid());
create policy "block someone" on public.blocks for insert to authenticated
  with check (blocker_id = auth.uid() and public.is_real_user());
create policy "unblock" on public.blocks for delete to authenticated using (blocker_id = auth.uid());

/** A block ends any friendship or request between the two. */
create or replace function public.blocks_end_friendship() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform social_take('block', 100);
  delete from friendships
  where least(requester_id, addressee_id) = least(new.blocker_id, new.blocked_id)
    and greatest(requester_id, addressee_id) = greatest(new.blocker_id, new.blocked_id);
  return new;
end;
$$;
drop trigger if exists blocks_end_friendship on public.blocks;
create trigger blocks_end_friendship after insert on public.blocks
  for each row execute function public.blocks_end_friendship();

create table if not exists public.reports (
  id          bigint generated always as identity primary key,
  reporter_id uuid not null references auth.users (id) on delete cascade,
  reported_id uuid not null references auth.users (id) on delete cascade,
  reason      text not null check (reason in ('spam', 'harassment', 'inappropriate', 'impersonation', 'other')),
  detail      text not null default '' check (char_length(detail) <= 500 and public.is_plain_text(detail)),
  status      text not null default 'open' check (status in ('open', 'actioned', 'dismissed')),
  created_at  timestamptz not null default now(),
  check (reporter_id <> reported_id)
);
create index if not exists reports_open on public.reports (created_at) where status = 'open';
alter table public.reports enable row level security;
-- Write-only for the app: reports are read and handled in the dashboard (service role).
drop policy if exists "report someone" on public.reports;
create policy "report someone" on public.reports for insert to authenticated
  with check (reporter_id = auth.uid() and status = 'open' and public.is_real_user());

create or replace function public.reports_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform social_take('report', 20);
  return new;
end;
$$;
drop trigger if exists reports_limit on public.reports;
create trigger reports_limit before insert on public.reports for each row execute function public.reports_limit();

-- ── are_friends only answers about the caller ─────────────────────────────────────────────────────────────

create or replace function public.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select auth.uid() in (a, b) and exists (
    select 1 from public.friendships
    where status = 'accepted'
      and ((requester_id = a and addressee_id = b) or (requester_id = b and addressee_id = a))
  );
$$;
revoke execute on function public.are_friends(uuid, uuid) from public, anon;
revoke execute on function public.can_view_meals(uuid) from public, anon;
revoke execute on function public.is_blocked(uuid, uuid) from public, anon;
grant execute on function public.are_friends(uuid, uuid) to authenticated;
grant execute on function public.can_view_meals(uuid) to authenticated;
grant execute on function public.is_blocked(uuid, uuid) to authenticated;

-- ── 2 & 3. Policies: sign-in to read, a real account to write, blocks hide people from each other ─────────

drop policy if exists "read profiles" on public.public_profiles;
drop policy if exists "insert own profile" on public.public_profiles;
drop policy if exists "update own profile" on public.public_profiles;
create policy "read profiles" on public.public_profiles for select to authenticated
  using (user_id = auth.uid()
         or (not public.is_blocked(auth.uid(), user_id)
             and (not is_private or public.are_friends(auth.uid(), user_id))));
create policy "insert own profile" on public.public_profiles for insert to authenticated
  with check (user_id = auth.uid() and public.is_real_user());
create policy "update own profile" on public.public_profiles for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and public.is_real_user());

drop policy if exists "read own friendships" on public.friendships;
drop policy if exists "send request" on public.friendships;
drop policy if exists "accept request" on public.friendships;
drop policy if exists "remove friendship" on public.friendships;
create policy "read own friendships" on public.friendships for select to authenticated
  using (auth.uid() in (requester_id, addressee_id));
create policy "send request" on public.friendships for insert to authenticated
  with check (requester_id = auth.uid() and status = 'pending' and public.is_real_user()
              and not public.is_blocked(requester_id, addressee_id));
create policy "accept request" on public.friendships for update to authenticated
  using (addressee_id = auth.uid() and status = 'pending')
  with check (addressee_id = auth.uid() and status = 'accepted' and public.is_real_user());
create policy "remove friendship" on public.friendships for delete to authenticated
  using (auth.uid() in (requester_id, addressee_id));

create or replace function public.friendships_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform social_take('friend_request', 30);
  if (select count(*) from friendships where requester_id = new.requester_id and status = 'pending') >= 100 then
    raise exception 'too many open requests' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
drop trigger if exists friendships_limit on public.friendships;
create trigger friendships_limit before insert on public.friendships
  for each row execute function public.friendships_limit();

drop policy if exists "read visible meals" on public.shared_meals;
drop policy if exists "write own meals" on public.shared_meals;
drop policy if exists "update own meals" on public.shared_meals;
drop policy if exists "delete own meals" on public.shared_meals;
create policy "read visible meals" on public.shared_meals for select to authenticated
  using (user_id = auth.uid() or (public.can_view_meals(user_id) and not public.is_blocked(auth.uid(), user_id)));
create policy "write own meals" on public.shared_meals for insert to authenticated
  with check (user_id = auth.uid() and public.is_real_user());
create policy "update own meals" on public.shared_meals for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and public.is_real_user());
create policy "delete own meals" on public.shared_meals for delete to authenticated
  using (user_id = auth.uid());

/** At most 200 shared meals a day per person (counted from what's stored, so re-sending the same meals is free). */
create or replace function public.shared_meals_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from shared_meals
      where user_id = new.user_id and eaten_at > now() - interval '1 day' and id <> new.id) >= 200 then
    raise exception 'too many meals shared today' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
drop trigger if exists shared_meals_limit on public.shared_meals;
create trigger shared_meals_limit before insert on public.shared_meals
  for each row execute function public.shared_meals_limit();

-- ── 4. What may be written ───────────────────────────────────────────────────────────────────────────────

alter table public.public_profiles
  drop constraint if exists profiles_display_name_ok,
  drop constraint if exists profiles_bio_ok,
  drop constraint if exists profiles_username_ok,
  drop constraint if exists profiles_avatar_ok;
alter table public.public_profiles
  add constraint profiles_display_name_ok
    check (char_length(display_name) <= 40 and public.is_plain_text(display_name) and public.is_clean(display_name)) not valid,
  add constraint profiles_bio_ok
    check (public.is_plain_text(bio) and public.is_clean(bio)) not valid,
  add constraint profiles_username_ok
    check (public.is_clean(username)
           and username !~ '^(vitalis.*|.*official.*|admin.*|support.*|help|staff|moderator|mod|root|system|team|security|null|undefined|everyone)$') not valid,
  -- Only our own avatars bucket, in the person's own folder: a profile can't make every viewer's phone fetch
  -- some other server (which would see their address) or an enormous file.
  add constraint profiles_avatar_ok
    check (avatar_url is null
           or avatar_url ~ ('^https://[a-z0-9]{20}\.supabase\.co/storage/v1/object/public/avatars/'
                            || user_id::text || '/avatar\.jpg(\?v=[0-9]{1,12})?$')) not valid;

alter table public.shared_meals
  drop constraint if exists shared_meals_values_ok;
alter table public.shared_meals
  add constraint shared_meals_values_ok check (
    char_length(food_name) between 1 and 120 and public.is_plain_text(food_name) and public.is_clean(food_name)
    and char_length(source) <= 40 and public.is_plain_text(source)
    and calories between 0 and 20000 and protein between 0 and 5000 and carbohydrates between 0 and 5000
    and total_fat between 0 and 5000 and serving_size between 0 and 10000
    and eaten_at between '2020-01-01' and now() + interval '2 days'
  ) not valid;

-- Avatars: images only, at most 2 MB (the app sends a ~40 KB square JPEG).
update storage.buckets
  set file_size_limit = 2097152, allowed_mime_types = array['image/jpeg', 'image/png', 'image/heic', 'image/webp']
  where id = 'avatars';

drop policy if exists "upload own avatar" on storage.objects;
drop policy if exists "replace own avatar" on storage.objects;
create policy "upload own avatar" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_real_user());
create policy "replace own avatar" on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_real_user());

-- ── Discovery: real accounts only, 3+ characters, rate limited, blocks respected ─────────────────────────

drop function if exists public.search_profiles(text);
create function public.search_profiles(q text)
returns table (user_id uuid, username text, display_name text, avatar_url text, is_private boolean)
language plpgsql volatile security definer set search_path = public as $$
declare
  term text := replace(replace(replace(trim(coalesce(q, '')), '\', ''), '%', ''), '_', '\_');
begin
  if not public.is_real_user() or char_length(term) < 3 then return; end if;
  perform social_take('search_minute', 10, true);
  perform social_take('search', 100);
  return query
    select p.user_id, p.username, p.display_name, p.avatar_url, p.is_private
    from public_profiles p
    where p.user_id <> auth.uid()
      and not public.is_blocked(auth.uid(), p.user_id)
      and (p.username ilike term || '%' or p.display_name ilike '%' || term || '%')
    order by p.username
    limit 20;
end;
$$;
revoke all on function public.search_profiles(text) from public, anon;
grant execute on function public.search_profiles(text) to authenticated;

create or replace function public.profiles_basic(ids uuid[])
returns table (user_id uuid, username text, display_name text, avatar_url text, is_private boolean)
language sql stable security definer set search_path = public as $$
  select p.user_id, p.username, p.display_name, p.avatar_url, p.is_private
  from public.public_profiles p
  where p.user_id = any(ids[1:200])
    and (p.user_id = auth.uid()
         or (not public.is_blocked(auth.uid(), p.user_id)
             and exists (select 1 from public.friendships f
                         where auth.uid() in (f.requester_id, f.addressee_id)
                           and p.user_id in (f.requester_id, f.addressee_id))));
$$;
revoke all on function public.profiles_basic(uuid[]) from public, anon;
grant execute on function public.profiles_basic(uuid[]) to authenticated;

-- ── 5. Refunds and revocations ───────────────────────────────────────────────────────────────────────────

-- Everything up to this date is refunded or revoked: that purchase no longer unlocks Pro. A new purchase of the
-- same subscription (which keeps its original transaction id) runs past it and works again.
alter table public.ai_entitlements add column if not exists revoked_through timestamptz;

create or replace function public.ai_claim_entitlement(
  p_user uuid, p_original text, p_product text, p_expires timestamptz, p_environment text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  owner uuid;
  revoked timestamptz;
begin
  insert into ai_entitlements (original_transaction_id, user_id, product_id, expires_at, environment)
  values (p_original, p_user, p_product, p_expires, p_environment)
  on conflict (original_transaction_id) do nothing;
  select user_id, revoked_through into owner, revoked
    from ai_entitlements where original_transaction_id = p_original for update;
  if owner <> p_user then
    return false;
  end if;
  if revoked is not null and p_expires <= revoked then
    return false;
  end if;
  update ai_entitlements set product_id = p_product, expires_at = greatest(expires_at, p_expires),
    environment = p_environment, updated_at = now()
  where original_transaction_id = p_original;
  return true;
end;
$$;

/** Called by the app-store-notifications function when Apple reports a refund or revocation. */
create or replace function public.ai_revoke_entitlement(p_original text, p_through timestamptz)
returns void
language sql security definer set search_path = public as $$
  update ai_entitlements
  set revoked_through = greatest(coalesce(revoked_through, '-infinity'), p_through),
      expires_at = least(expires_at, now()), updated_at = now()
  where original_transaction_id = p_original;
$$;
revoke all on function public.ai_claim_entitlement(uuid, text, text, timestamptz, text) from public, anon, authenticated;
revoke all on function public.ai_revoke_entitlement(text, timestamptz) from public, anon, authenticated;
