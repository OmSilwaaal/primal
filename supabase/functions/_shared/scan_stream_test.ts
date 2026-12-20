import { assertEquals } from "jsr:@std/assert@1";
import { ScanStreamParser } from "./scan_stream.ts";
import { ScanItem } from "./ai_rules.ts";

const item = (name: string, grams: number) => ({
  name, dish: 'Bowl {with} "quotes" and [brackets]', usdaQuery: "Rice, white, cooked", grams, count: 0, unit: "",
  unitPlural: "", raw: false, kcal: 200, protein: 4, carbs: 44, fat: 0.5, confidence: "high", inferred: false,
});
const reply = {
  mealName: "Rice bowl [big] \\ test",
  photoKind: "meal",
  items: [item("White rice", 180), item("Chicken } breast ]", 120), item("Oil\nmaybe", 7)],
};
const expected = reply.items.map((raw) => ({ raw, dish: undefined }));
const text = JSON.stringify(reply, null, 1);

function run(chunks: string[]) {
  const p = new ScanStreamParser();
  const meals: unknown[] = [];
  const items: Array<{ raw: unknown; dish?: string }> = [];
  const afterChunk: number[] = [];
  for (const c of chunks) {
    const out = p.push(c);
    if (out.meal) meals.push(out.meal);
    items.push(...out.items);
    afterChunk.push(items.length);
  }
  return { meals, items, afterChunk };
}

Deno.test("whole reply in one piece: meal once, every item, in order", () => {
  const { meals, items } = run([text]);
  assertEquals(meals, [{ mealName: reply.mealName, photoKind: "meal", items: [] }]);
  assertEquals(items, expected);
  for (const i of items) assertEquals(ScanItem.safeParse(i.raw).success, true);
});

Deno.test("foods grouped under dishes stream too, with their dish's name", () => {
  const grouped = { mealName: "x", photoKind: "meal", dishes: [{ dish: "Bowl", items: [{ a: 1 }, { b: 2 }] }, { dish: "", items: [{ c: 3 }] }] };
  const { meals, items } = run([JSON.stringify(grouped)]);
  assertEquals(meals, [{ mealName: "x", photoKind: "meal", dishes: [] }]);
  assertEquals(items, [{ raw: { a: 1 }, dish: "Bowl" }, { raw: { b: 2 }, dish: "Bowl" }, { raw: { c: 3 }, dish: "" }]);
});

Deno.test("one character at a time gives the same, each item as soon as it closes", () => {
  const { meals, items, afterChunk } = run([...text]);
  assertEquals(meals.length, 1);
  assertEquals(items, expected);
  // The first item is out before the second one starts.
  const firstEnd = text.indexOf("}", text.indexOf('"inferred"')) + 1;
  assertEquals(afterChunk[firstEnd - 1], 1);
  assertEquals(afterChunk[firstEnd - 2], 0);
});

Deno.test("random chunk sizes", () => {
  for (let seed = 1; seed < 40; seed++) {
    const chunks: string[] = [];
    let i = 0, x = seed;
    while (i < text.length) {
      x = (x * 1103515245 + 12345) % 2147483648;
      const n = 1 + (x % 23);
      chunks.push(text.slice(i, i + n));
      i += n;
    }
    assertEquals(run(chunks).items, expected);
  }
});

Deno.test("compact JSON and an empty list", () => {
  assertEquals(run([JSON.stringify(reply)]).items, expected);
  const empty = run([JSON.stringify({ mealName: "", photoKind: "no_food", items: [] })]);
  assertEquals(empty.items, []);
  assertEquals(empty.meals, [{ mealName: "", photoKind: "no_food", items: [] }]);
});

Deno.test("a cut-off reply gives only the finished items", () => {
  const cut = text.slice(0, text.indexOf("Chicken") + 20);
  assertEquals(run([cut]).items, [expected[0]]);
});
