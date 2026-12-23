// Runs every migration in an in-process Postgres (PGlite) with stand-ins for what Supabase provides (auth.uid(),
// auth.jwt(), the storage schema, the default grants), then tries each attack from the security review as the
// app's own roles would, with row-level security on.
// deno test --allow-read --allow-env --allow-net supabase/tests/hardening_sql_test.ts
import { assert, assertEquals, assertRejects } from "jsr:@std/assert@1.0.13";
import { PGlite } from "npm:@electric-sql/pglite@0.5.13";

const A = "00000000-0000-0000-0000-00000000000a"; // a real account
const B = "00000000-0000-0000-0000-00000000000b"; // a real account
const C = "00000000-0000-0000-0000-00000000000c"; // the victim
const G = "00000000-0000-0000-0000-00000000000f"; // a guest's anonymous account
const REF = "ggxpqswpambvbnliopfv";

async function db() {
  const pg = new PGlite();
  await pg.exec(`
    create role anon nologin; create role authenticated nologin;
    create schema auth;
    create table auth.users (id uuid primary key);
    insert into auth.users values ('${A}'), ('${B}'), ('${C}'), ('${G}');
    create function auth.uid() returns uuid language sql stable as
      $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
    create function auth.jwt() returns jsonb language sql stable as
      $$ select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb $$;
    create schema storage;
    create table storage.buckets (id text primary key, name text, public boolean,
                                  file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text);
    alter table storage.objects enable row level security;
    create function storage.foldername(name text) returns text[] language sql immutable as
      $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
    grant usage on schema public, auth, storage to anon, authenticated;
    grant all on storage.objects to anon, authenticated;
    alter default privileges in schema public grant all on tables to anon, authenticated;
    alter default privileges in schema public grant all on sequences to anon, authenticated;
    alter default privileges in schema public grant execute on functions to anon, authenticated;
  `);
  for (const name of ["20261016000000_social.sql", "20261106000000_ai_limits.sql", "20261207000000_hardening.sql",
                      "20261216000000_trophies.sql", "20261222000000_audit_fixes.sql", "20261223000000_sharing.sql"]) {
    await pg.exec(await Deno.readTextFile(new URL(`../migrations/${name}`, import.meta.url)));
  }
  // Profiles for the three real accounts, written as the service role would.
  await pg.exec(`
    insert into public_profiles (user_id, username, display_name) values
      ('${A}', 'alice', 'Alice'), ('${B}', 'bob', 'Bob'), ('${C}', 'carol', 'Carol');
    update public_profiles set is_private = true, meal_visibility = 'friends' where user_id = '${C}';
    insert into shared_meals (id, user_id, food_name, eaten_at) values (gen_random_uuid(), '${C}', 'Ribeye, raw', now());
  `);
  return pg;
}

/** Runs `sql` as the app would for `user` (anonymous when `guest`), or as a signed-out visitor when user is null. */
async function as<T>(pg: PGlite, user: string | null, sql: string, params: unknown[] = [], guest = false) {
  await pg.exec(`reset role`);
  await pg.query(`select set_config('request.jwt.claim.sub', $1, false),
                         set_config('request.jwt.claims', $2, false)`,
    [user ?? "", user ? JSON.stringify({ sub: user, is_anonymous: guest }) : ""]);
  await pg.exec(`set role ${user ? "authenticated" : "anon"}`);
  try {
    return (await pg.query<T>(sql, params)).rows;
  } finally {
    await pg.exec(`reset role`);
  }
}

const count = async (pg: PGlite, sql: string) => (await pg.query<{ n: number }>(sql)).rows[0].n;

// ── 1. The friendship hole ──────────────────────────────────────────────────────────────────────────────

