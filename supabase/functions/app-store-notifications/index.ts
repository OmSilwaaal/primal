// POST { signedPayload } from Apple (App Store Server Notifications V2) -> 200.
//
// When someone gets a refund, or Family Sharing access is revoked, Apple tells us here, and that purchase stops
// unlocking Pro straight away. Without this, a refunded subscription's last signed record would keep working until
// it expired (up to a year on the annual plan).
//
// Apple calls this without a Supabase sign-in, so it's deployed with --no-verify-jwt. Nothing is trusted that
// isn't signed by Apple: the payload is verified against Apple's root certificate, bundle id and environment.
// App Store Connect › App Information › App Store Server Notifications: set both the Production and Sandbox URL to
// https://<project>.supabase.co/functions/v1/app-store-notifications, Version 2.

import { admin } from "../_shared/supabase.ts";
import { revocationFrom, verifiesProduction } from "../_shared/apple_entitlement.ts";

const MAX_BODY_BYTES = 64_000;

/** What the payload says about itself, unverified: only decides whether to ask Apple to retry. */
function claimsProduction(jws: string): boolean {
  try {
    const part = jws.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(atob(part))?.data?.environment === "Production";
  } catch {
    return false;
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("POST only", { status: 405 });
  if (Number(req.headers.get("content-length") ?? "0") > MAX_BODY_BYTES) return new Response("Too large", { status: 413 });
  const raw = await req.text();
  if (raw.length > MAX_BODY_BYTES) return new Response("Too large", { status: 413 });

  let signedPayload: string | undefined;
  try {
    const body = JSON.parse(raw);
    signedPayload = typeof body?.signedPayload === "string" ? body.signedPayload : undefined;
  } catch {
    return new Response("Bad request", { status: 400 });
  }
  if (!signedPayload) return new Response("Bad request", { status: 400 });

  const revocation = await revocationFrom(signedPayload);
  if (revocation) {
    const { error } = await admin.rpc("ai_revoke_entitlement", {
      p_original: revocation.originalTransactionId, p_through: revocation.through.toISOString(),
    });
    // A failure answers 500 so Apple retries later.
    if (error) {
      console.error("app-store-notifications", error.message);
      return new Response("Try again", { status: 500 });
    }
    console.log("app-store-notifications", revocation.type, "revoked");
  }
  // Without APPLE_APP_ID a real refund can't be verified. Ask Apple to send it again later rather than lose it.
  if (!revocation && !verifiesProduction && claimsProduction(signedPayload)) {
    console.error("app-store-notifications: APPLE_APP_ID isn't set");
    return new Response("Not set up", { status: 503 });
  }
  // Every other notification (renewals, expiries, test pings) and anything unverifiable: acknowledged, ignored.
  return new Response("ok", { status: 200 });
});
