// NexRide route-engine (Item 56): Google Routes + Places along a route.
//
// The Google key is the Supabase secret GOOGLE_MAPS_SERVER_KEY. It is read
// only here, never sent to the app, never logged, never returned.
//
// POST body { action, ... } (signed-in NexRide users only):
//   compute            { origin, destination, waypoints?: [{lat,lng}], optimize?: bool }
//   places_on_route    { polyline, query? }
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

async function placesAlong(body: Record<string, unknown>, defaultQuery: boolean) {
  const polyline = String(body.polyline ?? "");
  if (!polyline) throw new HttpError(400, "Missing route.");
  const q = String(body.query ?? "").trim().slice(0, 100);
  if (!defaultQuery && !q) throw new HttpError(400, "Type what to search for.");
  const textQuery = q || "college OR cafe OR petrol station OR shop";

  const json = await google(
    "https://places.googleapis.com/v1/places:searchText",
    "places.id,places.displayName,places.formattedAddress,places.location",
    {
      textQuery,
      maxResultCount: 10,
      searchAlongRouteParameters: { polyline: { encodedPolyline: polyline } },
    },
    "Google Places",
  );

  const route = decode(polyline);
  const out = [];
  for (const p of (json.places ?? []) as Record<string, any>[]) {
    const lat = Number(p.location?.latitude), lng = Number(p.location?.longitude);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
    const h = hit(route, { lat, lng });
    const name = String(p.displayName?.text ?? "Place");
    const address = p.formattedAddress ? String(p.formattedAddress) : null;
    out.push({
      place_id: String(p.id ?? ""),
      name,
      address,
      lat,
      lng,
      distance_from_route_m: h.distance_m,
      along_m: h.along_m,
      on_route: h.distance_m <= 50,
    });
    if (p.id) {
      const { error } = await db.rpc("nx_suggest_place", {
        p_place_id: String(p.id),
        p_name: name,
        p_address: address,
        p_lat: lat,
        p_lng: lng,
      });
      if (error) console.error("suggested_places save failed:", error.message);
    }
  }
  out.sort((a, b) => a.along_m - b.along_m);
  return { places: out };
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
