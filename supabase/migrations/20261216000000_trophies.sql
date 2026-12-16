-- Weekly trophies, so friends can see each other's (December 2026).
--
-- One row per person per finished week (Monday to Sunday): the week's eating-well score (0–100, the daily brief's
-- score) and how many days were logged. The tier is worked out here from the score, with the app's own steps
-- (bronze 40, silver 60, gold 75, diamond 90), so a row can't claim a trophy its score didn't earn.
--
-- Who sees them: you, and your accepted friends (not anyone who has blocked you or whom you've blocked).
-- Who writes them: only you, only from a real account, only for a Monday within the last year and not the future.
-- Needs 20261207000000_hardening.sql (is_real_user, is_blocked, are_friends answering only about the caller).

create table if not exists public.weekly_trophies (
  user_id uuid not null references auth.users (id) on delete cascade,
  week_start date not null,
  score smallint not null check (score between 0 and 100),
  logged_days smallint not null default 0 check (logged_days between 0 and 7),
  tier smallint generated always as (
    case when score >= 90 then 4 when score >= 75 then 3 when score >= 60 then 2 when score >= 40 then 1 else 0 end
  ) stored,
  updated_at timestamptz not null default now(),
  primary key (user_id, week_start),
  constraint week_starts_monday check (extract(isodow from week_start) = 1)
);

alter table public.weekly_trophies enable row level security;
revoke all on public.weekly_trophies from anon;

drop policy if exists "read trophies" on public.weekly_trophies;
drop policy if exists "write own trophies" on public.weekly_trophies;
drop policy if exists "update own trophies" on public.weekly_trophies;
drop policy if exists "delete own trophies" on public.weekly_trophies;

create policy "read trophies" on public.weekly_trophies for select to authenticated
  using (user_id = auth.uid()
         or (public.are_friends(auth.uid(), user_id) and not public.is_blocked(auth.uid(), user_id)));
create policy "write own trophies" on public.weekly_trophies for insert to authenticated
  with check (user_id = auth.uid() and public.is_real_user()
              and week_start <= current_date and week_start >= current_date - 371);
create policy "update own trophies" on public.weekly_trophies for update to authenticated
  using (user_id = auth.uid())
  with check (user_id = auth.uid() and public.is_real_user()
              and week_start <= current_date and week_start >= current_date - 371);
create policy "delete own trophies" on public.weekly_trophies for delete to authenticated
  using (user_id = auth.uid());

-- The tier is the server's: writes can set the score and days, never the tier itself (it's generated).
create index if not exists weekly_trophies_recent on public.weekly_trophies (user_id, week_start desc);
