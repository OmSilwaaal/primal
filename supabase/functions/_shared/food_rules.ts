// What the `food-search` endpoint accepts and how often. Pure functions only, unit-tested in food_rules_test.ts.

import { z } from "npm:zod@4.6.5";

const int = (name: string, fallback: number): number => {
  const raw = Deno.env.get(name);
  const n = raw === undefined ? NaN : Number(raw);
  return Number.isInteger(n) && n >= 0 ? n : fallback;
};

/** The USDA FoodData Central data types the app searches. Anything else is refused. */
export const DATA_TYPES = ["Foundation", "SR Legacy", "Survey (FNDDS)", "Branded"] as const;

export const FoodSearchRequest = z.object({
  query: z.string().trim().min(1).max(200),
  dataTypes: z.array(z.enum(DATA_TYPES)).min(1).max(DATA_TYPES.length),
  pageSize: z.number().int().min(1).max(50),
}).strict();
export type FoodSearchRequest = z.infer<typeof FoodSearchRequest>;

export const MAX_FOOD_BODY_BYTES = 2_000;

export const FOOD_LIMITS = {
  /** Per account per minute. One photo scan can search up to 24 times (two per food), typing a few more. */
  perMinute: int("FOOD_PER_MINUTE", 90),
  /** From one network address a day. */
  perIpPerDay: int("FOOD_PER_IP_PER_DAY", 3000),
  /** Everyone, per hour. USDA allows 1,000 requests an hour per key; stay under it so the key is never blocked. */
  globalPerHour: int("FOOD_GLOBAL_PER_HOUR", 950),
} as const;

/** The counters one search draws from, in a fixed order (the database locks them in this order). */
export function foodBuckets(userId: string, ipHash: string, now: Date) {
  const hour = new Date(Math.floor(now.getTime() / 3_600_000) * 3_600_000);
  const day = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const minute = new Date(Math.floor(now.getTime() / 60_000) * 60_000);
  return [
    { bucket: "food:global", window: hour, limit: FOOD_LIMITS.globalPerHour, reason: "busy" as const },
    { bucket: `food:ip:${ipHash}`, window: day, limit: FOOD_LIMITS.perIpPerDay, reason: "quota" as const },
    { bucket: `food:minute:${userId}`, window: minute, limit: FOOD_LIMITS.perMinute, reason: "slow_down" as const },
  ];
}

/** The USDA search URL. The key is sent as a header by the caller, never in the URL. */
export function usdaSearchURL(req: FoodSearchRequest): URL {
  const url = new URL("https://api.nal.usda.gov/fdc/v1/foods/search");
  url.searchParams.set("query", req.query);
  url.searchParams.set("dataType", req.dataTypes.join(","));
  url.searchParams.set("pageSize", String(req.pageSize));
  return url;
}
