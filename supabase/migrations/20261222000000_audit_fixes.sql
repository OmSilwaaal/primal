-- Fixes from the December 2026 audit: Pro follows its buyer to a new account, the word filter stops refusing food
-- names, "avalon" is a reserved username, and the AI log records prompt-cache use.

-- ── 1. One subscription, one account at a time, but it can move ─────────────────────────────────────────────
-- Someone who bought as a guest and then signed up (or changed account) keeps Pro. A guest's purchase moves to a
-- real account at once; any other move is allowed once every 7 days, so a subscription can't be passed around.

alter table public.ai_entitlements add column if not exists moved_at timestamptz;

create or replace function public.ai_claim_entitlement(
  p_user uuid, p_original text, p_product text, p_expires timestamptz, p_environment text)
returns boolean
language plpgsql security definer set search_path = public as $$
declare
  held ai_entitlements%rowtype;
  from_guest boolean;
  to_guest boolean;
begin
  insert into ai_entitlements (original_transaction_id, user_id, product_id, expires_at, environment)
  values (p_original, p_user, p_product, p_expires, p_environment)
  on conflict (original_transaction_id) do nothing;
  select * into held from ai_entitlements where original_transaction_id = p_original for update;
  if held.revoked_through is not null and p_expires <= held.revoked_through then
    return false;
  end if;
  if held.user_id <> p_user then
    select coalesce((to_jsonb(u) ->> 'is_anonymous')::boolean, false) into from_guest from auth.users u where u.id = held.user_id;
    select coalesce((to_jsonb(u) ->> 'is_anonymous')::boolean, false) into to_guest from auth.users u where u.id = p_user;
    if not (coalesce(from_guest, false) and not coalesce(to_guest, false))
       and held.moved_at is not null and held.moved_at > now() - interval '7 days' then
      return false;
    end if;
    update ai_entitlements set user_id = p_user, moved_at = now() where original_transaction_id = p_original;
  end if;
  update ai_entitlements set product_id = p_product, expires_at = greatest(expires_at, p_expires),
    environment = p_environment, updated_at = now()
  where original_transaction_id = p_original;
  return true;
end;
$$;
revoke all on function public.ai_claim_entitlement(uuid, text, text, timestamptz, text) from public, anon, authenticated;

-- ── 2. Word filter: whole words where a food or place contains the word (aspic, raccoon, rapeseed) ──────────

create or replace function public.is_clean(t text) returns boolean
language sql immutable set search_path = public as $$
  with s as (select translate(lower(coalesce(t, '')), '013457@$', 'oieastas') as v)
  select v !~ '(nigg|faggot|retard|tranny|kike|wetback)'
     and v !~ '\m(spics?|coons?|chinks?|fuck\w*|shit\w*|cunt\w*|bitch\w*|whore\w*|slut\w*|cock|dick|pussy|rape|raped|rapes|rapist\w*)\M'
  from s;
$$;

-- ── 3. Reserved usernames: the app's new name too ───────────────────────────────────────────────────────────

alter table public.public_profiles drop constraint if exists public_profiles_username_not_avalon;
alter table public.public_profiles add constraint public_profiles_username_not_avalon
  check (username !~ '^avalon') not valid;

-- ── 4. AI log: prompt-cache tokens, so the real cost of a scan can be read back ─────────────────────────────

alter table public.ai_log add column if not exists cache_read_tokens integer not null default 0;
alter table public.ai_log add column if not exists cache_write_tokens integer not null default 0;
