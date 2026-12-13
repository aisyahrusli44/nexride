# NexRide

## Web admin deployment

1. The web admin must ALWAYS be deployed to the SAME link:
   https://nexride-admin.web.app
   - Firebase project: `nexride-admin`
   - Hosting site: `nexride-admin`
   - NEVER create a new Firebase project, new hosting site, preview channel, or a different URL.
   - Never run `firebase init` again, `firebase hosting:sites:create`, or `firebase hosting:channel:deploy`.

2. The config is locked so it always points there:
   - `.firebaserc` must contain `{ "projects": { "default": "nexride-admin" } }`.
   - `firebase.json` "hosting" must include:
     - `"site": "nexride-admin"`
     - `"public": "build/web"`, the admin web build. `lib/main.dart` runs `AdminWebApp` on web, so the default `flutter build web` output is the admin console.
     - the SPA rewrite (`**` → `/index.html`)
     - `Cache-Control: no-cache` headers for `index.html`, `flutter_service_worker.js`, `main.dart.js` and `flutter_bootstrap.js`
   - Keep everything else in `firebase.json` as it is.
   - The active project is `nexride-admin` (`firebase use nexride-admin`).

3. Standard deploy steps. Use them every time the user says "deploy web" or "update website":
   1. `flutter build web --release` (default entry `lib/main.dart`, no `-t` target; Flutter is at `C:\flutter_windows_3.41.6-stable\flutter\bin`).
   2. `firebase deploy --only hosting:nexride-admin`
   3. Confirm the output says `Hosting URL: https://nexride-admin.web.app`. If it shows any other URL, STOP and tell the user. Do not continue.

## UI text rules (mobile app + web admin)

Follow these for every change from now on:

1. Every UI text starts with a capital letter, and important words in labels,
   titles, badges, chips and buttons are capitalised too: "Eco Points",
   "Last 30 Days", "Highest Level", "Women Only", "Women Passengers Only",
   "Women-only Ride". Full sentences (hints, descriptions, messages) keep
   normal sentence case.
2. The distance unit is always "KM" in UI text: "8.2 KM", "1,284 KM",
   "RM 1.00 per KM". Speed stays "km/h".
3. Say "Passenger" (never "Rider") for the person who books a seat. "Driver"
   stays "Driver". Only change user-visible text: never rename database
   columns, enum values (e.g. `rider_marked_paid`), JSON keys, routes,
   classes or variables.
4. Success popups/snackbars are green (#15803D), error popups are red
   (#DC2626). Use the shared `showAppSnack` helper.
