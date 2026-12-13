// NexRide google-proxy: the only place that calls Google Routes + Weather.
// The Google key (GOOGLE_SERVER_KEY) is a Supabase secret, never in the app.
//
// POST body:
//   { "action": "route", "from_id": "...", "to_id": "..." }
//   { "action": "weather" }
//   { "action": "eta", "ride_id": "...", "to": "pickup" | "destination" }
//
// eta: driving time from the driver's live position (ride_locations) to the
// ride's pickup or destination. Only the ride's driver or its accepted
// passengers may ask. Not cached (the car moves); the app asks at most every
// 90 s or after the car moved 300 m.
//
// Both answers are cached in Supabase (route_cache, weather_cache), so Google
// is only called on a cache miss:
//   - route:   once per place pair (again only if a pin was moved)
//   - weather: at most once every 30 minutes for everyone
//
// Deploy:  npx supabase functions deploy google-proxy
// Secret:  npx supabase secrets set GOOGLE_SERVER_KEY=...

import { createClient } from "jsr:@supabase/supabase-js@2";

const GOOGLE_KEY = Deno.env.get("GOOGLE_SERVER_KEY") ?? "";
const db = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

// Tanjong Malim (between KSAS and KSAJS).
const WEATHER_ID = "tanjong_malim";
const WEATHER_LAT = 3.685;
const WEATHER_LNG = 101.524;
const WEATHER_MAX_AGE_MS = 30 * 60 * 1000;

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  // Signed-in NexRide users only (the anon key alone is not enough).
  const token = (req.headers.get("Authorization") ?? "").replace(
    /^Bearer\s+/i,
    "",
  );
  const { data: auth } = await db.auth.getUser(token);
  if (!auth?.user) return json({ error: "Please sign in." }, 401);

  if (!GOOGLE_KEY) return json({ error: "GOOGLE_SERVER_KEY is not set." }, 500);

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch {
    return json({ error: "Bad request." }, 400);
  }

  try {
    if (body.action === "route") {
      return json(await route(String(body.from_id ?? ""), String(body.to_id ?? "")));
    }
    if (body.action === "weather") return json(await weather());
    if (body.action === "eta") {
      return json(
        await eta(auth.user.id, String(body.ride_id ?? ""), String(body.to ?? "")),
      );
    }
    return json({ error: "Unknown action." }, 400);
  } catch (e) {
    return json({ error: e instanceof Error ? e.message : String(e) }, 502);
  }
});

// --------------------------------------------------------------- routes
const same = (a: number, b: number) => Math.abs(a - b) < 1e-6;

async function route(fromId: string, toId: string) {
  if (!fromId || !toId || fromId === toId) throw new Error("Pick two places.");

  // Coordinates come from our own table, never from the request.
  const { data: places, error } = await db
    .from("campus_locations")
    .select("id, latitude, longitude")
    .in("id", [fromId, toId]);
  if (error) throw new Error(error.message);
  const a = places?.find((p) => String(p.id) === fromId);
  const b = places?.find((p) => String(p.id) === toId);
  if (a?.latitude == null || a?.longitude == null) throw new Error("No pin for pickup.");
  if (b?.latitude == null || b?.longitude == null) throw new Error("No pin for destination.");

  const { data: cached } = await db
    .from("route_cache")
    .select("*")
    .eq("from_location_id", fromId)
    .eq("to_location_id", toId)
    .maybeSingle();
  if (
    cached &&
    same(cached.from_lat, a.latitude) && same(cached.from_lng, a.longitude) &&
    same(cached.to_lat, b.latitude) && same(cached.to_lng, b.longitude)
  ) {
    return { ...cached, cached: true };
  }

  // Routes API, Compute Routes Essentials: TRAFFIC_UNAWARE + basic fields.
  const res = await fetch(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": GOOGLE_KEY,
        "X-Goog-FieldMask":
          "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline",
      },
      body: JSON.stringify({
        origin: { location: { latLng: { latitude: a.latitude, longitude: a.longitude } } },
        destination: { location: { latLng: { latitude: b.latitude, longitude: b.longitude } } },
        travelMode: "DRIVE",
        routingPreference: "TRAFFIC_UNAWARE",
      }),
    },
  );
  if (!res.ok) throw new Error(`Routes API ${res.status}: ${await res.text()}`);
  const r = (await res.json()).routes?.[0];
  if (!r?.distanceMeters) throw new Error("No route found.");

  const row = {
    from_location_id: fromId,
    to_location_id: toId,
    from_lat: a.latitude,
    from_lng: a.longitude,
    to_lat: b.latitude,
    to_lng: b.longitude,
    distance_m: Math.round(r.distanceMeters),
    duration_s: parseInt(String(r.duration ?? "0").replace("s", "")) || 0,
    polyline: r.polyline?.encodedPolyline ?? null,
    updated_at: new Date().toISOString(),
  };
  await db.from("route_cache").upsert(row);
  return { ...row, cached: false };
}

