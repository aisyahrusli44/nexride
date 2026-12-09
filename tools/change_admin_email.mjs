// One-time: move the admin account to the UPSI email, keeping the same user
// id, password, role and data. Run locally only (needs the service-role key):
//
//   node tools/change_admin_email.mjs
//
// Reads SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY from .env (git-ignored).
// It never asks for or prints the password.
import { readFileSync } from "node:fs";

const OLD_EMAIL = "admin.nexride@gmail.com";
const NEW_EMAIL = "admin.nexride@upsi.edu.my";

const env = Object.fromEntries(
  readFileSync(new URL("../.env", import.meta.url), "utf8")
    .split(/\r?\n/)
    .filter((l) => l.includes("=") && !l.trim().startsWith("#"))
    .map((l) => [l.slice(0, l.indexOf("=")).trim(), l.slice(l.indexOf("=") + 1).trim()]),
);
const URL_ = env.SUPABASE_URL?.replace(/\/$/, "");
const KEY = env.SUPABASE_SERVICE_ROLE_KEY;
if (!URL_ || !KEY) throw new Error("Set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY in .env");
const headers = { apikey: KEY, Authorization: `Bearer ${KEY}`, "Content-Type": "application/json" };

async function call(path, init = {}) {
  const res = await fetch(`${URL_}${path}`, { headers, ...init });
  const text = await res.text();
  if (!res.ok) throw new Error(`${init.method ?? "GET"} ${path} -> ${res.status}: ${text}`);
  return text ? JSON.parse(text) : null;
}

// 1. Find the user (old email, or already moved).
let user;
for (let page = 1; !user; page++) {
  const { users } = await call(`/auth/v1/admin/users?page=${page}&per_page=200`);
  if (!users?.length) break;
  user = users.find((u) => [OLD_EMAIL, NEW_EMAIL].includes(u.email?.toLowerCase()));
}
if (!user) throw new Error(`No user with ${OLD_EMAIL} or ${NEW_EMAIL}.`);
console.log(`Found user ${user.id} (${user.email})`);

// 2. Change the email and mark it confirmed (password is not touched).
const updated = await call(`/auth/v1/admin/users/${user.id}`, {
  method: "PUT",
  body: JSON.stringify({ email: NEW_EMAIL, email_confirm: true }),
});
console.log(`Email now ${updated.email}, confirmed at ${updated.email_confirmed_at}`);

// 3. Profile: keep role admin; update an email column only if it exists.
const [profile] = await call(`/rest/v1/profiles?id=eq.${user.id}&select=*`);
if (!profile) {
  console.log("No profiles row for this user. Check it in the Table editor.");
} else {
  if ("email" in profile && profile.email !== NEW_EMAIL) {
    await call(`/rest/v1/profiles?id=eq.${user.id}`, {
      method: "PATCH",
      body: JSON.stringify({ email: NEW_EMAIL }),
    });
    console.log("profiles.email updated.");
  }
  console.log(`profiles.role = ${profile.role}${profile.role === "admin" ? " (OK)" : "  <-- NOT admin!"}`);
}
