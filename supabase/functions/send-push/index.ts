// NexRide send-push: sends push notifications with Firebase Cloud Messaging
// (HTTP v1). Called by the database (public.nx_push, via pg_net).
//
// POST body:
// {
//   "user_ids": ["uuid", ...],
//   "title": "Amir accepted your booking",
//   "body": "KSAS → KSAJS · Today 5:00 PM. Tap to view.",
//   "type": "booking_accepted",
//   "category": "booking" | "messages" | "reminders" | "safety" | "general",
//   "urgent": false,
//   "platform": null | "android" | "web",
//   "data": { "route": "booking", "id": "uuid" }
// }
//
// People who switched a category off in Profile -> Notifications are
// skipped (safety and general are always sent). Dead tokens are deleted.
//
// Deploy:  npx supabase functions deploy send-push --no-verify-jwt
// Secrets: npx supabase secrets set PUSH_SECRET=<long random text>
//          npx supabase secrets set FCM_SERVICE_ACCOUNT="$(cat <service-account>.json)"
// (SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase.)

import { createClient } from "jsr:@supabase/supabase-js@2";

const PUSH_SECRET = Deno.env.get("PUSH_SECRET") ?? "";
const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);
const WEB_ORIGIN = "https://nexride-admin.web.app";

type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

let account: ServiceAccount | null = null;
function serviceAccount(): ServiceAccount {
  if (!account) {
    account = JSON.parse(Deno.env.get("FCM_SERVICE_ACCOUNT") ?? "{}");
    if (!account?.private_key || !account?.client_email) {
      throw new Error("FCM_SERVICE_ACCOUNT secret is missing or invalid");
    }
  }
  return account!;
}

// ---------------------------------------------------------------- OAuth token
let cachedToken: { value: string; expires: number } | null = null;

function b64url(data: ArrayBuffer | Uint8Array | string): string {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : new Uint8Array(data);
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function accessToken(): Promise<string> {
  if (cachedToken && cachedToken.expires > Date.now() + 60_000) {
    return cachedToken.value;
  }
  const sa = serviceAccount();
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key
    .replace(/-----[^-]+-----/g, "")
    .replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8",
    der,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const sig = await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(`${header}.${claims}`),
  );
  const res = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${header}.${claims}.${b64url(sig)}`,
    }),
  });
  const json = await res.json();
  if (!res.ok) throw new Error(`OAuth ${res.status}: ${JSON.stringify(json)}`);
  cachedToken = {
    value: json.access_token,
    expires: Date.now() + (json.expires_in ?? 3600) * 1000,
  };
  return cachedToken.value;
}

// ---------------------------------------------------------------- messages
const PREF_COLUMN: Record<string, string> = {
  booking: "booking_updates",
  messages: "new_messages",
  reminders: "ride_reminders",
};

type Input = {
  user_ids: string[];
  title: string;
  body: string;
  type?: string;
  category?: string;
  urgent?: boolean;
  platform?: string | null;
  data?: { route?: string; id?: string };
};

function message(token: string, platform: string, p: Input) {
  const data: Record<string, string> = {
    title: p.title ?? "",
    body: p.body ?? "",
    type: p.type ?? "general",
    category: p.category ?? "general",
    route: p.data?.route ?? "",
    id: p.data?.id ?? "",
    urgent: p.urgent ? "1" : "0",
  };
  if (platform === "web") {
    const path = data.route.startsWith("/") ? data.route : "/notifications";
    return {
      token,
      data,
      webpush: {
        headers: { Urgency: p.urgent ? "high" : "normal" },
        notification: {
          title: data.title,
          body: data.body,
          icon: `${WEB_ORIGIN}/icons/nexride_push_192.png`,
          badge: `${WEB_ORIGIN}/icons/nexride_badge.png`,
          tag: `${data.type}-${data.id}`,
          requireInteraction: !!p.urgent,
        },
        fcm_options: { link: `${WEB_ORIGIN}${path}` },
      },
    };
  }
  // Android: data only. The app shows it itself, so it has the full-colour
  // launcher icon as the large icon and opens the right screen on tap.
  return {
    token,
    data,
    android: { priority: "HIGH", ttl: p.urgent ? "600s" : "3600s" },
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("POST only", { status: 405 });
  if (!PUSH_SECRET || req.headers.get("x-push-secret") !== PUSH_SECRET) {
    return new Response("Unauthorized", { status: 401 });
  }

  let p: Input;
  try {
    p = await req.json();
  } catch {
    return new Response("Bad JSON", { status: 400 });
  }
  let users = [...new Set((p.user_ids ?? []).filter(Boolean))];
  if (users.length === 0 || !p.title) {
    return Response.json({ sent: 0, reason: "nothing to send" });
  }

  // Skip people who switched this category off (no row = all on).
  const col = PREF_COLUMN[p.category ?? ""];
  if (col) {
    const { data: off } = await db
      .from("notification_prefs")
      .select("user_id")
      .in("user_id", users)
      .eq(col, false);
    const skip = new Set((off ?? []).map((r) => r.user_id));
    users = users.filter((u) => !skip.has(u));
  }
  if (users.length === 0) return Response.json({ sent: 0, reason: "turned off" });

  let q = db.from("device_tokens").select("token, platform").in("user_id", users);
  if (p.platform) q = q.eq("platform", p.platform);
  const { data: tokens, error } = await q;
  if (error) return Response.json({ error: error.message }, { status: 500 });
  if (!tokens?.length) return Response.json({ sent: 0, reason: "no devices" });

  let bearer: string;
  try {
    bearer = await accessToken();
  } catch (e) {
    console.error(String(e));
    return Response.json({ error: String(e) }, { status: 500 });
  }
  const url =
    `https://fcm.googleapis.com/v1/projects/${serviceAccount().project_id}/messages:send`;

  let sent = 0;
  const dead: string[] = [];
  const errors: string[] = [];
  await Promise.all(tokens.map(async (t) => {
    const res = await fetch(url, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${bearer}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ message: message(t.token, t.platform, p) }),
    });
    if (res.ok) {
      sent++;
      return;
    }
    const text = await res.text();
    if (
      res.status === 404 || text.includes("UNREGISTERED") ||
      (res.status === 400 && text.includes("registration token"))
    ) {
      dead.push(t.token);
    } else {
      errors.push(`${res.status} ${text.slice(0, 200)}`);
    }
  }));

  if (dead.length) await db.from("device_tokens").delete().in("token", dead);
  if (errors.length) console.error("FCM errors", errors);
  return Response.json({ sent, removed: dead.length, errors });
});
