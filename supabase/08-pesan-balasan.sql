-- littlesnoor · pesan jadi percakapan (admin <-> user saling balas dalam satu pesan)
-- Aman dijalankan ulang. Butuh 06-pesan-pembeli.sql.
alter table public.messages add column if not exists thread_id bigint;
alter table public.messages add column if not exists sender text not null default 'admin';
create index if not exists messages_thread_idx on public.messages(thread_id);

-- isi satu percakapan (urut waktu)
create or replace function public._thread(p_root bigint) returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'sender', sender, 'body', body, 'at', created_at, 'read', read_at is not null) order by created_at), '[]'::jsonb)
  from messages where thread_id = p_root
$$;

-- user: daftar pesan + balasan di dalamnya
create or replace function public.my_messages() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'title', m.title, 'body', m.body, 'kind', m.kind, 'at', m.created_at,
      'last', coalesce((select max(created_at) from messages r where r.thread_id = m.id), m.created_at),
      'read', m.read_at is not null and not exists (select 1 from messages r where r.thread_id = m.id and r.sender = 'admin' and r.read_at is null),
      'thread', _thread(m.id))
    order by coalesce((select max(created_at) from messages r where r.thread_id = m.id), m.created_at) desc), '[]'::jsonb)
  from (select * from messages where email = _my_email() and auth.uid() is not null and thread_id is null order by created_at desc limit 50) m
$$;

-- user: tandai pesan (dan balasan admin di dalamnya) sudah dibaca
create or replace function public.read_message(p_id bigint) returns jsonb
language sql security definer set search_path = public as $$
  update messages set read_at = coalesce(read_at, now())
   where (id = p_id or (thread_id = p_id and sender = 'admin')) and email = _my_email() and auth.uid() is not null;
  select jsonb_build_object('ok', true);
$$;

-- user: membalas pesan
create or replace function public.user_reply_message(p_id bigint, p_body text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r messages%rowtype;
begin
  if auth.uid() is null then return jsonb_build_object('ok', false, 'reason', 'login'); end if;
  select * into r from messages where id = p_id and thread_id is null and email = _my_email();
  if not found then return jsonb_build_object('ok', false, 'reason', 'tidak_ada'); end if;
  if coalesce(trim(p_body), '') = '' then return jsonb_build_object('ok', false, 'reason', 'kosong'); end if;
  insert into messages(email, title, body, kind, thread_id, sender, read_at)
  values (r.email, r.title, left(p_body, 2000), 'balasan', r.id, 'user', now());
  -- tetap muncul di dashboard admin (bagian Masukan)
  insert into feedback(email, kind, message, context, done)
  values (r.email, 'balasan', left(p_body, 2000), 'balas pesan #' || r.id || ': ' || left(r.title, 120), false);
  return jsonb_build_object('ok', true);
end $$;

-- admin: lihat satu percakapan
create or replace function public.admin_thread(p_id bigint) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from admins where email = _my_email()) then
    return jsonb_build_object('ok', false, 'reason', 'not_admin'); end if;
  return (select jsonb_build_object('ok', true, 'id', id, 'email', email, 'title', title, 'body', body, 'at', created_at, 'read', read_at is not null, 'thread', _thread(id))
          from messages where id = p_id and thread_id is null);
end $$;

-- admin: membalas di dalam percakapan yang sama
create or replace function public.admin_reply_message(p_id bigint, p_body text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r messages%rowtype;
begin
  if auth.uid() is null or not exists (select 1 from admins where email = _my_email()) then
    return jsonb_build_object('ok', false, 'reason', 'not_admin'); end if;
  select * into r from messages where id = p_id and thread_id is null;
  if not found then return jsonb_build_object('ok', false, 'reason', 'tidak_ada'); end if;
  if coalesce(trim(p_body), '') = '' then return jsonb_build_object('ok', false, 'reason', 'kosong'); end if;
  insert into messages(email, title, body, kind, thread_id, sender)
  values (r.email, r.title, left(p_body, 4000), 'pesan', r.id, 'admin');
  return jsonb_build_object('ok', true);
end $$;

-- admin_messages: hanya pesan utama (bukan balasan)
create or replace function public.admin_messages(p_email text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not exists (select 1 from admins where email = _my_email()) then
    return '[]'::jsonb; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'title', title, 'at', created_at, 'read', read_at) order by created_at desc), '[]'::jsonb)
          from messages where email = lower(trim(p_email)) and thread_id is null);
end $$;

revoke execute on function public._thread(bigint) from anon, authenticated, public;
revoke execute on function public.user_reply_message(bigint, text), public.admin_thread(bigint), public.admin_reply_message(bigint, text) from anon, public;
grant execute on function public.user_reply_message(bigint, text), public.admin_thread(bigint), public.admin_reply_message(bigint, text),
  public.my_messages(), public.read_message(bigint), public.admin_messages(text) to authenticated;
select 'Pesan bisa saling balas ✓' as hasil;
