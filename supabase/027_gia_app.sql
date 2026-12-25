-- 027: thêm giá bán trên các sàn AppFood cho mỗi món (cột gia là giá tại quán). Chạy được nhiều lần. Cần đã chạy 014.
alter table public.mon add column if not exists gia_app numeric check (gia_app is null or gia_app >= 0);

create or replace function public.luu_menu(p_mon jsonb default '[]', p_ct jsonb default '[]', p_qd jsonb default '[]', p_ca_cu boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; nay date := (now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  if coalesce(public.vai_tro(), '') not in ('chu','quan_ly') then raise exception 'Chỉ chủ quán hoặc quản lý sửa được menu'; end if;
  update public.hang h set quy_doi = (q->>'quy_doi')::numeric, dv_dung = q->>'dv_dung', sua_luc = now()
  from jsonb_array_elements(coalesce(p_qd, '[]')) q where h.ma = q->>'ma';
  insert into public.mon as m (ma, ten, nhom, gia, dang_ban, sua_luc)
  select q->>'ma', q->>'ten', nullif(trim(q->>'nhom'), ''), (q->>'gia')::numeric, coalesce((q->>'dang_ban')::boolean, true), now()
  from jsonb_array_elements(coalesce(p_mon, '[]')) q
  on conflict (ma) do update set ten = excluded.ten, nhom = excluded.nhom, gia = excluded.gia, dang_ban = excluded.dang_ban, sua_luc = now()
  where (m.ten, m.nhom, m.gia, m.dang_ban) is distinct from (excluded.ten, excluded.nhom, excluded.gia, excluded.dang_ban);
  -- giá AppFood: chỉ đổi khi có gửi lên, để bản app cũ không xóa mất
  update public.mon m set gia_app = (q->>'gia_app')::numeric, sua_luc = now()
  from jsonb_array_elements(coalesce(p_mon, '[]')) q
  where m.ma = q->>'ma' and q ? 'gia_app' and m.gia_app is distinct from (q->>'gia_app')::numeric;
  for x in select * from jsonb_array_elements(coalesce(p_ct, '[]')) loop
    delete from public.cong_thuc c where c.mon_ma = x->>'mon_ma'
      and not exists (select 1 from jsonb_array_elements(x->'dong') d where d->>'hang_ma' = c.hang_ma);
    insert into public.cong_thuc as c (mon_ma, hang_ma, luong)
    select x->>'mon_ma', d->>'hang_ma', (d->>'luong')::numeric from jsonb_array_elements(x->'dong') d
    on conflict (mon_ma, hang_ma) do update set luong = excluded.luong where c.luong is distinct from excluded.luong;
    if p_ca_cu then
      insert into public.cong_thuc_ls (mon_ma, tu_ngay, dong, nguoi)
      select x->>'mon_ma', nay, coalesce(jsonb_agg(jsonb_build_object('hang_ma', c.hang_ma, 'luong', c.luong) order by c.hang_ma), '[]'::jsonb), auth.uid()
      from public.cong_thuc c where c.mon_ma = x->>'mon_ma'
      on conflict (mon_ma, tu_ngay) do update set dong = excluded.dong;
      delete from public.cong_thuc_ls where mon_ma = x->>'mon_ma' and tu_ngay < nay;
    end if;
  end loop;
end $$;
revoke all on function public.luu_menu(jsonb, jsonb, jsonb, boolean) from public, anon;
grant execute on function public.luu_menu(jsonb, jsonb, jsonb, boolean) to authenticated;