Deno.test("accepting a request can't rewrite who sent it (the force-friend attack)", async () => {
  const pg = await db();
  // B gets a request from A, then tries to turn it into one from the victim C.
  await as(pg, A, `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [A, B]);
  await assertRejects(() =>
    as(pg, B, `update friendships set requester_id = $1, status = 'accepted' where addressee_id = $2`, [C, B]));
  assertEquals(await count(pg, `select count(*)::int as n from friendships where requester_id = '${C}'`), 0);
  // Plain accepting still works.
  await as(pg, B, `update friendships set status = 'accepted' where addressee_id = $1`, [B]);
  assertEquals(await count(pg, `select count(*)::int as n from friendships where status = 'accepted'`), 1);
});

Deno.test("so a stranger still can't see a private profile or its meals", async () => {
  const pg = await db();
  assertEquals((await as(pg, B, `select * from public_profiles where user_id = $1`, [C])).length, 0);
  assertEquals((await as(pg, B, `select * from shared_meals where user_id = $1`, [C])).length, 0);
});

Deno.test("are_friends only answers about the caller", async () => {
  const pg = await db();
  await pg.exec(`insert into friendships (requester_id, addressee_id, status) values ('${B}', '${C}', 'accepted')`);
  const [{ r }] = await as<{ r: boolean }>(pg, A, `select are_friends($1, $2) as r`, [B, C]);
  assertEquals(r, false);
  const [{ r: own }] = await as<{ r: boolean }>(pg, B, `select are_friends($1, $2) as r`, [B, C]);
  assertEquals(own, true);
});

// ── 2. Guests and signed-out visitors ───────────────────────────────────────────────────────────────────

Deno.test("a guest's anonymous account can't use the social features", async () => {
  const pg = await db();
  await assertRejects(() => as(pg, G,
    `insert into public_profiles (user_id, username) values ($1, 'guest123')`, [G], true));
  await assertRejects(() => as(pg, G,
    `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [G, A], true));
  await assertRejects(() => as(pg, G,
    `insert into storage.objects (bucket_id, name) values ('avatars', $1)`, [`${G}/avatar.jpg`], true));
  assertEquals(await as(pg, G, `select * from search_profiles('ali')`, [], true), []);
});

Deno.test("signed-out visitors can't read profiles or meals", async () => {
  const pg = await db();
  await pg.exec(`update public_profiles set meal_visibility = 'everyone' where user_id = '${A}';
                 insert into shared_meals (id, user_id, food_name, eaten_at) values (gen_random_uuid(), '${A}', 'Eggs', now())`);
  assertEquals((await as(pg, null, `select * from public_profiles`)).length, 0);
  assertEquals((await as(pg, null, `select * from shared_meals`)).length, 0);
  // Signed in, "everyone" still means every Vitalis user.
  assertEquals((await as(pg, B, `select * from shared_meals where user_id = $1`, [A])).length, 1);
});

// ── 3. Blocking and reporting ───────────────────────────────────────────────────────────────────────────

