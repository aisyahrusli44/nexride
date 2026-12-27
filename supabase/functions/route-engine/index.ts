// NexRide route-engine (Item 56): Google Routes + Places along a route.
//
// The Google key is the Supabase secret GOOGLE_MAPS_SERVER_KEY. It is read
// only here, never sent to the app, never logged, never returned.
//
// POST body { action, ... } (signed-in NexRide users only):
//   compute            { origin, destination, waypoints?: [{lat,lng}], optimize?: bool }
//   places_on_route    { polyline, query? }   (Places Around The Route: whitelist types +
//                                              NexRide places, within 500 m, hidden places skipped)
//   search_along_route { polyline, query }
//   check_on_route     { polyline, point: {lat,lng} }
//
// compute answers are cached in route_cache (key = rounded coordinates).
// Places found along routes are saved to suggested_places for the admin.
// Rate limit: 60 calls per user per 10 minutes (per function instance).
//
// Deploy: npx supabase functions deploy route-engine

import { createClient } from "jsr:@supabase/supabase-js@2";

const KEY = Deno.env.get("GOOGLE_MAPS_SERVER_KEY") ?? "";
const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

const ADMIN_ORIGINS = ["https://nexride-admin.web.app", "https://nexride-admin.firebaseapp.com"];

function corsFor(req: Request) {
  const origin = req.headers.get("Origin") ?? "";
  const allowed = ADMIN_ORIGINS.includes(origin) || /^http:\/\/localhost(:\d+)?$/.test(origin);
  return {
    "Access-Control-Allow-Origin": allowed ? origin : ADMIN_ORIGINS[0],
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
}

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

// ---------------------------------------------------------------- limits
const WINDOW_MS = 10 * 60 * 1000;
const MAX_CALLS = 60;
const calls = new Map<string, number[]>();

function rateLimited(userId: string): boolean {
  const now = Date.now();
  const list = (calls.get(userId) ?? []).filter((t) => now - t < WINDOW_MS);
  if (list.length >= MAX_CALLS) {
    calls.set(userId, list);
    return true;
  }
  list.push(now);
  calls.set(userId, list);
  return false;
}

// ---------------------------------------------------------------- geometry
type Pt = { lat: number; lng: number };

function point(v: unknown, name: string): Pt {
  const o = v as Record<string, unknown> | null;
  const lat = Number(o?.lat ?? o?.latitude);
  const lng = Number(o?.lng ?? o?.longitude);
  if (!Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
    throw new HttpError(400, `Bad ${name}.`);
  }
  return { lat, lng };
}

/** Google encoded polyline -> points. */
function decode(encoded: string): Pt[] {
  const pts: Pt[] = [];
  let i = 0, lat = 0, lng = 0;
  while (i < encoded.length) {
    for (const which of [0, 1]) {
      let shift = 0, result = 0, b: number;
      do {
        b = encoded.charCodeAt(i++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20 && i < encoded.length);
      const d = (result & 1) ? ~(result >> 1) : (result >> 1);
      if (which === 0) lat += d;
      else lng += d;
    }
    pts.push({ lat: lat / 1e5, lng: lng / 1e5 });
  }
  return pts;
}

/** Distance (m) from p to the route, and how far along the route (m). */
function hit(route: Pt[], p: Pt): { distance_m: number; along_m: number } {
  if (route.length === 0) return { distance_m: Infinity, along_m: 0 };
  const R = 6371000;
  const k = Math.cos((p.lat * Math.PI) / 180);
  const xy = (q: Pt) => [((q.lng * Math.PI) / 180) * R * k, ((q.lat * Math.PI) / 180) * R];
  const [px, py] = xy(p);
  let best = Infinity, bestAlong = 0, walked = 0;
  for (let i = 0; i < route.length; i++) {
    const [ax, ay] = xy(route[i]);
    if (i === route.length - 1) {
      const d = Math.hypot(px - ax, py - ay);
      if (d < best) { best = d; bestAlong = walked; }
      break;
    }
    const [bx, by] = xy(route[i + 1]);
    const dx = bx - ax, dy = by - ay;
    const len2 = dx * dx + dy * dy;
    const t = len2 === 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / len2));
    const d = Math.hypot(px - (ax + t * dx), py - (ay + t * dy));
    const seg = Math.sqrt(len2);
    if (d < best) { best = d; bestAlong = walked + t * seg; }
    walked += seg;
  }
  return { distance_m: Math.round(best), along_m: Math.round(bestAlong) };
}

