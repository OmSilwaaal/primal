// POST { action: "scan", image, depth?, entitlement? }            -> { items, mealName, photoKind, remaining, plan }
// POST { action: "scan", ..., stream: true }                       -> NDJSON, one object per line, as the model writes:
//        { meal: { mealName, photoKind } }, then { item } per food, then { done: <the reply above> } or
//        { error, message } (errors found before the model runs still come back as ordinary JSON with a status)
// POST { action: "ask", question, log, entitlement? }       -> { answer, remaining }
// Errors: { error: code, message } with 400 invalid | 401 unauthorized | 403 pro_required |
//         413 too_large | 422 off_topic / crisis / no_food | 429 quota / slow_down | 503 busy | 502 error
//
// The only place the Claude API key exists. Order of checks, cheapest first, so an abusive request costs nothing:
//   size -> method -> signed-in user -> schema -> content rules -> plan (verified with Apple) -> every rate limit
//   (one transaction) -> Claude, with a capped answer in a fixed shape -> cleaned reply.

import Anthropic from "npm:@anthropic-ai/sdk@1.3.0";
import { zodOutputFormat } from "npm:@anthropic-ai/sdk@1.3.0/helpers/zod";
import { betaZodOutputFormat } from "npm:@anthropic-ai/sdk@1.3.0/helpers/beta/zod";
import { admin, ipHash, requireUser } from "../_shared/supabase.ts";
import { verifyPro } from "../_shared/apple_entitlement.ts";
import {
  AIRequest, ASK_SYSTEM, AskReply, buckets, checkQuestion, cleanAnswer, cleanHistory, cleanLog, cleanMeal, cleanScan,
  dailyLimit, decodeJpeg, decodePng, depthNote, plateNote, type Kind, MAX_BODY_BYTES, MAX_SCAN_ITEMS, MODEL, type Plan, REFUSALS, SCAN_EFFORT,
  SCAN_MODEL, SCAN_SYSTEM, ScanItem, ScanReply,
} from "../_shared/ai_rules.ts";
import { ScanStreamParser } from "../_shared/scan_stream.ts";

// Photo scans think before answering (a mixed bowl is a dozen estimates), so they get longer than Ask.
const claude = new Anthropic({ apiKey: Deno.env.get("ANTHROPIC_API_KEY"), maxRetries: 1, timeout: 60_000 });

/** Models that can hand a declined request to another model inside the same call (Claude Haiku can't). */
const canFallBack = (model: string) => /^claude-(opus|sonnet|fable)-/.test(model);

// A native app calls this, not a browser: no CORS headers, so no website can call it with someone's session.
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const fail = (status: number, error: string, message: string, extra: Record<string, unknown> = {}) =>
  json({ error, message, ...extra }, status);

