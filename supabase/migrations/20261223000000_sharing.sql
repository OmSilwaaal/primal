-- Friends share food and goals, not scores (December 2026).
--
-- * Shared meals are names and times only: calories, macros and amounts are blanked, for every app version.
-- * Weekly trophies are no longer shown to friends (rows are kept; only their owner can read them).
-- * Goals someone met can be shared with friends, off until they turn it on.
-- * Friends can send each other a meal: what they're eating and a short note, with a reaction back.
--
-- Nothing here deletes a row. Needs 20261207000000_hardening.sql and 20261222000000_audit_fixes.sql.

-- ── 1. No numbers on shared meals ─────────────────────────────────────────────────────────────────────────

create or replace function public.shared_meals_no_numbers() returns trigger
language plpgsql set search_path = public as $$
begin
  new.calories := 0; new.protein := 0; new.carbohydrates := 0; new.total_fat := 0; new.serving_size := 0;
  new.source := '';
  return new;
end;
$$;
drop trigger if exists shared_meals_no_numbers on public.shared_meals;
create trigger shared_meals_no_numbers before insert or update on public.shared_meals
  for each row execute function public.shared_meals_no_numbers();
-- Rows from before the text rules that wouldn't pass them now are left alone (an update would be refused); the app
-- doesn't show their numbers.
update public.shared_meals set source = ''
  where (calories <> 0 or protein <> 0 or carbohydrates <> 0 or total_fat <> 0 or serving_size <> 0 or source <> '')
    and char_length(food_name) between 1 and 120 and public.is_plain_text(food_name) and public.is_clean(food_name)
    and eaten_at between '2020-01-01' and now() + interval '2 days';

-- ── 2. Scores are private ─────────────────────────────────────────────────────────────────────────────────

drop policy if exists "read trophies" on public.weekly_trophies;
create policy "read trophies" on public.weekly_trophies for select to authenticated
  using (user_id = auth.uid());

-- ── 3. Goals met ──────────────────────────────────────────────────────────────────────────────────────────

alter table public.public_profiles
  add column if not exists goal_visibility text not null default 'nobody'
  check (goal_visibility in ('friends', 'nobody'));

create table if not exists public.shared_goals (
  user_id    uuid not null references auth.users (id) on delete cascade,
  goal_id    uuid not null,
  day        date not null,
  title      text not null check (char_length(title) between 1 and 80 and public.is_plain_text(title) and public.is_clean(title)),
  icon       text not null default 'target' check (icon ~ '^[a-z0-9.]{1,40}$'),
  created_at timestamptz not null default now(),
  primary key (user_id, goal_id, day)
);
create index if not exists shared_goals_recent on public.shared_goals (user_id, day desc);
alter table public.shared_goals enable row level security;
revoke all on public.shared_goals from anon;

create or replace function public.can_view_goals(owner uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select owner = auth.uid() or (
    public.are_friends(auth.uid(), owner) and not public.is_blocked(auth.uid(), owner)
    and exists (select 1 from public.public_profiles p where p.user_id = owner and p.goal_visibility = 'friends'));
$$;
revoke execute on function public.can_view_goals(uuid) from public, anon;
grant execute on function public.can_view_goals(uuid) to authenticated;

drop policy if exists "read goals" on public.shared_goals;
drop policy if exists "write own goals" on public.shared_goals;
drop policy if exists "update own goals" on public.shared_goals;
drop policy if exists "delete own goals" on public.shared_goals;
create policy "read goals" on public.shared_goals for select to authenticated using (public.can_view_goals(user_id));
create policy "write own goals" on public.shared_goals for insert to authenticated
  with check (user_id = auth.uid() and public.is_real_user()
              and day between current_date - 14 and current_date + 1);
create policy "update own goals" on public.shared_goals for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.is_real_user() and day between current_date - 14 and current_date + 1);
create policy "delete own goals" on public.shared_goals for delete to authenticated using (user_id = auth.uid());

/** At most 50 goals a day per person. */
create or replace function public.shared_goals_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from shared_goals
      where user_id = new.user_id and day = new.day and goal_id <> new.goal_id) >= 50 then
    raise exception 'too many goals shared' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
drop trigger if exists shared_goals_limit on public.shared_goals;
create trigger shared_goals_limit before insert on public.shared_goals
  for each row execute function public.shared_goals_limit();

-- ── 4. Sending a meal ─────────────────────────────────────────────────────────────────────────────────────

create table if not exists public.sent_meals (
  id           uuid primary key default gen_random_uuid(),
  sender_id    uuid not null references auth.users (id) on delete cascade,
  recipient_id uuid not null references auth.users (id) on delete cascade,
  foods        text not null check (char_length(foods) between 1 and 400 and public.is_plain_text(foods) and public.is_clean(foods)),
  note         text not null default '' check (char_length(note) <= 160 and public.is_plain_text(note) and public.is_clean(note)),
  created_at   timestamptz not null default now(),
  seen_at      timestamptz,
  reaction     text check (reaction in ('love', 'nice', 'want')),
  check (sender_id <> recipient_id)
);
create index if not exists sent_meals_to on public.sent_meals (recipient_id, created_at desc);
create index if not exists sent_meals_from on public.sent_meals (sender_id, created_at desc);
alter table public.sent_meals enable row level security;
revoke all on public.sent_meals from anon, authenticated;
grant select, delete on public.sent_meals to authenticated;
-- The server sets the time, and only the reader's marks can change afterwards.
grant insert (sender_id, recipient_id, foods, note) on public.sent_meals to authenticated;
grant update (seen_at, reaction) on public.sent_meals to authenticated;

drop policy if exists "read sent meals" on public.sent_meals;
drop policy if exists "send a meal" on public.sent_meals;
drop policy if exists "react to a meal" on public.sent_meals;
drop policy if exists "remove a sent meal" on public.sent_meals;
create policy "read sent meals" on public.sent_meals for select to authenticated
  using (auth.uid() in (sender_id, recipient_id) and not public.is_blocked(sender_id, recipient_id));
create policy "send a meal" on public.sent_meals for insert to authenticated
  with check (sender_id = auth.uid() and public.is_real_user()
              and public.are_friends(sender_id, recipient_id) and not public.is_blocked(sender_id, recipient_id));
create policy "react to a meal" on public.sent_meals for update to authenticated
  using (recipient_id = auth.uid() and not public.is_blocked(sender_id, recipient_id))
  with check (recipient_id = auth.uid());
create policy "remove a sent meal" on public.sent_meals for delete to authenticated
  using (auth.uid() in (sender_id, recipient_id));

create or replace function public.sent_meals_limit() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform social_take('send_meal', 60);
  return new;
end;
$$;
drop trigger if exists sent_meals_limit on public.sent_meals;
create trigger sent_meals_limit before insert on public.sent_meals
  for each row execute function public.sent_meals_limit();
revoke execute on function public.sent_meals_limit() from public, anon, authenticated;
revoke execute on function public.shared_goals_limit() from public, anon, authenticated;