Deno.test("a block ends the friendship and hides each from the other", async () => {
  const pg = await db();
  await pg.exec(`insert into friendships (requester_id, addressee_id, status) values ('${A}', '${B}', 'accepted')`);
  await as(pg, A, `insert into blocks (blocker_id, blocked_id) values ($1, $2)`, [A, B]);
  assertEquals(await count(pg, `select count(*)::int as n from friendships`), 0);
  assertEquals((await as(pg, B, `select * from public_profiles where user_id = $1`, [A])).length, 0);
  assertEquals((await as(pg, A, `select * from public_profiles where user_id = $1`, [B])).length, 0);
  assertEquals(await as(pg, B, `select * from search_profiles('ali')`), []);
  await assertRejects(() => as(pg, B, `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [B, A]));
  // The blocked person can't see who blocked them.
  assertEquals((await as(pg, B, `select * from blocks`)).length, 0);
  // Unblocking brings them back.
  await as(pg, A, `delete from blocks where blocked_id = $1`, [B]);
  assertEquals((await as(pg, B, `select * from public_profiles where user_id = $1`, [A])).length, 1);
});

Deno.test("reports can be filed but not read back, and are rate limited", async () => {
  const pg = await db();
  await as(pg, A, `insert into reports (reporter_id, reported_id, reason) values ($1, $2, 'spam')`, [A, B]);
  assertEquals((await as(pg, A, `select * from reports`)).length, 0);
  await assertRejects(() => as(pg, A,
    `insert into reports (reporter_id, reported_id, reason) values ($1, $2, 'spam')`, [B, C]), Error, "",
    "can't file as someone else");
  for (let i = 0; i < 19; i++) {
    await as(pg, A, `insert into reports (reporter_id, reported_id, reason) values ($1, $2, 'spam')`, [A, B]);
  }
  await assertRejects(() => as(pg, A, `insert into reports (reporter_id, reported_id, reason) values ($1, $2, 'spam')`, [A, B]));
});

// ── 4. What may be written ──────────────────────────────────────────────────────────────────────────────

Deno.test("names: length, hidden characters, reserved usernames and the word filter", async () => {
  const pg = await db();
  const upd = (set: string, params: unknown[] = []) => as(pg, A, `update public_profiles set ${set} where user_id = '${A}'`, params);
  await assertRejects(() => upd(`display_name = $1`, ["x".repeat(41)]));
  await assertRejects(() => upd(`display_name = $1`, ["Ali‮ce"]));
  await assertRejects(() => upd(`display_name = $1`, ["Al​ice"]));
  await assertRejects(() => upd(`username = 'vitalis_support'`));
  await assertRejects(() => upd(`username = 'admin'`));
  await assertRejects(() => upd(`bio = 'what the fuck'`));
  await assertRejects(() => upd(`display_name = 'sh1t head'`));
  // Ordinary words that merely contain a filtered word still work (Scunthorpe, cocktail, "mod" at a word's start).
  await upd(`display_name = 'Scunthorpe Butcher', username = 'modern_mike', bio = 'Raw milk & suet. Cocktail sauce fan.'`);
  const [p] = await as<{ username: string }>(pg, A, `select username from public_profiles where user_id = $1`, [A]);
  assertEquals(p.username, "modern_mike");
});

Deno.test("avatars: only our own bucket, in the person's own folder", async () => {
  const pg = await db();
  const own = `https://${REF}.supabase.co/storage/v1/object/public/avatars/${A}/avatar.jpg?v=1765000000`;
  await as(pg, A, `update public_profiles set avatar_url = $1 where user_id = $2`, [own, A]);
  for (const bad of [
    "https://tracker.example.com/pixel.jpg",
    `https://${REF}.supabase.co/storage/v1/object/public/avatars/${B}/avatar.jpg`,
    `https://${REF}.supabase.co.evil.com/storage/v1/object/public/avatars/${A}/avatar.jpg`,
    `https://${REF}.supabase.co/storage/v1/object/public/avatars/${A}/avatar.jpg?v=1&next=https://x`,
  ]) {
    await assertRejects(() => as(pg, A, `update public_profiles set avatar_url = $1 where user_id = $2`, [bad, A]),
      Error, "", bad);
  }
  const [bucket] = (await pg.query<{ file_size_limit: number }>(`select file_size_limit from storage.buckets where id = 'avatars'`)).rows;
  assertEquals(Number(bucket.file_size_limit), 2097152);
});

Deno.test("shared meals: sane values, no hidden text, at most 200 a day", async () => {
  const pg = await db();
  const meal = (name: string, kcal = 100, at = "now()") => as(pg, A,
    `insert into shared_meals (id, user_id, food_name, calories, eaten_at) values (gen_random_uuid(), $1, $2, $3, ${at})`,
    [A, name, kcal]);
  await meal("Beef liver, raw");
  await assertRejects(() => meal("x".repeat(121)));
  await assertRejects(() => meal("Eggs​"));
  await meal("Eggs", 999999);   // any number is blanked, not stored
  assertEquals(await count(pg, `select count(*)::int as n from shared_meals where calories > 0`), 0);
  await assertRejects(() => meal("Eggs", 100, "now() + interval '30 days'"));
  for (let i = 0; i < 198; i++) await meal(`Meal ${i}`);
  await assertRejects(() => meal("one too many"));
  // Re-sending a meal that's already shared (the app's backfill) still works.
  await as(pg, A, `insert into shared_meals (id, user_id, food_name, eaten_at)
                   select id, user_id, food_name, eaten_at from shared_meals where user_id = $1 limit 1
                   on conflict (id) do update set food_name = excluded.food_name`, [A]);
});

Deno.test("friend requests and search are rate limited", async () => {
  const pg = await db();
  const extra = Array.from({ length: 31 }, (_, i) => `00000000-0000-0000-0001-${String(i).padStart(12, "0")}`);
  await pg.exec(`insert into auth.users values ${extra.map((id) => `('${id}')`).join(",")}`);
  for (const id of extra.slice(0, 30)) {
    await as(pg, A, `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [A, id]);
  }
  await assertRejects(() => as(pg, A, `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [A, extra[30]]));
  for (let i = 0; i < 10; i++) await as(pg, B, `select * from search_profiles('ali')`);
  await assertRejects(() => as(pg, B, `select * from search_profiles('ali')`));
  // Two letters isn't enough to search (stops scraping the whole list by prefix).
  await pg.exec(`delete from ai_usage`);
  assertEquals(await as(pg, B, `select * from search_profiles('al')`), []);
});

// ── 5. Refunds ──────────────────────────────────────────────────────────────────────────────────────────

Deno.test("a refunded subscription stops unlocking Pro; buying again works", async () => {
  const pg = await db();
  const claim = async (expires: string) => (await pg.query<{ ok: boolean }>(
    `select ai_claim_entitlement($1::uuid, 'otid-9', 'com.omsilwal.NutriCorePrimal.pro.annual', $2::timestamptz, 'Production') as ok`,
    [A, expires])).rows[0].ok;
  const yearOut = new Date(Date.now() + 365 * 86_400_000).toISOString();
  assertEquals(await claim(yearOut), true);
  await pg.query(`select ai_revoke_entitlement('otid-9', $1::timestamptz)`, [yearOut]);
  assertEquals(await claim(yearOut), false, "the refunded purchase's record no longer works");
  assertEquals(await claim(new Date(Date.now() + 400 * 86_400_000).toISOString()), true, "a new purchase does");
});

Deno.test("the app's roles can't call the internal functions or read reports", async () => {
  const pg = await db();
  const grants = await pg.query<{ fn: string }>(`
    select p.proname as fn from pg_proc p
    where p.proname in ('ai_take', 'ai_give_back', 'ai_used_today', 'ai_claim_entitlement', 'ai_prune',
                        'ai_revoke_entitlement', 'social_take')
      and (has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute'))`);
  assertEquals(grants.rows, []);
  const anonGrants = await pg.query<{ fn: string }>(`
    select p.proname as fn from pg_proc p
    where p.proname in ('are_friends', 'can_view_meals', 'is_blocked', 'search_profiles', 'profiles_basic')
      and has_function_privilege('anon', p.oid, 'execute')`);
  assertEquals(anonGrants.rows, []);
  const rls = await pg.query<{ relname: string }>(`
    select relname from pg_class where relname in ('blocks', 'reports') and not relrowsecurity`);
  assertEquals(rls.rows, []);
  assert((await as(pg, A, `select * from reports`)).length === 0);
});

// ── Weekly trophies ─────────────────────────────────────────────────────────────────────────────────────

/** The Monday `weeksAgo` weeks before this one, as the database sees today. */
const monday = async (pg: PGlite, weeksAgo: number) =>
  (await pg.query<{ d: string }>(
    `select to_char(date_trunc('week', current_date)::date - 7 * $1::int, 'YYYY-MM-DD') as d`, [weeksAgo])).rows[0].d;

const befriend = (pg: PGlite, a: string, b: string) =>
  pg.exec(`insert into friendships (requester_id, addressee_id, status) values ('${a}', '${b}', 'accepted')`);

Deno.test("trophies: you write your own, and the tier comes from the score", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  await as(pg, A, `insert into weekly_trophies (user_id, week_start, score, logged_days) values ($1, $2, 84, 7)`, [A, week]);
  const [row] = await as<{ tier: number }>(pg, A, `select tier from weekly_trophies where user_id = $1`, [A]);
  assertEquals(row.tier, 3); // gold
  // Upserting a better score moves the tier with it.
  await as(pg, A, `insert into weekly_trophies (user_id, week_start, score) values ($1, $2, 95)
                   on conflict (user_id, week_start) do update set score = excluded.score`, [A, week]);
  const [after] = await as<{ tier: number }>(pg, A, `select tier from weekly_trophies where user_id = $1`, [A]);
  assertEquals(after.tier, 4); // diamond
});

Deno.test("trophies: the tier can't be claimed directly", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  await assertRejects(() => as(pg, A,
    `insert into weekly_trophies (user_id, week_start, score, tier) values ($1, $2, 10, 4)`, [A, week]));
  await as(pg, A, `insert into weekly_trophies (user_id, week_start, score) values ($1, $2, 10)`, [A, week]);
  await assertRejects(() => as(pg, A, `update weekly_trophies set tier = 4 where user_id = $1`, [A]));
});