async function log(userId: string, kind: Kind, plan: Plan, outcome: string, usage?: Anthropic.Usage) {
  await admin.from("ai_log").insert({
    user_id: userId, kind, plan, outcome,
    input_tokens: usage?.input_tokens ?? 0, output_tokens: usage?.output_tokens ?? 0,
    cache_read_tokens: usage?.cache_read_input_tokens ?? 0, cache_write_tokens: usage?.cache_creation_input_tokens ?? 0,
  });
  if (Math.random() < 0.01) await admin.rpc("ai_prune");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail(405, "invalid", "POST only.");
  if (!Deno.env.get("ANTHROPIC_API_KEY")) return fail(503, "busy", "AI isn't set up yet.");

  // Size before reading: a huge body is refused without being buffered.
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > MAX_BODY_BYTES) return fail(413, "too_large", "That photo is too large.");
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) return fail(413, "too_large", "That photo is too large.");

  const user = await requireUser(req);
  if (!user) return fail(401, "unauthorized", "Sign in to use this.");

  let body: AIRequest;
  try {
    const parsed = AIRequest.safeParse(JSON.parse(raw));
    if (!parsed.success) return fail(400, "invalid", "That request isn't valid.");
    body = parsed.data;
  } catch {
    return fail(400, "invalid", "That request isn't valid.");
  }
  const kind: Kind = body.action;

  // Content rules before anything is counted or sent.
  let image: Uint8Array | null = null;
  let question = "";
  if (body.action === "scan") {
    image = decodeJpeg(body.image);
    if (!image) return fail(400, "invalid", "That photo couldn't be read.");
    // A bad height map isn't worth failing the scan over: the photo alone still works.
    if (body.depth && !decodePng(body.depth.heightMap)) body.depth = undefined;
  } else {
    const check = checkQuestion(body.question);
    if (!check.ok) return fail(check.code === "invalid" ? 400 : 422, check.code, REFUSALS[check.code]);
    question = check.question;
  }

  // Plan: only Apple's signed record counts, and one subscription belongs to one account.
  let plan: Plan = "free";
  const pro = await verifyPro(body.entitlement, body.renewal);
  if (pro) {
    const { data: claimed } = await admin.rpc("ai_claim_entitlement", {
      p_user: user.id, p_original: pro.originalTransactionId, p_product: pro.productId,
      p_expires: pro.expiresAt.toISOString(), p_environment: pro.environment,
    });
    if (claimed === true) plan = "pro";
  }
  // Guests have an anonymous account: free to make, so they get the smallest allowance.
  const guest = Boolean(user.is_anonymous);
  if (dailyLimit(kind, plan, guest) === 0) {
    await log(user.id, kind, plan, "pro_required");
    return fail(403, "pro_required", "Ask is part of Avalon Pro.");
  }

  // Every limit at once, atomically.
  const now = new Date();
  const bs = buckets(user.id, await ipHash(req), kind, plan, now, guest);
  const take = { p_buckets: bs.map((b) => b.bucket), p_windows: bs.map((b) => b.window.toISOString()) };
  const { data: full, error: takeError } = await admin.rpc("ai_take", { ...take, p_limits: bs.map((b) => b.limit) });
  if (takeError) return fail(503, "busy", "Try again in a moment.");
  if (full !== 0) {
    const hit = bs[(full as number) - 1];
    await log(user.id, kind, plan, hit.reason);
    const userLimit = dailyLimit(kind, plan, guest);
    const message = hit.reason === "network" ? "This network has used a lot of AI today. Try again on another connection, or log by barcode or search."
      : hit.reason === "busy" ? "AI is busy right now. Try again later."
      : hit.reason === "slow_down" ? "Slow down a little and try again in a minute."
      : kind === "scan" && guest ? "You've used today's guest photo scans. Create a free account for more, or log by barcode or search."
      : kind === "scan" && plan === "free" ? `You've used today's ${userLimit} free photo scans. Get Avalon Pro for more, or log by barcode or search.`
      : "You've reached today's limit. It resets at midnight UTC.";
    return fail(hit.reason === "busy" ? 503 : 429, hit.reason, message);
  }
  // What's left today is only needed in the reply: looked up while the model works.
  const userBucket = bs[2];
  const remainingToday = Promise.resolve(
    admin.rpc("ai_used_today", { p_bucket: userBucket.bucket, p_day: userBucket.window.toISOString() }),
  ).then(({ data }) => Math.max(0, userBucket.limit - ((data as number | null) ?? 0)), () => userBucket.limit);

  const noFood = (photoKind: string) => photoKind === "no_food"
    ? "That doesn't look like food. Point the camera at your meal and try again."
    : "No food recognised. Try again with the plate centred.";

  try {
    if (body.action === "scan") {
      const request = {
        model: SCAN_MODEL,
        // Room for the model's thinking as well as the list (thinking counts toward this).
        max_tokens: 16_000,
        output_config: { effort: SCAN_EFFORT, format: betaZodOutputFormat(ScanReply) },
        // The instructions are the same for every photo: cached, they cost a tenth on later scans.
        system: [{ type: "text" as const, text: SCAN_SYSTEM, cache_control: { type: "ephemeral" as const } }],
        ...(canFallBack(SCAN_MODEL) ? { betas: ["server-side-fallback-2026-07-01"], fallbacks: "default" as const } : {}),
        messages: [{
          role: "user" as const,
          content: [
            { type: "image" as const, source: { type: "base64" as const, media_type: "image/jpeg" as const, data: body.image } },
            ...(body.depth
              ? [
                { type: "image" as const, source: { type: "base64" as const, media_type: "image/png" as const, data: body.depth.heightMap } },
                { type: "text" as const, text: depthNote(body.depth) },
              ]
              : []),
            ...(body.plateCm ? [{ type: "text" as const, text: plateNote(body.plateCm) }] : []),
            { type: "text" as const, text: "List every food in this photo, with amounts." },
          ],
        }],
      };
      if (body.stream) return streamScan(request, user.id, plan, take, remainingToday, noFood);

      const response = await claude.beta.messages.parse(request);
      if (response.stop_reason === "refusal" || !response.parsed_output) {
        await log(user.id, kind, plan, "refused", response.usage);
        return fail(422, "no_food", "No food recognised. Try again with the plate centred.");
      }
      const items = cleanScan(response.parsed_output);
      const meal = cleanMeal(response.parsed_output);
      await log(user.id, kind, plan, items.length ? "ok" : "no_food", response.usage);
      if (!items.length) return fail(422, "no_food", noFood(meal.photoKind));
      return json({ items, ...meal, remaining: await remainingToday, plan });
    } else {
      const history = cleanHistory(body.history);
      const response = await claude.messages.parse({
        model: MODEL,
        max_tokens: 600,
        output_config: { effort: "low", format: zodOutputFormat(AskReply) },
        system: ASK_SYSTEM,
        messages: [{
          role: "user",
          content: (history ? `<previous_conversation>\n${history}\n</previous_conversation>\n\n` : "")
            + `<food_log>\n${cleanLog(body.log)}\n</food_log>\n\nQuestion: ${question}`,
        }],
      });
      const reply = response.parsed_output;
      if (response.stop_reason === "refusal" || !reply || !reply.on_topic || !cleanAnswer(reply.answer)) {
        await log(user.id, kind, plan, "off_topic", response.usage);
        return fail(422, "off_topic", REFUSALS.off_topic, { remaining: await remainingToday });
      }
      await log(user.id, kind, plan, "ok", response.usage);
      return json({ answer: cleanAnswer(reply.answer), remaining: await remainingToday, plan });
    }
  } catch (error) {
    // The model call failed: give the units back so an outage doesn't cost anyone their quota.
    await admin.rpc("ai_give_back", take);
    await log(user.id, kind, plan, "error");
    if (error instanceof Anthropic.RateLimitError) return fail(503, "busy", "AI is busy right now. Try again shortly.");
    console.error("ai", error instanceof Anthropic.APIError ? `${error.status} ${error.message}` : error);
    return fail(502, "error", "That didn't work. Try again.");
  }
});