// ---------------------------------------------------------------- google
async function google(url: string, fieldMask: string, body: unknown, what: string) {
  let res: Response;
  try {
    res = await fetch(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": KEY,
        "X-Goog-FieldMask": fieldMask,
      },
      body: JSON.stringify(body),
    });
  } catch {
    throw new HttpError(502, `${what} could not be reached.`);
  }
  if (!res.ok) {
    console.error(`${what} failed with HTTP ${res.status}`); // status only, never the key or URL
    throw new HttpError(502, `${what} returned an error (${res.status}).`);
  }
  return await res.json();
}

const r4 = (n: number) => n.toFixed(4);
const latLng = (p: Pt) => ({ location: { latLng: { latitude: p.lat, longitude: p.lng } } });

async function compute(body: Record<string, unknown>) {
  const origin = point(body.origin, "origin");
  const destination = point(body.destination, "destination");
  const optimize = body.optimize === true;
  const raw = Array.isArray(body.waypoints) ? body.waypoints : [];
  if (raw.length > 23) throw new HttpError(400, "Too many stops.");
  const waypoints = raw.map((w, i) => point(w, `stop ${i + 1}`));

  // With optimize, the stops are sent in a fixed (sorted) order so the
  // cache key can be sorted; Google's order is then mapped back to the
  // caller's order.
  const wpKey = (w: Pt) => `${r4(w.lat)},${r4(w.lng)}`;
  const idx = waypoints.map((_, i) => i);
  if (optimize) idx.sort((a, b) => wpKey(waypoints[a]).localeCompare(wpKey(waypoints[b])));
  const sent = idx.map((i) => waypoints[i]);
  const toCaller = (order: number[] | null) => (order ? order.map((j) => idx[j]) : null);

  const cacheKey = [
    `${r4(origin.lat)},${r4(origin.lng)}`,
    `${r4(destination.lat)},${r4(destination.lng)}`,
    sent.map(wpKey).join(";"),
    optimize ? "opt" : "fixed",
  ].join("|");

  const { data: cached } = await db
    .from("route_cache")
    .select("distance_m, duration_s, encoded_polyline, waypoint_order")
    .eq("cache_key", cacheKey)
    .maybeSingle();
  if (cached) {
    return result(cached.distance_m, cached.duration_s, cached.encoded_polyline, toCaller(cached.waypoint_order), true);
  }

  const json = await google(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline,routes.optimizedIntermediateWaypointIndex",
    {
      origin: latLng(origin),
      destination: latLng(destination),
      ...(sent.length ? { intermediates: sent.map(latLng) } : {}),
      travelMode: "DRIVE",
      routingPreference: "TRAFFIC_UNAWARE",
      ...(optimize && sent.length > 1 ? { optimizeWaypointOrder: true } : {}),
    },
    "Google Routes",
  );
  const r = json.routes?.[0];
  if (!r?.distanceMeters) throw new HttpError(502, "No route found.");

  const distance = Math.round(r.distanceMeters);
  const duration = parseInt(String(r.duration ?? "0").replace("s", "")) || 0;
  const polyline: string = r.polyline?.encodedPolyline ?? "";
  const order: number[] | null = Array.isArray(r.optimizedIntermediateWaypointIndex)
    ? r.optimizedIntermediateWaypointIndex
    : null;

  const now = new Date().toISOString();
  const { error } = await db.from("route_cache").upsert(
    {
      cache_key: cacheKey,
      // The old primary key (place pair) needs values; route-engine rows use the cache key.
      from_location_id: `k:${cacheKey}`,
      to_location_id: "*",
      from_lat: origin.lat,
      from_lng: origin.lng,
      to_lat: destination.lat,
      to_lng: destination.lng,
      distance_m: distance,
      duration_s: duration,
      polyline,
      encoded_polyline: polyline,
      waypoint_order: order,
      updated_at: now,
      created_at: now,
    },
    { onConflict: "from_location_id,to_location_id" },
  );
  if (error) console.error("route_cache save failed:", error.message);

  return result(distance, duration, polyline, toCaller(order), false);
}

function result(distance: number, duration: number, polyline: string, order: number[] | null, cached: boolean) {
  return {
    distance_m: distance,
    duration_s: duration,
    km: Math.round(distance / 100) / 10,
    polyline,
    waypoint_order: order,
    cached,
  };
}

// Places Around The Route keeps only places students get dropped at.
const PLACE_TYPES = new Set([
  "restaurant", "cafe", "bakery", "meal_takeaway", "supermarket", "convenience_store",
  "shopping_mall", "store", "clothing_store", "pharmacy", "doctor", "hospital",
  "train_station", "bus_station", "transit_station", "mosque", "gym", "university",
  "neighborhood", "sublocality",
]);
const typeOk = (types: unknown) =>
  Array.isArray(types) &&
  types.some((t) => PLACE_TYPES.has(String(t)) || String(t).startsWith("sublocality"));