Deno.test("trophies: nobody writes anyone else's, and guests can't write at all", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  await assertRejects(() => as(pg, A,
    `insert into weekly_trophies (user_id, week_start, score) values ($1, $2, 99)`, [B, week]));
  await assertRejects(() => as(pg, G,
    `insert into weekly_trophies (user_id, week_start, score) values ($1, $2, 99)`, [G, week], true));
  await pg.exec(`insert into weekly_trophies (user_id, week_start, score) values ('${B}', '${week}', 50)`);
  await as(pg, A, `update weekly_trophies set score = 99 where user_id = $1`, [B]);
  await as(pg, A, `delete from weekly_trophies where user_id = $1`, [B]);
  assertEquals(await count(pg, `select score::int as n from weekly_trophies where user_id = '${B}'`), 50);
});

Deno.test("trophies: only Mondays, nothing in the future, nothing over a year old, scores 0 to 100", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  const tuesday = (await pg.query<{ d: string }>(`select to_char($1::date + 1, 'YYYY-MM-DD') as d`, [week])).rows[0].d;
  const ins = (w: string, score: number) =>
    as(pg, A, `insert into weekly_trophies (user_id, week_start, score) values ($1, $2, $3)`, [A, w, score]);
  await assertRejects(() => ins(tuesday, 50));
  const nextWeek = await monday(pg, -1), longAgo = await monday(pg, 60);
  await assertRejects(() => ins(nextWeek, 50));
  await assertRejects(() => ins(longAgo, 50));
  await assertRejects(() => ins(week, 101));
  await assertRejects(() => ins(week, -1));
  await ins(await monday(pg, 0), 70);                          // this week's Monday is fine
});