// --------------------------------------------------------------- eta
async function eta(userId: string, rideId: string, to: string) {
  if (!rideId || (to !== "pickup" && to !== "destination")) {
    throw new Error("Bad eta request.");
  }
  const { data: ride, error } = await db
    .from("rides")
    .select("id, driver_id, pickup_location_id, destination_location_id")
    .eq("id", rideId)
    .maybeSingle();
  if (error) throw new Error(error.message);
  if (!ride) throw new Error("Ride not found.");

  // Only the driver or an accepted passenger of this ride.
  if (String(ride.driver_id) !== userId) {
    const { data: b } = await db
      .from("bookings")
      .select("id")
      .eq("ride_id", rideId)
      .eq("passenger_id", userId)
      .in("status", ["accepted", "completed"])
      .limit(1);
    if (!b?.length) throw new Error("You are not on this ride.");
  }

  // Positions come from our own tables, never from the request.
  const { data: loc } = await db
    .from("ride_locations")
    .select("lat, lng")
    .eq("ride_id", rideId)
    .maybeSingle();
  if (loc?.lat == null || loc?.lng == null) throw new Error("No live location yet.");
  const placeId = to === "pickup" ? ride.pickup_location_id : ride.destination_location_id;
  const { data: place } = await db
    .from("campus_locations")
    .select("latitude, longitude")
    .eq("id", placeId)
    .maybeSingle();
  if (place?.latitude == null || place?.longitude == null) {
    throw new Error("No pin for this place.");
  }

  const res = await fetch(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": GOOGLE_KEY,
        "X-Goog-FieldMask": "routes.distanceMeters,routes.duration",
      },
      body: JSON.stringify({
        origin: { location: { latLng: { latitude: loc.lat, longitude: loc.lng } } },
        destination: {
          location: { latLng: { latitude: place.latitude, longitude: place.longitude } },
        },
        travelMode: "DRIVE",
        routingPreference: "TRAFFIC_UNAWARE",
      }),
    },
  );
  if (!res.ok) throw new Error(`Routes API ${res.status}: ${await res.text()}`);
  const r = (await res.json()).routes?.[0];
  if (r?.distanceMeters == null) throw new Error("No route found.");
  return {
    distance_m: Math.round(r.distanceMeters),
    duration_s: parseInt(String(r.duration ?? "0").replace("s", "")) || 0,
  };
}

// --------------------------------------------------------------- weather
async function weather() {
  const { data: cached } = await db
    .from("weather_cache")
    .select("data, fetched_at")
    .eq("id", WEATHER_ID)
    .maybeSingle();
  if (
    cached &&
    Date.now() - new Date(cached.fetched_at).getTime() < WEATHER_MAX_AGE_MS
  ) {
    return { ...cached, cached: true };
  }

  const q =
    `key=${GOOGLE_KEY}&location.latitude=${WEATHER_LAT}` +
    `&location.longitude=${WEATHER_LNG}&unitsSystem=METRIC`;
  const base = "https://weather.googleapis.com/v1";
  try {
    const [cur, hrs] = await Promise.all([
      fetch(`${base}/currentConditions:lookup?${q}`),
      // 24 hours (one request) so "today at a glance" still has data.
      fetch(`${base}/forecast/hours:lookup?${q}&hours=24&pageSize=24`),
    ]);
    if (!cur.ok) throw new Error(`Weather API ${cur.status}: ${await cur.text()}`);
    const c = await cur.json();
    const h = hrs.ok ? await hrs.json() : { forecastHours: [] };

    const data = {
      current: {
        time: c.currentTime,
        is_day: c.isDaytime,
        type: c.weatherCondition?.type,
        text: c.weatherCondition?.description?.text,
        temp: c.temperature?.degrees,
        feels_like: c.feelsLikeTemperature?.degrees,
        humidity: c.relativeHumidity,
        wind_kmh: c.wind?.speed?.value,
        rain_pct: c.precipitation?.probability?.percent,
        rain_mm: c.precipitation?.qpf?.quantity,
      },
      hours: (h.forecastHours ?? []).map((x: any) => ({
        time: x.interval?.startTime,
        type: x.weatherCondition?.type,
        temp: x.temperature?.degrees,
        rain_pct: x.precipitation?.probability?.percent,
        rain_mm: x.precipitation?.qpf?.quantity,
      })),
    };
    const fetched_at = new Date().toISOString();
    await db.from("weather_cache").upsert({ id: WEATHER_ID, data, fetched_at });
    return { data, fetched_at, cached: false };
  } catch (e) {
    // Google failed: an older cached value is better than nothing.
    if (cached) return { ...cached, cached: true, stale: true };
    throw e;
  }
}