// Searches sent for the default list (one Google call each, cached 30 days per route).
const DEFAULT_QUERIES = [
  "restaurant OR cafe OR bakery OR food",
  "shopping mall OR supermarket OR convenience store OR shop OR pharmacy OR clinic",
  "mosque OR bus station OR train station OR gym OR university OR taman",
];
const MAX_OFF_M = 500;

type GPlace = { place_id: string; name: string; address: string | null; lat: number; lng: number; types: string[] };

async function searchAlong(polyline: string, textQuery: string): Promise<GPlace[]> {
  const json = await google(
    "https://places.googleapis.com/v1/places:searchText",
    "places.id,places.displayName,places.formattedAddress,places.location,places.types",
    {
      textQuery,
      maxResultCount: 20,
      searchAlongRouteParameters: { polyline: { encodedPolyline: polyline } },
    },
    "Google Places",
  );
  const out: GPlace[] = [];
  for (const p of (json.places ?? []) as Record<string, any>[]) {
    const lat = Number(p.location?.latitude), lng = Number(p.location?.longitude);
    if (!p.id || !Number.isFinite(lat) || !Number.isFinite(lng)) continue;
    out.push({
      place_id: String(p.id),
      name: String(p.displayName?.text ?? "Place"),
      address: p.formattedAddress ? String(p.formattedAddress) : null,
      lat,
      lng,
      types: Array.isArray(p.types) ? p.types.map(String) : [],
    });
  }
  return out;
}

async function sha(text: string) {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return Array.from(new Uint8Array(d)).map((b) => b.toString(16).padStart(2, "0")).join("").slice(0, 32);
}

