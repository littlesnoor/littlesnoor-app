-- littlesnoor · CEK KEAMANAN (hanya membaca, tidak mengubah apa pun)
-- Jalankan di Supabase > SQL Editor, lalu klik "Export > Copy as CSV" (atau screenshot) dan kirim hasilnya.
with known(fn) as (values
  -- fungsi yang memang boleh dipanggil tanpa login
  ('buyer_status'),('order_status'),('send_feedback'),('save_push_sub'),('remove_push_sub')
)
select * from (
  -- 1. tabel tanpa RLS (siapa pun dengan kunci publik bisa membaca/menulis langsung)
  select 1 as urut, '⚠️ tabel tanpa RLS' as cek, c.relname as nama, '' as detail
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity
  union all
  -- 2. aturan RLS yang membuka tabel untuk anon / semua orang
  select 2, '⚠️ aturan RLS terbuka', tablename, policyname || ' · ' || cmd || ' · ' || array_to_string(roles, ',') || ' · ' || coalesce(qual, '') || ' ' || coalesce(with_check, '')
  from pg_policies where schemaname = 'public' and ('anon' = any(roles) or 'public' = any(roles) or coalesce(qual, '') = 'true')
  union all
  -- 3. fungsi yang bisa dipanggil tanpa login
  select 3, case when p.proname in (select fn from known) then 'ℹ️ fungsi publik (memang perlu)' else '⚠️ fungsi publik' end,
    p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')',
    case when p.prosecdef then 'security definer' else 'invoker' end
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'EXECUTE')
  union all
  -- 4. fungsi security definer tanpa search_path tetap
  select 4, '⚠️ definer tanpa search_path', p.proname, ''
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prosecdef and not exists (select 1 from unnest(coalesce(p.proconfig, '{}')) x where x like 'search_path=%')
  union all
  -- 5. bucket storage yang publik
  select 5, case when public then '⚠️ bucket publik' else 'ℹ️ bucket privat' end, id, '' from storage.buckets
  union all
  -- 6. isi fungsi yang dipanggil tanpa login + fungsi webhook (untuk diperiksa)
  select 6, '🔎 isi fungsi', p.proname, pg_get_functiondef(p.oid)
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and (p.proname in ('send_feedback','save_push_sub','remove_push_sub')
     or p.proname ~* '(lynk|webhook|hook|sale|buyer_add|add_buyer)') and p.proname not in ('gumroad_sale','hook_only_buyers')
  union all
  -- 7. jumlah admin
  select 7, 'ℹ️ admin', email, '' from admins
) t order by urut, cek, nama;
