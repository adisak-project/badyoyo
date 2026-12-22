// Supabase Edge Function ชื่อ "push" (ต้องปิด Verify JWT) : ส่งแจ้งเตือนไปที่ไอคอนแอป
// ไม่ต้องใส่รหัสอะไรเพิ่ม กุญแจแจ้งเตือนสร้างเองครั้งแรก แล้วเก็บในตาราง push_config
import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

function serverKey() {
  const all = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}");
  return all.default || Object.values(all)[0] || Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
}
const db = createClient(Deno.env.get("SUPABASE_URL")!, serverKey() as string, { auth: { persistSession: false } });

const cors = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "*" };
const json = (body: unknown, status = 200) => Response.json(body, { status, headers: cors });

async function readConfig(): Promise<Record<string, string>> {
  const { data, error } = await db.from("push_config").select("key,value");
  if (error) throw error;
  return Object.fromEntries(data.map((r) => [r.key, r.value]));
}

async function config() {
  let c = await readConfig();
  if (!c.vapid) {
    // one row holds both halves, so two first calls at once can never mix keys
    const { error } = await db.from("push_config").insert({ key: "vapid", value: JSON.stringify(webpush.generateVAPIDKeys()) });
    if (error && error.code !== "23505") throw error;
    c = await readConfig();
  }
  return { secret: c.secret, vapid: JSON.parse(c.vapid) as { publicKey: string; privateKey: string } };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  try {
    const { secret, vapid } = await config();
    // the web page asks for the public key; this also tells it that setup is finished
    if (req.method === "GET") return json({ publicKey: vapid.publicKey });

    // only the database knows the secret, so nobody else can send notifications
    if (!secret || req.headers.get("x-push-secret") !== secret) return json({ error: "forbidden" }, 403);
    const { subs, msg } = await req.json();
    const vapidDetails = { subject: "https://adisak-project.github.io", ...vapid };
    const results = await Promise.allSettled(
      subs.map((s: webpush.PushSubscription) =>
        webpush.sendNotification(s, JSON.stringify(msg), { vapidDetails, TTL: 3 * 24 * 3600, urgency: "high", timeout: 10000 })
      ),
    );
    const gone: string[] = [];
    let sent = 0;
    results.forEach((r, i) => {
      if (r.status === "fulfilled") return sent++;
      const code = r.reason?.statusCode;
      if (code === 404 || code === 410) gone.push(subs[i].endpoint);
      else console.error("push failed", code, r.reason?.body || r.reason?.message);
    });
    // the phone uninstalled the app or turned notifications off
    if (gone.length) await db.from("push_subs").delete().in("endpoint", gone);
    return json({ sent, failed: subs.length - sent, removed: gone.length });
  } catch (e) {
    console.error(e);
    return json({ error: "push function error" }, 500);
  }
});
