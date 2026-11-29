-- littlesnoor · Kandidat Traktiran: jumlah hari menulis + jumlah kata (tanpa membaca isi)
-- Server hanya MENGHITUNG kata; yang dikirim ke dashboard cuma angkanya.
-- Aturan:
--   * Kata = kata berbeda (unik) per hari, jadi "asdf asdf asdf" dihitung 1.
--   * Maksimal 300 kata dihitung per hari, supaya menempel teks panjang sekali tidak langsung menang.
--   * 1 halaman tulisan tangan = 50 kata.
--   * Sumber kata: jurnal Planner (per tanggal), catatan Catatan Majelis (tanggal catatan),
--     jawaban Mulai Lagi (tanggal hari itu diselesaikan).
-- Urutan: hari menulis bulan itu -> jumlah kata -> hari berturut-turut terpanjang bulan itu.
-- Aman dijalankan ulang. Butuh 05-reward-istiqamah.sql sudah terpasang (_dates, _try_date).

-- semua teks bebas di dalam satu isian (tanpa kolom teknis)
create or replace function public._texts(x jsonb) returns setof text
language sql immutable set search_path = public as $$
  select v #>> '{}' from jsonb_path_query(
    case when jsonb_typeof(x) = 'object'
      then x - 'id' - 'tgl' - 'type' - 'paper' - 'ink' - 'lines' - 'mode' - 'feel' - 'mood'
             - 'folder' - 'fav' - 'pin' - 'at' - 'upd' - 'created' - 'updated' - 'done'
      else x end,
    'strict $.** ? (@.type() == "string")') v
$$;

-- (tanggal, teks) dari satu baris data aplikasi
create or replace function public._day_texts(k text, d jsonb) returns table(dt date, t text)
language sql immutable set search_path = public as $$
  -- Planner: jur["YYYY-MM-DD"]
  select _try_date(e.key), tx
    from jsonb_each(case when k = 'planner.v1' and jsonb_typeof(d->'jur') = 'object' then d->'jur' else '{}'::jsonb end) e
    cross join lateral _texts(e.value) tx
  union all
  -- Catatan Majelis: notes[].tgl
  select _try_date(n->>'tgl'), tx
    from jsonb_array_elements(case when k = 'majelis.v1' and jsonb_typeof(d->'notes') = 'array' then d->'notes' else '[]'::jsonb end) n
    cross join lateral _texts(n) tx
  union all
  -- Mulai Lagi: ans["dN"], tanggalnya dari doneAt["N"]
  select _try_date(d->'doneAt'->>substr(a.key, 2)), tx
    from jsonb_each(case when k = 'mulailagi.v1' and jsonb_typeof(d->'ans') = 'object' then d->'ans' else '{}'::jsonb end) a
    cross join lateral _texts(a.value) tx
    where a.key ~ '^d\d+$' and jsonb_typeof(d->'doneAt') = 'object'
$$;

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
    ), hasil as (
      select a.email,
        (select count(*) from hari h where h.id = a.id)::int as hari,
        coalesce((select sum(n) from perhari p where p.id = a.id), 0)::int as kata,
        coalesce((select max(n) from runs r where r.id = a.id), 0)::int as terpanjang
      from akun a
    )
    select coalesce(jsonb_agg(to_jsonb(hasil) order by hari desc, kata desc, terpanjang desc), '[]'::jsonb)
    from hasil where hari > 0
  ));
end $$;

revoke execute on function public.admin_traktiran(date) from anon, public;
grant execute on function public.admin_traktiran(date) to authenticated;
revoke execute on function public._texts(jsonb), public._day_texts(text, jsonb) from anon, authenticated, public;
select 'Kandidat Traktiran (hari + kata) siap ✓' as hasil;
