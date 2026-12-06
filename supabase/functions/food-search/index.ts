// POST { query, dataTypes, pageSize } -> USDA FoodData Central's search response ({ foods: [...] , ... })
// POST { fdcId }                       -> { portions: [{ name, plural, grams }] } (household units: "medium", 118)
// Errors: { error: code, message } with 400 invalid | 401 unauthorized | 413 too_large | 429 slow_down / quota |
//         503 busy | 502 error
//
// The only place the USDA API key exists. Checks, cheapest first: size -> method -> signed-in user (guests get an
// anonymous account) -> schema -> rate limits (one transaction) -> USDA, with the key in a header, never the URL.

import { admin, ipHash, requireUser } from "../_shared/supabase.ts";
import {
  FoodSearchRequest, foodBuckets, MAX_FOOD_BODY_BYTES, PortionsRequest, portionsFrom, USDA_SEARCH_URL, usdaSearchBody,
} from "../_shared/food_rules.ts";

// A native app calls this, not a browser: no CORS headers.
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (status: number, error: string, message: string) => json({ error, message }, status);

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail(405, "invalid", "POST only.");
  const key = Deno.env.get("USDA_API_KEY");
  if (!key) return fail(503, "busy", "Food search isn't set up yet.");

  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > MAX_FOOD_BODY_BYTES) return fail(413, "too_large", "That search is too long.");
  const raw = await req.text();
  if (raw.length > MAX_FOOD_BODY_BYTES) return fail(413, "too_large", "That search is too long.");

  const user = await requireUser(req);
  if (!user) return fail(401, "unauthorized", "Sign in to search foods.");

  let body: FoodSearchRequest | PortionsRequest;
  try {
    const input = JSON.parse(raw);
    const search = FoodSearchRequest.safeParse(input);
    const portions = PortionsRequest.safeParse(input);
    if (search.success) body = search.data;
    else if (portions.success) body = portions.data;
    else return fail(400, "invalid", "That search isn't valid.");
  } catch {
    return fail(400, "invalid", "That search isn't valid.");
  }

  const bs = foodBuckets(user.id, await ipHash(req), new Date());
  const take = { p_buckets: bs.map((b) => b.bucket), p_windows: bs.map((b) => b.window.toISOString()) };
  const { data: full, error: takeError } = await admin.rpc("ai_take", { ...take, p_limits: bs.map((b) => b.limit) });
  if (takeError) return fail(503, "busy", "Try again in a moment.");
  if (full !== 0) {
    const hit = bs[(full as number) - 1];
    if (hit.reason === "busy") return fail(503, "busy", "Food search is busy right now. Try again shortly.");
    if (hit.reason === "slow_down") return fail(429, "slow_down", "Slow down a little and try again in a minute.");
    return fail(429, "quota", "You've reached today's search limit. It resets at midnight UTC.");
  }

  try {
    const ask = () => "fdcId" in body
      ? fetch(`https://api.nal.usda.gov/fdc/v1/food/${body.fdcId}`, {
        headers: { "X-Api-Key": key, "Accept": "application/json" },
        signal: AbortSignal.timeout(8_000),
      })
      : fetch(USDA_SEARCH_URL, {
        method: "POST",
        headers: { "X-Api-Key": key, "Accept": "application/json", "Content-Type": "application/json" },
        body: usdaSearchBody(body),
        signal: AbortSignal.timeout(8_000),
      });
    // One retry for USDA's own hiccups (its servers sometimes answer a valid request with 400 or 5xx).
    let usda = await ask().catch(() => null);
    if (!usda || usda.status === 400 || usda.status >= 500) {
      await usda?.body?.cancel();
      usda = await ask();
    }
    if (!usda.ok) {
      // USDA's own failures shouldn't use up anyone's allowance.
      await admin.rpc("ai_give_back", take);
      return usda.status === 429
        ? fail(503, "busy", "Food search is busy right now. Try again shortly.")
        : fail(502, "error", "Food search didn't respond. Try again.");
    }
    if ("fdcId" in body) return json({ portions: portionsFrom(await usda.json()) });
    return new Response(usda.body, { status: 200, headers: { "Content-Type": "application/json" } });
  } catch {
    await admin.rpc("ai_give_back", take);
    return fail(502, "error", "Food search didn't respond. Try again.");
  }
});
