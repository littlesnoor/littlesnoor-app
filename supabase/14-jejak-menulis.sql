-- littlesnoor · Jejak menulis untuk Traktiran (durasi, ketikan vs tempel, tanggal asli dari server)
-- Aman dijalankan ulang. Butuh 05 & 07 sudah terpasang.
-- Aplikasi hanya mengirim ANGKA (detik mengetik, jumlah ketukan, jumlah karakter ditempel), tidak pernah isi tulisan.
-- Tanggal diambil dari jam SERVER (WIB), jadi tidak bisa dipalsukan dengan mengganti tanggal HP.

create table if not exists public.writing_activity(
  user_id uuid not null references auth.users(id) on delete cascade,
  day date not null,
  sec int not null default 0,
  keys int not null default 0,
  pasted int not null default 0,
  last_at timestamptz,
  primary key (user_id, day)
);
alter table public.writing_activity enable row level security;
revoke all on public.writing_activity from anon, authenticated;

create or replace function public.log_writing(p_sec int, p_keys int, p_paste int) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare u uuid := auth.uid(); d date := (now() at time zone 'Asia/Jakarta')::date; r writing_activity; s int;
begin
  if u is null then return jsonb_build_object('ok', false, 'reason', 'auth'); end if;
  if not exists (select 1 from buyers where email = _my_email()) then return jsonb_build_object('ok', false, 'reason', 'not_buyer'); end if;
  s := greatest(0, least(coalesce(p_sec, 0), 180));
  select * into r from writing_activity where user_id = u and day = d for update;
  if found then
    if r.last_at > now() - interval '20 seconds' then return jsonb_build_object('ok', false, 'reason', 'too_fast'); end if;
    -- detik mengetik tidak boleh lebih dari waktu nyata sejak kiriman sebelumnya
    s := least(s, greatest(0, extract(epoch from now() - r.last_at)::int));
    update writing_activity set sec = least(21600, sec + s),
      keys = least(200000, keys + greatest(0, least(coalesce(p_keys, 0), 5000))),
      pasted = least(500000, pasted + greatest(0, least(coalesce(p_paste, 0), 50000))),
      last_at = now()
    where user_id = u and day = d;
  else
    insert into writing_activity(user_id, day, sec, keys, pasted, last_at)
    values (u, d, s, greatest(0, least(coalesce(p_keys, 0), 5000)), greatest(0, least(coalesce(p_paste, 0), 50000)), now());
  end if;
  return jsonb_build_object('ok', true);
end $$;
revoke execute on function public.log_writing(int, int, int) from anon, public;
grant execute on function public.log_writing(int, int, int) to authenticated;

create or replace function public.admin_traktiran(p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  today date := (now() at time zone 'Asia/Jakarta')::date;
  m0 date := date_trunc('month', coalesce(p_month, (now() at time zone 'Asia/Jakarta')::date))::date;
  m1 date;
begin
  if auth.uid() is null or not exists (select 1 from admins where email = _my_email()) then
    return jsonb_build_object('ok', false, 'reason', 'not_admin');
  end if;
  m1 := least((m0 + interval '1 month' - interval '1 day')::date, today);
  return jsonb_build_object('ok', true, 'month', m0, 'until', m1, 'today', today, 'list', (
    with akun as (
      select u.id, lower(u.email) as email from auth.users u
      where exists (select 1 from user_data ud where ud.user_id = u.id)
    ), hari as (   -- semua hari mengisi (semua aplikasi), dalam bulan terpilih
      select distinct a.id, x.dt
      from akun a join user_data ud on ud.user_id = a.id
      cross join lateral _dates(ud.k, ud.data) x(dt)
      where x.dt between m0 and m1
    ), runs as (
      select id, count(*)::int as n from (
        select id, dt, dt - (row_number() over (partition by id order by dt))::int as g from hari) z
      group by id, g
    ), teks as (
      select a.id, x.dt, x.t
      from akun a join user_data ud on ud.user_id = a.id
      cross join lateral _day_texts(ud.k, ud.data) x
      where x.dt between m0 and m1 and x.t is not null and x.t <> ''
    ), tangan as (  -- tiap token tulisan tangan = 50 kata
      select id, dt, sum((length(t) - length(replace(t, '〔✍️ tulisan tangan #', ''))) / length('〔✍️ tulisan tangan #'))::int * 50 as n
      from teks group by id, dt
    ), kata as (    -- kata unik per hari
      select id, dt, count(distinct w)::int as n from (
        select id, dt, regexp_replace(w, '[^[:alnum:]]', '', 'g') as w
        from teks cross join lateral regexp_split_to_table(
          lower(regexp_replace(t, '〔✍️ tulisan tangan #[^〕]*〕', ' ', 'g')), '\s+') w
      ) z where w ~ '[[:alpha:]]' and length(w) between 2 and 30
      group by id, dt
    ), perhari as (
      select coalesce(k.id, h.id) as id, least(300, coalesce(k.n, 0) + coalesce(h.n, 0)) as n
      from kata k full join tangan h on h.id = k.id and h.dt = k.dt
    ), hk as (      -- hari yang benar-benar ada tulisannya (bukan hanya transaksi Cukup/Catat Usaha)
      select distinct id, dt from kata where n > 0
      union select distinct id, dt from tangan where n > 0
    ), mulai as (    -- jejak menulis baru tercatat sejak tanggal ini
      select coalesce(min(day), today + 1) as d0 from writing_activity
    ), jejak as (
      select w.user_id as id, sum(w.sec)::int as sec, sum(w.keys)::int as ketik, sum(w.pasted)::int as tempel,
        count(*) filter (where w.sec >= 60)::int as hari_jejak
      from writing_activity w where w.day between m0 and m1 group by w.user_id
    ), hasil as (
      select a.email,
        (select count(*) from hari h where h.id = a.id)::int as hari,
        (select count(*) from hk where hk.id = a.id)::int as hari_tulis,
        coalesce((select sum(n) from perhari p where p.id = a.id), 0)::int as kata,
        coalesce((select max(n) from runs r where r.id = a.id), 0)::int as terpanjang,
        coalesce(j.sec, 0) / 60 as menit,
        coalesce(j.ketik, 0) as ketik, coalesce(j.tempel, 0) as tempel, coalesce(j.hari_jejak, 0) as hari_jejak,
        -- hari bertulisan yang tanggalnya tidak punya jejak mengetik di hari itu (mis. diisi mundur)
        (select count(*) from hk where hk.id = a.id and hk.dt >= (select d0 from mulai)
           and not exists (select 1 from writing_activity w where w.user_id = a.id and w.day between hk.dt - 1 and hk.dt + 1))::int as hari_tanpa_jejak, -- ±1 hari untuk beda zona waktu
        (select d0 from mulai) as jejak_mulai
      from akun a left join jejak j on j.id = a.id
    )
    select coalesce(jsonb_agg(to_jsonb(hasil) order by hari desc, kata desc, terpanjang desc), '[]'::jsonb)
    from hasil where hari > 0
  ));
end $$;

revoke execute on function public.admin_traktiran(date) from anon, public;
grant execute on function public.admin_traktiran(date) to authenticated;
select 'Jejak menulis siap ✓' as hasil;
