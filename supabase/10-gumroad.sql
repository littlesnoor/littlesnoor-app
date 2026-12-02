-- 10. Pembeli dari Gumroad otomatis jadi user aplikasi (seperti Lynk)
-- Alur: Gumroad (Settings > Advanced > Ping) -> Edge Function "gumroad-ping" -> fungsi gumroad_sale() di bawah.
-- Produk Gumroad dicocokkan lewat tabel gumroad_products (permalink atau product_id Gumroad -> kode produk aplikasi).

create table if not exists public.gumroad_products(
  permalink text primary key,            -- permalink Gumroad (mis. 'muslimah-planner-2027') atau product_id
  products text[] not null,              -- kode produk aplikasi, mis. '{planner-2027-id}'
  note text);
create table if not exists public.gumroad_sales(
  sale_id text primary key, email text, permalink text, products text[],
  test boolean default false, refunded boolean default false, raw jsonb, at timestamptz default now());
alter table public.gumroad_products enable row level security;
alter table public.gumroad_sales enable row level security;

create or replace function public.gumroad_sale(p_email text, p_permalink text, p_product_id text,
  p_sale_id text, p_test boolean, p_refunded boolean, p_raw jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e text := lower(trim(coalesce(p_email,''))); pr text[]; x text; dflt int; added int := 0;
begin
  if e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('ok',false,'reason','email'); end if;
  select products into pr from gumroad_products
   where permalink in (coalesce(p_permalink,''), coalesce(p_product_id,'')) limit 1;
  insert into gumroad_sales(sale_id,email,permalink,products,test,refunded,raw)
    values (coalesce(nullif(p_sale_id,''),'tanpa-id-'||gen_random_uuid()), e, coalesce(nullif(p_permalink,''),p_product_id), pr,
            coalesce(p_test,false), coalesce(p_refunded,false), p_raw)
    on conflict (sale_id) do update set refunded = excluded.refunded, raw = excluded.raw;
  if pr is null then return jsonb_build_object('ok',false,'reason','unknown_product','permalink',p_permalink,'product_id',p_product_id); end if;
  if coalesce(p_refunded,false) then return jsonb_build_object('ok',true,'note','refund dicatat, akses tidak dicabut otomatis'); end if;
  select max_devices into dflt from buyers where max_devices is not null group by max_devices order by count(*) desc limit 1;
  foreach x in array pr loop
    if not exists (select 1 from buyers where email = e and product = x) then
      insert into buyers(email, product) values (e, x); added := added + 1;
    end if;
  end loop;
  update buyers set max_devices = coalesce(max_devices, dflt) where email = e and max_devices is null and dflt is not null;
  return jsonb_build_object('ok',true,'email',e,'products',pr,'added',added);
end $$;
revoke execute on function public.gumroad_sale(text,text,text,text,boolean,boolean,jsonb) from anon, authenticated, public;
grant execute on function public.gumroad_sale(text,text,text,text,boolean,boolean,jsonb) to service_role;

-- Produk Planner versi English di Gumroad (ganti permalink-nya sesuai link produk Gumroad):
-- insert into public.gumroad_products(permalink, products, note) values ('muslimah-planner-2027', '{planner-2027-id}', 'Planner English') on conflict (permalink) do update set products = excluded.products;
