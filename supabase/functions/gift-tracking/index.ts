// Gift Tracker: automatic delivery status via 17TRACK (https://api.17track.net, API v2.4).
// Called every 3 hours by pg_cron (x-cron-secret header: everyone's gifts), or by the app's Refresh button (only the signed-in person's gifts).
// For each gift with a tracking number that isn't delivered yet: registers the number once, then reads its
// latest status, latest carrier event and estimated delivery. Moves Ordered -> Shipped -> Delivered automatically
// and emails Matt (only Matt: the Resend test sender can't reach anyone else) once when something of his is delivered.
// Secrets: SEVENTEEN_TRACK_KEY (required), RESEND_API_KEY (optional).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

const OWNER = "3ddd71f8-1c97-4f78-9509-9a3cfb0747b0";
const APP_URL = "https://mattkrnr.github.io/gift-tracker/";
const API = "https://api.17track.net/track/v2.4";
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-secret" };
const json = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: { ...CORS, "content-type": "application/json" } });
// deno-lint-ignore no-explicit-any
type Any = any;

// Returns "all" for the scheduled run, a user id for a signed-in member, or null.
async function caller(req: Request): Promise<string | null> {
  const secret = req.headers.get("x-cron-secret");
  if (secret) {
    const { data, error } = await db.rpc("gift_check_cron_secret", { p_secret: secret });
    return !error && data === true ? "all" : null;
  }
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data } = await db.auth.getUser(token);
  if (!data.user) return null;
  const { data: member } = await db.from("gift_profiles").select("user_id").eq("user_id", data.user.id).maybeSingle();
  return member ? data.user.id : null;
}

async function call17(path: string, body: unknown, key: string): Promise<Any> {
  const r = await fetch(`${API}/${path}`, { method: "POST", headers: { "17token": key, "content-type": "application/json" }, body: JSON.stringify(body) });
  if (!r.ok) throw new Error(`17TRACK ${path} HTTP ${r.status}: ${await r.text()}`);
  const j = await r.json();
  if (j.code !== 0) throw new Error(`17TRACK ${path} code ${j.code}: ${JSON.stringify(j).slice(0, 300)}`);
  return j.data ?? {};
}
const chunks = <T>(a: T[], n: number) => Array.from({ length: Math.ceil(a.length / n) }, (_, i) => a.slice(i * n, i * n + n));
const clean = (n: string) => n.replace(/\s+/g, "").toUpperCase();
const esc = (s: unknown) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]!));

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  const who = await caller(req);
  if (!who) return json({ error: "forbidden" }, 403);
  const key = Deno.env.get("SEVENTEEN_TRACK_KEY");
  if (!key) return json({ error: "Package tracking isn't set up yet" }, 503);

  let q = db.from("gifts")
    .select("id,user_id,title,status,tracking_number,tracking_registered,tracking_status,delivered_notified,recipient_id")
    .not("tracking_number", "is", null).in("status", ["ordered", "shipped"]);
  if (who !== "all") q = q.eq("user_id", who);
  const { data: gifts, error } = await q;
  if (error) return json({ error: error.message }, 500);
  const list: Any[] = (gifts ?? []).filter((g) => clean(g.tracking_number).length >= 8);
  if (!list.length) return json({ checked: 0 });

  const out = { registered: 0, checked: 0, updated: 0, delivered: [] as string[], errors: [] as string[] };

  // 1) Register numbers we haven't registered yet (each registration uses one unit of the 17TRACK quota).
  const toRegister = list.filter((g) => !g.tracking_registered);
  for (const part of chunks(toRegister, 40)) {
    try {
      const d = await call17("register", part.map((g) => ({ number: clean(g.tracking_number) })), key);
      const ok = new Set<string>((d.accepted ?? []).map((a: Any) => a.number));
      for (const rj of d.rejected ?? []) {
        // Already registered (e.g. registered before) counts as fine.
        if (/regist/i.test(rj?.error?.message ?? "")) ok.add(rj.number);
        else out.errors.push(`${rj.number}: ${rj?.error?.message ?? "rejected"}`);
      }
      const ids = part.filter((g) => ok.has(clean(g.tracking_number))).map((g) => g.id);
      if (ids.length) await db.from("gifts").update({ tracking_registered: true }).in("id", ids);
      out.registered += ids.length;
      part.forEach((g) => { if (ok.has(clean(g.tracking_number))) g.tracking_registered = true; });
    } catch (e) { out.errors.push(String(e)); }
  }

  // 2) Read status for everything registered.
  const reg = list.filter((g) => g.tracking_registered);
  for (const part of chunks(reg, 40)) {
    let d: Any;
    try { d = await call17("gettrackinfo", part.map((g) => ({ number: clean(g.tracking_number) })), key); }
    catch (e) { out.errors.push(String(e)); continue; }
    for (const a of d.accepted ?? []) {
      const ti = a.track_info ?? {};
      const status: string | undefined = ti.latest_status?.status;
      const ev = ti.latest_event ?? {};
      const eta = ti.time_metrics?.estimated_delivery_date;
      for (const g of part.filter((x) => clean(x.tracking_number) === a.number)) {
        out.checked++;
        const upd: Record<string, unknown> = {
          tracking_status: status ?? null,
          tracking_event: ev.description ?? null,
          tracking_event_at: ev.time_utc ?? ev.time_iso ?? null,
          tracking_eta: (eta?.to || eta?.from || "").slice(0, 10) || null,
          tracking_checked_at: new Date().toISOString(),
        };
        if (status === "Delivered") upd.status = "delivered";
        else if (status && status !== "NotFound" && status !== "InfoReceived" && g.status === "ordered") upd.status = "shipped";
        if (upd.tracking_eta) upd.expected_date = upd.tracking_eta;
        await db.from("gifts").update(upd).eq("id", g.id);
        out.updated++;
        if (status === "Delivered" && !g.delivered_notified && g.user_id === OWNER) out.delivered.push(g.id);
      }
    }
    for (const rj of d.rejected ?? []) out.errors.push(`${rj.number}: ${rj?.error?.message ?? "rejected"}`);
  }

  // 3) One email for newly delivered gifts.
  const resend = Deno.env.get("RESEND_API_KEY");
  if (out.delivered.length && resend) {
    const { data: rows } = await db.from("gifts").select("id,title,recipient_id,gift_recipients(name)").in("id", out.delivered);
    const to = Deno.env.get("NAG_TO") ?? (await db.auth.admin.getUserById(OWNER)).data.user?.email;
    const items = (rows ?? []).map((r: Any) => `<li><b>${esc(r.title)}</b>${r.gift_recipients?.name ? ` for ${esc(r.gift_recipients.name)}` : ""}</li>`).join("");
    const r = await fetch("https://api.resend.com/emails", {
      method: "POST", headers: { Authorization: `Bearer ${resend}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        from: Deno.env.get("GIFT_FROM") ?? "Gift Tracker <onboarding@resend.dev>", to: [to],
        subject: `📦 Delivered: ${(rows ?? []).map((r: Any) => r.title).join(", ")}`,
        html: `<div style="font-family:-apple-system,Segoe UI,sans-serif;font-size:16px">
          <p>Just delivered — grab ${out.delivered.length === 1 ? "it" : "them"} before anyone else sees:</p><ul>${items}</ul>
          <p><a href="${APP_URL}">Open Gift Tracker</a></p></div>`,
      }),
    });
    if (r.ok) await db.from("gifts").update({ delivered_notified: true }).in("id", out.delivered);
    else out.errors.push(`resend ${r.status}`);
  }
  return json(out);
});
