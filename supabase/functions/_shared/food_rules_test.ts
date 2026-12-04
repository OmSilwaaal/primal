import { assert, assertEquals } from "jsr:@std/assert@1.0.13";
import { FOOD_LIMITS, foodBuckets, FoodSearchRequest, usdaSearchURL } from "./food_rules.ts";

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

Deno.test("the USDA URL carries the search but never a key", () => {
  const url = usdaSearchURL(FoodSearchRequest.parse({ ...ok, query: "Mac & cheese + 2%" }));
  assertEquals(url.origin + url.pathname, "https://api.nal.usda.gov/fdc/v1/foods/search");
  assertEquals(url.searchParams.get("query"), "Mac & cheese + 2%");
  assertEquals(url.searchParams.get("dataType"), "Foundation,SR Legacy");
  assertEquals(url.searchParams.get("pageSize"), "15");
  assert(!url.searchParams.has("api_key"));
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
