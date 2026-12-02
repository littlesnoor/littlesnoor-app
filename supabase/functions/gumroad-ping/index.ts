// Edge Function: menerima "Ping" dari Gumroad setiap ada penjualan, lalu mendaftarkan email pembeli sebagai user aplikasi.
// Pasang di Supabase: Edge Functions > Deploy a new function > nama "gumroad-ping", MATIKAN "Verify JWT" (Gumroad tidak mengirim JWT).
// Secret: GUMROAD_PING_KEY = kata acak panjang. URL Ping di Gumroad:
//   https://bbldcyxwxwsqemycjgog.supabase.co/functions/v1/gumroad-ping?key=<GUMROAD_PING_KEY>
import { createClient } from "npm:@supabase/supabase-js@2";

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("ok", { status: 200 });
  const url = new URL(req.url);
  const key = Deno.env.get("GUMROAD_PING_KEY") || "";
  if (!key || url.searchParams.get("key") !== key) return new Response("forbidden", { status: 403 });

  let f: Record<string, string> = {};
  const ct = req.headers.get("content-type") || "";
  try {
    if (ct.includes("application/json")) f = await req.json();
    else { const fd = await req.formData(); fd.forEach((v, k) => { f[k] = String(v); }); }
  } catch (_) { return new Response("bad request", { status: 400 }); }

  const sellerOk = !Deno.env.get("GUMROAD_SELLER_ID") || f.seller_id === Deno.env.get("GUMROAD_SELLER_ID");
  if (!sellerOk) return new Response("forbidden", { status: 403 });

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data, error } = await sb.rpc("gumroad_sale", {
    p_email: f.email || f.purchaser_email || "",
    p_permalink: f.product_permalink || f.permalink || "",
    p_product_id: f.product_id || "",
    p_sale_id: f.sale_id || "",
    p_test: String(f.test) === "true",
    p_refunded: String(f.refunded) === "true",
    p_raw: f,
  });
  if (error) { console.error("gumroad_sale", error); return new Response("error", { status: 500 }); }
  console.log("gumroad", JSON.stringify(data));
  return new Response(JSON.stringify(data), { status: 200, headers: { "Content-Type": "application/json" } });
});
