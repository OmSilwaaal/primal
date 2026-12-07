# Security fixes: how to deploy

Built and tested December 2026, **not deployed yet**. Everything here changes the live project, so do it when you
mean to. Run from the `NutriCore` folder, with the Supabase CLI linked to the project (`supabase link`).

## Before you start

Run the tests; all should pass:

```sh
deno test --allow-read --allow-env --allow-net supabase/tests/ supabase/functions/
```

## 1. Rotate the USDA key (do this first; it's public in git history)

1. Get a new key at https://api.data.gov/signup/.
2. `supabase secrets set USDA_API_KEY=<new key>` (type it in; don't paste it into a file).
3. Search food in the app to confirm it works.

## 2. Database rules

```sh
supabase db push
```

This applies `migrations/20261207000000_hardening.sql`:

- Friendships: whoever accepts can no longer rewrite who sent the request (the force-friend hole).
- Guest (anonymous) accounts can't create profiles, send requests, share meals, upload avatars, block or report.
- Reading profiles and meals needs a sign-in.
- Blocking and reporting. Reports land in the `reports` table; review them in the dashboard (Table Editor ›
  reports, `status = 'open'`).
- Limits on names, bios, food names and avatar addresses, plus a basic word filter and rate limits.
- The avatars bucket accepts images up to 2 MB only.
- Refunded subscriptions stop unlocking Pro (with step 4).

New text rules are added as `NOT VALID`: they apply to new or edited rows and don't fail on anything already stored.

## 3. Server functions

```sh
supabase functions deploy ai
supabase functions deploy app-store-notifications --no-verify-jwt
```

- `ai`: removes web addresses, emails and @handles from AI food names. Guests now get **2** photo scans a day
  (`AI_SCAN_GUEST_PER_DAY`).
- `ai` also accepts the Ask chat's earlier messages, so follow-ups ("and yesterday?") make sense. Once it's
  deployed, set `VitalisAI.sendsConversation = true` in the app (the live version refuses the extra field, so it
  stays off until then; each question is answered on its own meanwhile).
- **Demo note:** if you're demoing as a guest, set `supabase secrets set AI_SCAN_GUEST_PER_DAY=1000` the same way the
  free limit was raised, and put both back (`4` free, `2` guest) before release.

## 4. App Store refund notifications

App Store Connect › your app › App Information › App Store Server Notifications:

- Production Server URL: `https://ggxpqswpambvbnliopfv.supabase.co/functions/v1/app-store-notifications`
- Sandbox Server URL: the same
- Version: **Version 2**

Then use **Request a Test Notification**; the function logs should show it arriving (a test ping is acknowledged and
ignored). Also set `APPLE_APP_ID` (the numeric Apple ID on that same page) with `supabase secrets set` if it isn't
set, so Production records verify.

## 5. App

Ship the app update. Report and Block are on every profile's "…" menu. The friends features are still switched
off (`SocialService.isEnabled = false`); with steps 2–3 live it's safe to turn them on.

## Still to do (needs you)

- **App Attest**: Apple confirms requests come from the real app on a real iPhone, which stops scripted abuse of
  AI and search. Needs the App Attest capability turned on for the app id in the Apple Developer account first.
- Dashboard › Authentication: minimum password length 8+, leaked-password protection, email confirmation on.
- Anthropic console: a monthly spend limit and alerts.
- GitHub: secret scanning and push protection on (Settings › Code security).
