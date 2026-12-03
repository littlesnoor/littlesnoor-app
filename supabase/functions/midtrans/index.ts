// Edge Function "midtrans": checkout di website littlesnoor + terima notifikasi pembayaran.
// Deploy: nama "midtrans", MATIKAN "Verify JWT".
// Secrets: MIDTRANS_SERVER_KEY (dari dashboard Midtrans), MIDTRANS_PRODUCTION ("true" kalau sudah live, selain itu sandbox).
// Midtrans > Settings > Payment > Notification URL:
//   https://bbldcyxwxwsqemycjgog.supabase.co/functions/v1/midtrans?a=notify
import { createClient } from "npm:@supabase/supabase-js@2";

const ORIGINS = ["https://littlesnoor.com", "https://www.littlesnoor.com", "http://localhost:8766"];
const cors = (o: string | null) => ({
  "Access-Control-Allow-Origin": o && ORIGINS.includes(o) ? o : ORIGINS[0],
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers": "content-type",
  "Content-Type": "application/json",
});
const sb = () => createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const KEY = () => Deno.env.get("MIDTRANS_SERVER_KEY") || "";
const PROD = () => Deno.env.get("MIDTRANS_PRODUCTION") === "true";

async function sha512(s: string) {
  const b = await crypto.subtle.digest("SHA-512", new TextEncoder().encode(s));
  return [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, "0")).join("");
}

async function checkout(req: Request, h: Record<string, string>) {
  const b = await req.json().catch(() => ({}));
  const email = String(b.email || "").trim().toLowerCase();
  const name = String(b.name || "").trim().slice(0, 60);
  if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email) || email.length > 120)
    return new Response(JSON.stringify({ error: "email" }), { status: 400, headers: h });
  const db = sb();
  const { data: it } = await db.from("checkout_items").select("*").eq("code", String(b.item || "")).eq("active", true).maybeSingle();
  if (!it) return new Response(JSON.stringify({ error: "item" }), { status: 400, headers: h });
  const order_id = "LN-" + Date.now().toString(36).toUpperCase() + "-" + crypto.randomUUID().slice(0, 6).toUpperCase();
  const { error: e1 } = await db.from("orders").insert({
    order_id, item: it.code, email, name: name || null, amount: it.price, products: it.products,
    page: String(b.page || "").slice(0, 30) || null, aff: null,
  });
  if (e1) { console.error(e1); return new Response(JSON.stringify({ error: "db" }), { status: 500, headers: h }); }
  const r = await fetch(`https://app${PROD() ? "" : ".sandbox"}.midtrans.com/snap/v1/transactions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json", Authorization: "Basic " + btoa(KEY() + ":") },
    body: JSON.stringify({
      transaction_details: { order_id, gross_amount: it.price },
      item_details: [{ id: it.code, price: it.price, quantity: 1, name: it.name.slice(0, 50) }],
      customer_details: { email, first_name: name || email.split("@")[0] },
    }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || !j.token) { console.error("snap", r.status, j); return new Response(JSON.stringify({ error: "snap" }), { status: 502, headers: h }); }
  return new Response(JSON.stringify({ token: j.token, order_id }), { headers: h });
}

async function notify(req: Request) {
  const n = await req.json().catch(() => null);
  if (!n || !n.order_id) return new Response("bad", { status: 400 });
  const sig = await sha512(String(n.order_id) + String(n.status_code) + String(n.gross_amount) + KEY());
  if (sig !== n.signature_key) return new Response("forbidden", { status: 403 });
  const { data, error } = await sb().rpc("midtrans_update", {
    p_order: String(n.order_id), p_status: String(n.transaction_status || ""), p_fraud: n.fraud_status ? String(n.fraud_status) : null,
    p_amount: String(n.gross_amount || ""), p_type: String(n.payment_type || ""), p_raw: n,
  });
  if (error) { console.error(error); return new Response("error", { status: 500 }); }
  console.log("midtrans", n.order_id, n.transaction_status, JSON.stringify(data));
  return new Response("ok");
}

Deno.serve(async (req) => {
  const h = cors(req.headers.get("origin"));
  if (req.method === "OPTIONS") return new Response(null, { headers: h });
  if (req.method !== "POST") return new Response("ok");
  if (!KEY()) return new Response(JSON.stringify({ error: "belum diatur" }), { status: 500, headers: h });
  const a = new URL(req.url).searchParams.get("a");
  if (a === "notify") return notify(req);
  if (a === "checkout") return checkout(req, h);
  return new Response("?", { status: 404 });
});