async function placesAlong(body: Record<string, unknown>, defaultQuery: boolean) {
  const polyline = String(body.polyline ?? "");
  if (!polyline) throw new HttpError(400, "Missing route.");
  const q = String(body.query ?? "").trim().slice(0, 100);
  if (!defaultQuery && !q) throw new HttpError(400, "Type what to search for.");
  const route = decode(polyline);

  // 1. Google places along the route (whitelist only for the default list).
  let google_: GPlace[] = [];
  let googleFailed = false;
  const cacheKey = `places:${await sha(polyline)}:${q.toLowerCase()}`;
  // Short cache (10 min) so a new ride route always gets a fresh list.
  const { data: cached } = await db
    .from("route_cache")
    .select("places, updated_at")
    .eq("cache_key", cacheKey)
    .maybeSingle();
  const fresh = cached?.updated_at && Date.now() - new Date(cached.updated_at).getTime() < 10 * 60 * 1000;
  if (cached?.places && fresh) {
    google_ = cached.places as GPlace[];
  } else {
    try {
      const lists = await Promise.all((q ? [q] : DEFAULT_QUERIES).map((t) => searchAlong(polyline, t)));
      const seen = new Set<string>();
      for (const p of lists.flat()) {
        if (seen.has(p.place_id)) continue;
        seen.add(p.place_id);
        google_.push(p);
      }
      const now = new Date().toISOString();
      const first = route[0], last = route[route.length - 1];
      const { error } = await db.from("route_cache").upsert(
        {
          cache_key: cacheKey,
          from_location_id: `k:${cacheKey}`,
          to_location_id: "*",
          from_lat: first?.lat ?? 0,
          from_lng: first?.lng ?? 0,
          to_lat: last?.lat ?? 0,
          to_lng: last?.lng ?? 0,
          distance_m: 0,
          duration_s: 0,
          places: google_,
          updated_at: now,
          created_at: now,
        },
        { onConflict: "from_location_id,to_location_id" },
      );
      if (error) console.error("places cache save failed:", error.message);
    } catch (e) {
      // NexRide places still show when Google fails.
      googleFailed = true;
      console.error("places search failed:", e instanceof Error ? e.message : String(e));
    }
  }
  if (defaultQuery && !q) google_ = google_.filter((p) => typeOk(p.types));

  // 2. Places hidden by the Admin never show.
  const { data: hiddenRows } = await db.from("suggested_places").select("google_place_id").eq("is_hidden", true);
  const hidden = new Set((hiddenRows ?? []).map((r: Record<string, unknown>) => String(r.google_place_id)));

  // 3. NexRide places (admin + user-added) within 500 m.
  const placesOf = (cols: string) =>
    db.from("campus_locations").select(cols).not("latitude", "is", null).not("longitude", "is", null);
  let { data: ours, error: oursErr } = await placesOf(
    "id, location_name, latitude, longitude, is_active, is_hidden, google_place_id",
  );
  if (oursErr) {
    // Older database (before the Item 57b SQL): no google_place_id yet.
    ({ data: ours, error: oursErr } = await placesOf("id, location_name, latitude, longitude, is_active, is_hidden"));
  }
  if (oursErr) {
    // Before the Item 57 SQL: no is_hidden yet (treated as not hidden).
    ({ data: ours } = await placesOf("id, location_name, latitude, longitude, is_active"));
  }
  const out: Record<string, unknown>[] = [];
  const oursNear: { lat: number; lng: number; name: string }[] = [];
  const ql = q.toLowerCase();
  const savedIds = new Set<string>();
  for (const c of (ours ?? []) as Record<string, any>[]) {
    if (c.google_place_id) {
      // A saved Google place: hidden ones are never shown, shown ones appear once (as NexRide).
      savedIds.add(String(c.google_place_id));
      if (c.is_hidden === true) hidden.add(String(c.google_place_id));
    }
    if (c.is_hidden === true || c.is_active === false) continue;
    const name = String(c.location_name ?? "").trim();
    if (ql && !name.toLowerCase().includes(ql)) continue;
    const lat = Number(c.latitude), lng = Number(c.longitude);
    const h = hit(route, { lat, lng });
    if (h.distance_m > MAX_OFF_M) continue;
    oursNear.push({ lat, lng, name: name.toLowerCase() });
    out.push({
      source: "nexride",
      id: String(c.id),
      place_id: null,
      name,
      address: null,
      lat,
      lng,
      distance_from_route_m: h.distance_m,
      along_m: h.along_m,
      on_route: h.distance_m <= 50,
    });
  }

  // 4. Google places within 500 m, not hidden, not already a NexRide place.
  // Same place: within 50 m.
  const near = (a: { lat: number; lng: number }, b: { lat: number; lng: number }) => {
    const kx = 111320 * Math.cos((a.lat * Math.PI) / 180);
    const dx = (a.lng - b.lng) * kx, dy = (a.lat - b.lat) * 110540;
    return Math.sqrt(dx * dx + dy * dy) <= 50;
  };
  for (const p of google_) {
    if (hidden.has(p.place_id) || savedIds.has(p.place_id)) continue;
    const h = hit(route, p);
    if (h.distance_m > MAX_OFF_M) continue;
    const lname = p.name.toLowerCase();
    if (oursNear.some((o) => o.name === lname && near(o, p))) continue;
    out.push({
      source: "google",
      id: p.place_id,
      place_id: p.place_id,
      name: p.name,
      address: p.address,
      lat: p.lat,
      lng: p.lng,
      distance_from_route_m: h.distance_m,
      along_m: h.along_m,
      on_route: h.distance_m <= 50,
    });
    const { error } = await db.rpc("nx_suggest_place", {
      p_place_id: p.place_id,
      p_name: p.name,
      p_address: p.address,
      p_lat: p.lat,
      p_lng: p.lng,
    });
    if (error) console.error("suggested_places save failed:", error.message);
  }

  out.sort((a, b) => Number(a.along_m) - Number(b.along_m));
  return { places: out, google_failed: googleFailed };
}

function checkOnRoute(body: Record<string, unknown>) {
  const polyline = String(body.polyline ?? "");
  if (!polyline) throw new HttpError(400, "Missing route.");
  const p = point(body.point, "point");
  const h = hit(decode(polyline), p);
  return { distance_m: h.distance_m, along_m: h.along_m, within_500m: h.distance_m <= 500 };
}

// ---------------------------------------------------------------- handler
Deno.serve(async (req) => {
  const cors = corsFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST only." }, 405);

  // Signed-in NexRide users only (verifies the Supabase JWT).
  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: auth } = await db.auth.getUser(token);
  if (!auth?.user) return json({ error: "Please sign in." }, 401);

  if (!KEY) return json({ error: "Route Service Not Set Up" }, 500);
  if (rateLimited(auth.user.id)) return json({ error: "Too many requests. Try again in a few minutes." }, 429);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json({ error: "Bad request." }, 400);
  }

  try {
    switch (body.action) {
      case "compute":
        return json(await compute(body));
      case "places_on_route":
        return json(await placesAlong(body, true));
      case "search_along_route":
        return json(await placesAlong(body, false));
      case "check_on_route":
        return json(checkOnRoute(body));
      default:
        return json({ error: "Unknown action." }, 400);
    }
  } catch (e) {
    if (e instanceof HttpError) return json({ error: e.message }, e.status);
    console.error("route-engine error:", e instanceof Error ? e.message : String(e));
    return json({ error: "Route service error." }, 502);
  }
});
