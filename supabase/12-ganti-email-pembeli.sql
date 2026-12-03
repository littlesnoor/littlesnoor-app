-- littlesnoor · Ganti email pembeli (kalau pembeli salah ketik email saat checkout)
-- Aman dijalankan ulang. Jalankan di Supabase > SQL Editor.
-- Memindahkan semua produk (tabel buyers) dan pesan di aplikasi (messages) dari email lama ke email baru.
-- Perangkat yang terdaftar dengan email lama dilepas supaya email baru bisa langsung masuk.
-- Riwayat transaksi (orders, gumroad_sales) tidak diubah.
create or replace function public.admin_change_email(p_old text, p_new text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare o text := lower(trim(p_old)); n text := lower(trim(p_new)); moved jsonb; c int;
begin
  if auth.uid() is null or not exists (select 1 from admins where email = _my_email()) then
    return jsonb_build_object('ok', false, 'reason', 'not_admin');
  end if;
  if o = '' or n = '' or o = n then return jsonb_build_object('ok', false, 'reason', 'same'); end if;
  if n !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('ok', false, 'reason', 'invalid'); end if;
  if not exists (select 1 from buyers where lower(email) = o) then return jsonb_build_object('ok', false, 'reason', 'not_found'); end if;
  select coalesce(jsonb_agg(distinct product), '[]'::jsonb) into moved from buyers where lower(email) = o;
  -- pindahkan produk; kalau email baru sudah punya produk yang sama, baris lama cukup dihapus
  update buyers b set email = n where lower(b.email) = o
    and not exists (select 1 from buyers x where lower(x.email) = n and x.product = b.product);
  delete from buyers where lower(email) = o;
  get diagnostics c = row_count;
  if to_regclass('public.messages') is not null then
    execute 'update public.messages set email = $1 where lower(email) = $2' using n, o;
  end if;
  if to_regclass('public.devices') is not null then
    execute 'delete from public.devices where lower(email) = $1' using o;
  end if;
  return jsonb_build_object('ok', true, 'old', o, 'new', n, 'products', moved);
end $$;
revoke all on function public.admin_change_email(text, text) from public, anon;
grant execute on function public.admin_change_email(text, text) to authenticated;