/** A photo scan streamed as NDJSON: the meal's name, then each food as soon as the model has written it, then the
 *  finished, checked reply (`done`) — the app shows foods as they come but logs only what `done` carries. */
function streamScan(
  // deno-lint-ignore no-explicit-any
  request: any,
  userId: string,
  plan: Plan,
  take: { p_buckets: string[]; p_windows: string[] },
  remainingToday: Promise<number>,
  noFood: (photoKind: string) => string,
): Response {
  const encoder = new TextEncoder();
  // Set once the app has hung up. The scan still counts then: the model's work is already paid for, and refunding
  // it would let someone read the foods and disconnect for unlimited free scans.
  let gone = false;
  const body = new ReadableStream<Uint8Array>({
    async start(controller) {
      const send = (line: unknown) => {
        if (gone) return;
        try {
          controller.enqueue(encoder.encode(JSON.stringify(line) + "\n"));
        } catch {
          gone = true;
        }
      };
      const parser = new ScanStreamParser();
      let shown = 0;
      try {
        const stream = claude.beta.messages.stream(request);
        stream.on("text", (delta: string) => {
          const found = parser.push(delta);
          if (found.meal) send({ meal: cleanMeal(found.meal as { mealName?: string; photoKind?: string }) });
          for (const { raw } of found.items) {
            const parsed = ScanItem.safeParse(raw);
            if (!parsed.success || shown >= MAX_SCAN_ITEMS) continue;
            const [item] = cleanScan({ items: [parsed.data] });
            if (item) {
              shown++;
              send({ item });
            }
          }
        });
        const message = await stream.finalMessage();
        // deno-lint-ignore no-explicit-any
        const text = message.content.filter((b: any) => b.type === "text").map((b: any) => b.text).join("");
        let reply: ReturnType<typeof ScanReply.parse> | null = null;
        try {
          const parsed = ScanReply.safeParse(JSON.parse(text));
          if (parsed.success) reply = parsed.data;
        } catch { /* refused or cut off */ }
        if (message.stop_reason === "refusal" || !reply) {
          await log(userId, "scan", plan, "refused", message.usage);
          send({ error: "no_food", message: noFood("meal") });
          return;
        }
        const items = cleanScan(reply);
        const meal = cleanMeal(reply);
        await log(userId, "scan", plan, items.length ? "ok" : "no_food", message.usage);
        if (!items.length) send({ error: "no_food", message: noFood(meal.photoKind) });
        else send({ done: { items, ...meal, remaining: await remainingToday, plan } });
      } catch (error) {
        if (!gone) await admin.rpc("ai_give_back", take);
        await log(userId, "scan", plan, "error");
        if (error instanceof Anthropic.RateLimitError) send({ error: "busy", message: "AI is busy right now. Try again shortly." });
        else {
          console.error("ai stream", error instanceof Anthropic.APIError ? `${error.status} ${error.message}` : error);
          send({ error: "error", message: "That didn't work. Try again." });
        }
      } finally {
        if (!gone) try { controller.close(); } catch { /* already closed */ }
      }
    },
    cancel() {
      gone = true;
    },
  });
  return new Response(body, { status: 200, headers: { "Content-Type": "application/x-ndjson", "Cache-Control": "no-store" } });
}
