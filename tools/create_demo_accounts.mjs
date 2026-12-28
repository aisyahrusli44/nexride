// One-time: create the 14 DEMO accounts (7 Drivers + 7 Passengers) as real
// Supabase logins, so auth.users AND auth.identities are made correctly.
// Run locally only (needs the service-role key):
//
//   node tools/create_demo_accounts.mjs
//
// Reads SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY from .env (git-ignored).
// email_confirm: true -> already confirmed, NO confirmation email is sent.
// Accounts that already exist are skipped (safe to run again).
// Profile, car, verification, wallet and emergency contact are filled
// afterwards by the SQL block (run in the Supabase SQL Editor).
import { readFileSync } from "node:fs";

const PASSWORD = "NexRide@123";
const ACCOUNTS = [
  ["d2023110021", "Muhammad Aiman bin Rahman"],
  ["d2023110022", "Lim Wei Jie"],
  ["d2023110023", "Ahmad Danial bin Kamarul"],
  ["d2023110024", "Arvind a/l Selvam"],
  ["d2023110031", "Nur Aisyah binti Zulkifli"],
  ["d2023110032", "Siti Nabilah binti Hamdan"],
  ["d2023110033", "Kavitha a/p Ramesh"],
  ["d2023110025", "Muhammad Haziq bin Azman"],
  ["d2023110026", "Tan Jun Hao"],
  ["d2023110027", "Amirul Hakim bin Roslan"],
  ["d2023110034", "Nurul Izzati binti Faizal"],
  ["d2023110035", "Ong Hui Min"],
  ["d2023110036", "Farah Nadhirah binti Ismail"],
  ["d2023110037", "Priya a/p Ganesan"],
];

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

// Emails that already exist (never touched).
const existing = new Set();
for (let page = 1; ; page++) {
  const { users } = await call(`/auth/v1/admin/users?page=${page}&per_page=200`);
  if (!users?.length) break;
  users.forEach((u) => existing.add(u.email?.toLowerCase()));
}

let created = 0;
for (const [id, name] of ACCOUNTS) {
  const email = `${id}@siswa.upsi.edu.my`;
  if (existing.has(email)) {
    console.log(`SKIP    ${email} (already exists)`);
    continue;
  }
  const u = await call("/auth/v1/admin/users", {
    method: "POST",
    body: JSON.stringify({
      email,
      password: PASSWORD,
      email_confirm: true,
      user_metadata: { full_name: name },
    }),
  });
  created++;
  console.log(`CREATED ${email}  ${u.id}`);
}
console.log(`\nDone: ${created} created. Now run the SQL block in the Supabase SQL Editor.`);