Deno.test("trophies: only their owner sees them, not even friends", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  await pg.exec(`insert into weekly_trophies (user_id, week_start, score) values ('${C}', '${week}', 80)`);
  assertEquals((await as(pg, B, `select * from weekly_trophies where user_id = $1`, [C])).length, 0);
  await befriend(pg, B, C);
  assertEquals((await as(pg, B, `select * from weekly_trophies where user_id = $1`, [C])).length, 0);
  assertEquals((await as(pg, C, `select * from weekly_trophies where user_id = $1`, [C])).length, 1);
  assertEquals((await as(pg, A, `select * from weekly_trophies where user_id = $1`, [C])).length, 0);
  await assertRejects(() => as(pg, null, `select * from weekly_trophies`));   // signed out: no access at all
  // C blocks B: the friendship ends and the trophies are hidden.
  await as(pg, C, `insert into blocks (blocker_id, blocked_id) values ($1, $2)`, [C, B]);
  assertEquals((await as(pg, B, `select * from weekly_trophies where user_id = $1`, [C])).length, 0);
});

Deno.test("trophies: a pending request isn't enough", async () => {
  const pg = await db();
  const week = await monday(pg, 1);
  await pg.exec(`insert into weekly_trophies (user_id, week_start, score) values ('${C}', '${week}', 80)`);
  await as(pg, B, `insert into friendships (requester_id, addressee_id) values ($1, $2)`, [B, C]);
  assertEquals((await as(pg, B, `select * from weekly_trophies where user_id = $1`, [C])).length, 0);
});


Deno.test("Pro moves to the buyer's new account, but can't be passed around", async () => {
  const pg = await db();
  await pg.exec(`alter table auth.users add column is_anonymous boolean not null default false;
                 update auth.users set is_anonymous = true where id = '${G}'`);
  const claim = async (user: string) => (await pg.query<{ ok: boolean }>(
    `select ai_claim_entitlement($1::uuid, 'otid-m', 'p', now() + interval '1 year', 'Production') as ok`, [user])).rows[0].ok;
  assertEquals(await claim(G), true, "bought as a guest");
  assertEquals(await claim(A), true, "signed up: Pro follows");
  assertEquals(await claim(B), false, "handing it on straight away is refused");
  assertEquals(await claim(G), false, "nor back to a guest");
  assertEquals(await claim(A), true, "the owner is unaffected");
  await pg.exec(`update ai_entitlements set moved_at = now() - interval '8 days'`);
  assertEquals(await claim(B), true, "a later account change works");
});

Deno.test("the word filter lets foods and animals through, not slurs; avalon is reserved", async () => {
  const pg = await db();
  const clean = async (t: string) => (await pg.query<{ ok: boolean }>(`select is_clean($1) as ok`, [t])).rows[0].ok;
  for (const ok of ["Beef aspic", "Raccoon", "Tycoon", "Rapeseed oil", "Grapes", "Shiitake", "Cockles"]) assertEquals(await clean(ok), true, ok);
  for (const bad of ["spic", "a coon", "raped", "sh1t"]) assertEquals(await clean(bad), false, bad);
  await assertRejects(() => pg.exec(`update public_profiles set username = 'avalon_help' where user_id = '${A}'`));
});

