import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import {
  FOOD_LIMITS, foodBuckets, FoodSearchRequest, pluralize, PortionsRequest, portionsFrom, usdaSearchBody,
} from "./food_rules.ts";

Deno.test("portions: SR Legacy banana sizes become clean units, weights and serving labels dropped", () => {
  const banana = { foodPortions: [
    { amount: 1, gramWeight: 126, modifier: "NLEA serving", measureUnit: { name: "undetermined" } },
    { amount: 1, gramWeight: 136, modifier: 'large (8" to 8-7/8" long)', measureUnit: { name: "undetermined" } },
    { amount: 1, gramWeight: 150, modifier: "cup, sliced", measureUnit: { name: "undetermined" } },
    { amount: 1, gramWeight: 118, modifier: 'medium (7" to 7-7/8" long)', measureUnit: { name: "undetermined" } },
    { amount: 4, gramWeight: 113, modifier: "oz", measureUnit: { name: "undetermined" } },
  ] };
  assertEquals(portionsFrom(banana), [
    { name: "medium", plural: "medium", grams: 118 },
    { name: "large", plural: "large", grams: 136 },
    { name: "cup, sliced", plural: "cups, sliced", grams: 150 },
  ]);
});

Deno.test("portions: several units in one record are divided down to one", () => {
  const oysters = { foodPortions: [{ amount: 6, gramWeight: 84, modifier: "medium" }] };
  assertEquals(portionsFrom(oysters), [{ name: "medium", plural: "medium", grams: 14 }]);
});

Deno.test("portions: FNDDS descriptions lose their leading count", () => {
  const banana = { foodPortions: [
    { gramWeight: 126, portionDescription: "1 banana" },
    { gramWeight: 6, portionDescription: "1 slice" },
    { gramWeight: 126, portionDescription: "Quantity not specified" },
  ] };
  assertEquals(portionsFrom(banana), [
    { name: "slice", plural: "slices", grams: 6 },
    { name: "banana", plural: "bananas", grams: 126 },
  ]);
});

Deno.test("plurals", () => {
  assertEquals(pluralize("patty"), "patties");
  assertEquals(pluralize("dash"), "dashes");
  assertEquals(pluralize("leaf"), "leaves");
  assertEquals(pluralize("egg yolk"), "egg yolks");
  assertEquals(pluralize("medium"), "medium");
  assertEquals(pluralize("tbsp"), "tbsp");
});

Deno.test("a portions request takes only a positive food id", () => {
  assert(PortionsRequest.safeParse({ fdcId: 173944 }).success);
  assert(!PortionsRequest.safeParse({ fdcId: -1 }).success);
  assert(!PortionsRequest.safeParse({ fdcId: 1, query: "x" }).success);
});

const ok = { query: "Beef, liver, raw", dataTypes: ["Foundation", "SR Legacy"], pageSize: 15 };

Deno.test("a normal search is accepted", () => {
  assert(FoodSearchRequest.safeParse(ok).success);
});

Deno.test("empty or overlong queries are refused", () => {
  assert(!FoodSearchRequest.safeParse({ ...ok, query: "   " }).success);
  assert(!FoodSearchRequest.safeParse({ ...ok, query: "x".repeat(201) }).success);
});

Deno.test("only the app's data types and page sizes are allowed", () => {
  assert(!FoodSearchRequest.safeParse({ ...ok, dataTypes: ["Experimental"] }).success);
  assert(!FoodSearchRequest.safeParse({ ...ok, dataTypes: [] }).success);
  assert(!FoodSearchRequest.safeParse({ ...ok, pageSize: 0 }).success);
  assert(!FoodSearchRequest.safeParse({ ...ok, pageSize: 200 }).success);
  assert(FoodSearchRequest.safeParse({ ...ok, dataTypes: ["Survey (FNDDS)"] }).success);
});

Deno.test("extra fields (such as an api_key) are refused", () => {
  assert(!FoodSearchRequest.safeParse({ ...ok, api_key: "x" }).success);
});

Deno.test("the USDA search body carries the search but never a key", () => {
  const body = JSON.parse(usdaSearchBody(FoodSearchRequest.parse({ ...ok, query: "Mac & cheese + 2%" })));
  assertEquals(body, { query: "Mac & cheese + 2%", dataType: ["Foundation", "SR Legacy"], pageSize: 15 });
  assert(!("api_key" in body));
});

Deno.test("buckets: global per hour first, then IP per day, then the user's minute", () => {
  const now = new Date("2026-12-04T17:42:31.500Z");
  const [global, ip, minute] = foodBuckets("u1", "abc", now);
  assertEquals(global.bucket, "food:global");
  assertEquals(global.window.toISOString(), "2026-12-04T17:00:00.000Z");
  assertEquals(global.limit, FOOD_LIMITS.globalPerHour);
  assertEquals(ip.bucket, "food:ip:abc");
  assertEquals(ip.window.toISOString(), "2026-12-04T00:00:00.000Z");
  assertEquals(minute.bucket, "food:minute:u1");
  assertEquals(minute.window.toISOString(), "2026-12-04T17:42:00.000Z");
  assert(FOOD_LIMITS.globalPerHour < 1000, "must stay under USDA's 1,000 an hour per key");
});
