-- 09. Konten per bahasa (Planner English)
-- Konten versi lain memakai id produk dengan akhiran bahasa, misalnya 'planner-2027-en'.
-- Kepemilikan tetap dihitung dari produk aslinya ('planner-2027-id'), jadi pembeli
-- otomatis bisa membuka versi Indonesia maupun English.
-- Isi konten English dimasukkan terpisah lewat SQL Editor (tidak disimpan di repo).
create or replace function public.my_content(p_device text, p_product text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e text := _my_email(); own text := regexp_replace(p_product, '-en$', '-id');
begin
  if auth.uid() is null
     or not exists (select 1 from devices where email = e and device_id = p_device)
     or not exists (select 1 from buyers where email = e and product = own) then
    return jsonb_build_object('ok', false, 'reason', 'no_access'); end if;
  return jsonb_build_object('ok', true, 'data', (select data from content where id = p_product));
end $$;
