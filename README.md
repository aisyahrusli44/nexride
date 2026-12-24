# UPSI NexRide

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Google Maps, Routes and Weather (free usage only)

NexRide uses 3 Google keys. None of them is in a Dart file or in git.

| Key | Put it in | Restrict it to |
|---|---|---|
| `ANDROID_MAPS_KEY` | `android/local.properties` → `ANDROID_MAPS_KEY=...` | Android apps (`com.example.nexride` + SHA-1) · Maps SDK for Android |
| `WEB_MAPS_KEY` | `web/maps_key.js` (copy `web/maps_key.example.js`) | HTTP referrers `http://localhost:*/*`, `https://*.web.app/*` · Maps JavaScript API |
| `GOOGLE_SERVER_KEY` | Supabase secret: `npx supabase secrets set GOOGLE_SERVER_KEY=...` | Routes API + Weather API |

One-time setup:

1. Run `supabase/google_cache.sql` in the Supabase SQL Editor (tables `route_cache`, `weather_cache`).
2. Deploy the Edge Function: `npx supabase login`, `npx supabase link --project-ref <ref>`,
   `npx supabase functions deploy google-proxy`, then set the secret above.
3. Get the SHA-1 for the Android key: `cd android && ./gradlew signingReport`.

Caching:
- **Routes**: `route_cache` keeps one route per (pickup, destination) place pair. Google is
  only asked when a pair is new or an admin moved a pin.
- **Weather**: one shared row in `weather_cache` for Tanjong Malim, refreshed by the Edge
  Function at most every 30 minutes. Phones read the table, not Google.
