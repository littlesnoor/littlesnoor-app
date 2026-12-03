-- 11. Checkout langsung di website (Midtrans). Harga & isi produk ditentukan di sini (server), bukan di website.
create table if not exists public.checkout_items(
  code text primary key, name text not null, price int not null check (price > 0),
  products text[] not null, active boolean default true);
create table if not exists public.orders(
  order_id text primary key, item text not null, email text not null, name text,
  amount int not null, products text[] not null, page text, aff text,
  status text not null default 'baru', pay_type text, raw jsonb,
  created_at timestamptz default now(), paid_at timestamptz);
alter table public.checkout_items enable row level security;
alter table public.orders enable row level security;

insert into public.checkout_items(code,name,price,products) values
 ('planner','Planner Muslimah 2027',29000,'{planner-2027-id}'),
 ('mulai-lagi','Mulai Lagi',29000,'{mulai-lagi-id}'),
 ('majelis','Catatan Majelis',29000,'{catatan-majelis-id}'),
 ('cukup','Cukup',25000,'{cukup-id}'),
 ('usaha','Catat Usaha',29000,'{catat-usaha-id}'),
 ('paket','Paket 5 produk littlesnoor',99000,'{planner-2027-id,mulai-lagi-id,catatan-majelis-id,cukup-id,catat-usaha-id}')
on conflict (code) do nothing;

-- dipanggil Edge Function "midtrans" (service role) setelah tanda tangan Midtrans dicek
create or replace function public.midtrans_update(p_order text, p_status text, p_fraud text,
  p_amount text, p_type text, p_raw jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare o orders; x text; dflt int; added int := 0; paid boolean;
begin
  select * into o from orders where order_id = p_order for update;
  if not found then return jsonb_build_object('ok',false,'reason','order tidak ada'); end if;
  paid := p_status = 'settlement' or (p_status = 'capture' and coalesce(p_fraud,'accept') = 'accept');
  if paid and round(coalesce(nullif(p_amount,''),'0')::numeric) <> o.amount then
    update orders set status = 'jumlah_beda', raw = p_raw where order_id = p_order;
    return jsonb_build_object('ok',false,'reason','jumlah beda');
  end if;
  if paid then
    if o.status <> 'lunas' then
      update orders set status = 'lunas', pay_type = p_type, raw = p_raw, paid_at = now() where order_id = p_order;
      select max_devices into dflt from buyers where max_devices is not null group by max_devices order by count(*) desc limit 1;
      foreach x in array o.products loop
        if not exists (select 1 from buyers where email = o.email and product = x) then
          insert into buyers(email, product) values (o.email, x); added := added + 1;
        end if;
      end loop;
      update buyers set max_devices = coalesce(max_devices, dflt) where email = o.email and max_devices is null and dflt is not null;
    end if;
  elsif o.status <> 'lunas' then
    update orders set status = p_status, pay_type = p_type, raw = p_raw where order_id = p_order;
  end if;
  return jsonb_build_object('ok',true,'paid',paid,'added',added);
end $$;
revoke execute on function public.midtrans_update(text,text,text,text,text,jsonb) from anon, authenticated, public;
grant execute on function public.midtrans_update(text,text,text,text,text,jsonb) to service_role;

-- untuk halaman website: cek status pesanan (tanpa data pribadi)
create or replace function public.order_status(p_order text) returns text
language sql security definer set search_path = public as $$ select status from orders where order_id = p_order $$;
grant execute on function public.order_status(text) to anon, authenticated;