Deno.test("shared meals carry no numbers, whatever the app sends", async () => {
  const pg = await db();
  await as(pg, A, `insert into shared_meals (id, user_id, food_name, calories, protein, serving_size, source, eaten_at)
                   values (gen_random_uuid(), $1, 'Eggs', 300, 20, 150, 'USDA', now())`, [A]);
  await as(pg, A, `update shared_meals set calories = 500 where user_id = $1`, [A]);
  const [m] = await as<{ calories: number; protein: number; serving_size: number; source: string; food_name: string }>(
    pg, A, `select * from shared_meals where user_id = $1`, [A]);
  assertEquals([m.calories, m.protein, m.serving_size, m.source, m.food_name], [0, 0, 0, "", "Eggs"]);
});

Deno.test("goals: friends see them only once the owner shares them", async () => {
  const pg = await db();
  const add = (who: string, owner: string, title = "Morning sun") => as(pg, who,
    `insert into shared_goals (user_id, goal_id, day, title, icon) values ($1, gen_random_uuid(), current_date, $2, 'sunrise')`, [owner, title]);
  await add(C, C);
  await assertRejects(() => add(B, C));                      // not as someone else
  await assertRejects(() => add(C, C, "sh1t"));              // word filter
  await assertRejects(() => as(pg, C, `insert into shared_goals (user_id, goal_id, day, title) values ($1, gen_random_uuid(), current_date - 60, 'Old')`, [C]));
  const seen = async (who: string) => (await as(pg, who, `select * from shared_goals where user_id = $1`, [C])).length;
  await befriend(pg, B, C);
  assertEquals(await seen(B), 0, "off by default");
  await as(pg, C, `update public_profiles set goal_visibility = 'friends' where user_id = $1`, [C]);
  assertEquals(await seen(B), 1);
  assertEquals(await seen(A), 0, "not a friend");
  await assertRejects(() => as(pg, null, `select * from shared_goals`));
  await as(pg, C, `insert into blocks (blocker_id, blocked_id) values ($1, $2)`, [C, B]);
  assertEquals(await seen(B), 0);
});

Deno.test("sending a meal: friends only, and only the reader can react", async () => {
  const pg = await db();
  const send = (from: string, to: string, foods = "Eggs, toast", as_ = from) => as(pg, as_,
    `insert into sent_meals (sender_id, recipient_id, foods, note) values ($1, $2, $3, 'So good')`, [from, to, foods]);
  await assertRejects(() => send(A, B));                     // strangers
  await befriend(pg, A, B);
  await send(A, B);
  await assertRejects(() => send(A, B, "Eggs", B));          // pretending to be someone else
  await assertRejects(() => send(A, B, ""));
  await assertRejects(() => send(A, B, "sh1t"));
  const all = async (who: string) => (await as(pg, who, `select * from sent_meals`)).length;
  assertEquals([await all(A), await all(B), await all(C)], [1, 1, 0]);
  await as(pg, B, `update sent_meals set reaction = 'love', seen_at = now()`);
  await as(pg, A, `update sent_meals set reaction = 'nice'`);                    // the sender's touches nothing
  const [m] = await as<{ reaction: string }>(pg, A, `select reaction from sent_meals`);
  assertEquals(m.reaction, "love");
  await assertRejects(() => as(pg, B, `update sent_meals set foods = 'Something else'`));
  await assertRejects(() => as(pg, B, `update sent_meals set reaction = 'rude'`));
  await as(pg, C, `delete from sent_meals`);
  assertEquals(await all(A), 1);
  // A block hides it from both.
  await as(pg, B, `insert into blocks (blocker_id, blocked_id) values ($1, $2)`, [B, A]);
  assertEquals([await all(A), await all(B)], [0, 0]);
});

Deno.test("sending meals is rate limited", async () => {
  const pg = await db();
  await befriend(pg, A, B);
  const one = () => as(pg, A, `insert into sent_meals (sender_id, recipient_id, foods) values ($1, $2, 'Eggs')`, [A, B]);
  for (let i = 0; i < 60; i++) await one();
  await assertRejects(one);
});
