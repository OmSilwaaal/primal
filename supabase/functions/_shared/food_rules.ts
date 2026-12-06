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

/** A food's household measures ("1 medium banana = 118 g"), by its FoodData Central id. */
export const PortionsRequest = z.object({
  fdcId: z.number().int().positive().max(99_999_999),
}).strict();
export type PortionsRequest = z.infer<typeof PortionsRequest>;

/** One household unit of a food: "medium" / "medium" / 118, "cup, sliced" / "cups, sliced" / 150. */
export type Portion = { name: string; plural: string; grams: number };

/** Weights the app already offers (g, oz), and labels that aren't a unit anyone measures with. */
const SKIP_PORTION = /\b(nlea|racc|quantity not specified|serving|servings|oz|ounce|ounces|lb|lbs|pound|pounds|g|gram|grams|kg|guideline amount)\b/i;
const SAME_PLURAL = new Set(["small", "medium", "large", "extra large", "extra small", "jumbo", "whole", "mini", "tbsp", "tsp"]);

/** English plural of a unit's head word: cup → cups, patty → patties, dash → dashes, leaf → leaves. */
export function pluralize(name: string): string {
  if (SAME_PLURAL.has(name)) return name;
  const [head, ...rest] = name.split(",");
  const words = head.split(" ");
  const last = words[words.length - 1];
  const lower = last.toLowerCase();
  let plural: string;
  if (SAME_PLURAL.has(lower) || lower.endsWith("s") && !lower.endsWith("ss")) plural = last;
  else if (/[^aeiou]y$/i.test(last)) plural = last.slice(0, -1) + "ies";
  else if (/(s|x|z|ch|sh)$/i.test(last)) plural = last + "es";
  else if (/(?:lea|loa|hal)f$/i.test(last)) plural = last.slice(0, -1) + "ves";
  else plural = last + "s";
  words[words.length - 1] = plural;
  return [words.join(" "), ...rest].join(",");
}

type RawPortion = {
  amount?: number; gramWeight?: number; modifier?: string; portionDescription?: string;
  measureUnit?: { name?: string };
};

/**
 * USDA's foodPortions as clean units, one gram weight per single unit. SR Legacy writes "1 × medium (7" to 7-7/8"
 * long)" with the unit "undetermined"; Foundation and FNDDS write "1 banana" or "1 cup, mashed" in the description.
 */
export function portionsFrom(food: { foodPortions?: RawPortion[] }): Portion[] {
  const out = new Map<string, Portion>();
  for (const p of food.foodPortions ?? []) {
    const amount = p.amount && p.amount > 0 ? p.amount : 1;
    if (!p.gramWeight || p.gramWeight <= 0) continue;
    const unit = p.measureUnit?.name && p.measureUnit.name !== "undetermined" ? p.measureUnit.name : "";
    let label = [unit, p.modifier ?? ""].filter(Boolean).join(", ") || (p.portionDescription ?? "");
    label = label
      .replace(/\([^)]*\)/g, "")            // "medium (7" to 7-7/8" long)" → "medium"
      .replace(/^\s*[\d./]+\s*/, "")         // "1 banana" → "banana"
      .replace(/\s+/g, " ").replace(/\s+,/g, ",").trim().replace(/[,;]$/, "").toLowerCase();
    if (!label || label.length > 40 || SKIP_PORTION.test(label)) continue;
    const grams = Math.round((p.gramWeight / amount) * 10) / 10;
    if (grams <= 0 || grams > 3000 || out.has(label)) continue;
    out.set(label, { name: label, plural: pluralize(label), grams });
  }
  return [...out.values()].sort((a, b) => a.grams - b.grams).slice(0, 8);
}

export const USDA_SEARCH_URL = "https://api.nal.usda.gov/fdc/v1/foods/search";

/** The USDA search, sent as a JSON POST: USDA's GET search intermittently answers identical requests with an nginx
 *  400 (about half of them in Dec 2026), the POST form doesn't. The key goes in a header, never the body or URL. */
export function usdaSearchBody(req: FoodSearchRequest): string {
  return JSON.stringify({ query: req.query, dataType: req.dataTypes, pageSize: req.pageSize });
}
