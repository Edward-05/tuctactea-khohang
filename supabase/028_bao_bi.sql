-- 028: bao bì đi kèm mỗi ly theo size (ly, nắp/màng, tem, ống hút, muỗng, giấy lót, túi): tính vào giá vốn và tự trừ kho.
-- Chạy được nhiều lần. Cần đã chạy 027.
do $$ begin
  if not exists (select 1 from information_schema.columns where table_schema='public' and table_name='mon' and column_name='co') then
    alter table public.mon add column co text check (co in ('M','L','XL'));
    -- món nước đang có: size theo tên, món một size là L; topping không kèm bao bì
    update public.mon set co = case when ten like '%(M)' then 'M' when ten like '%(XL)' then 'XL' else 'L' end
    where coalesce(nhom,'') <> 'Topping';
  end if;
end $$;

-- luong: lượng cho 1 ly, cùng đơn vị với công thức (cuộn thì là phần của 1 cuộn)
create table if not exists public.bao_bi (
  co      text not null check (co in ('M','L','XL')),
  hang_ma text not null references public.hang(ma) on update cascade on delete cascade,
  luong   numeric not null check (luong > 0),
  primary key (co, hang_ma)
);
alter table public.bao_bi enable row level security;
drop policy if exists bao_bi_doc on public.bao_bi;
create policy bao_bi_doc on public.bao_bi for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
revoke all on public.bao_bi from anon, authenticated;
grant select on public.bao_bi to authenticated, service_role;

create or replace function public.luu_bao_bi(p jsonb) returns void language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.vai_tro(), '') not in ('chu','quan_ly') then raise exception 'Chỉ chủ quán hoặc quản lý sửa được bao bì'; end if;
  delete from public.bao_bi where true;
  insert into public.bao_bi (co, hang_ma, luong)
  select q->>'co', q->>'hang_ma', (q->>'luong')::numeric from jsonb_array_elements(coalesce(p, '[]')) q;
end $$;
revoke all on function public.luu_bao_bi(jsonb) from public, anon;
grant execute on function public.luu_bao_bi(jsonb) to authenticated;

-- Số tạm tính để chủ quán sửa trong app. M, L dùng màng dập; XL nắp PET. Cuộn màng 2.500 ly, cuộn tem 400 ly,
-- ống hút lớn 2 g, túi đơn 4 g. Chỉ điền khi chưa có dòng nào.
insert into public.bao_bi (co, hang_ma, luong)
select v.co, v.ma, v.luong * coalesce(h.quy_doi, 1)
from (values
  ('M','NVL-074',1),('L','NVL-027',1),('XL','NVL-199',1),
  ('M','NVL-418',0.0004),('L','NVL-418',0.0004),('XL','NVL-200',1),
  ('M','NVL-054',0.0025),('L','NVL-054',0.0025),('XL','NVL-054',0.0025),
  ('M','NVL-037',2),('L','NVL-037',2),('XL','NVL-037',2),
  ('M','NVL-029',1),('L','NVL-029',1),('XL','NVL-029',1),
  ('M','NVL-110',1),('L','NVL-110',1),('XL','NVL-110',1),
  ('M','NVL-059',4),('L','NVL-059',4),('XL','NVL-059',4)) v(co, ma, luong)
join public.hang h on h.ma = v.ma
where not exists (select 1 from public.bao_bi);

-- giá nhập tham khảo (gồm VAT, theo đơn Lôi Phong) để có giá vốn trước khi nhận hàng
update public.hang h set gia_nhap = v.gia from (values
  ('NVL-074',853.2),('NVL-027',864),('NVL-199',1720.44),('NVL-418',297000),('NVL-200',351),('NVL-054',32400),
  ('NVL-037',85.32),('NVL-029',197.64),('NVL-110',97.2),('NVL-059',79.92)) v(ma, gia)
where h.ma = v.ma and h.gia_nhap is null;

create or replace view public.kho_dong with (security_invoker = on) as
select p.id as phieu_id, p.so, p.loai, p.ngay, p.gui_luc, p.ncc,
       upper(trim(x->>'ma')) as ma,
       case when x->>'sl' ~ '^-?[0-9]+(\.[0-9]+)?$' then (x->>'sl')::numeric else 0 end as sl,
       case when x->>'hsd' ~ '^\d{4}-\d{2}-\d{2}$' then (x->>'hsd')::date end as hsd
from public.phieu p cross join lateral jsonb_array_elements(p.dong) x
where p.trang_thai = 'ok' and p.loai in ('NH','KK','HH','XD','TR') and coalesce(trim(x->>'ma'),'') <> ''
union all
select null::uuid, null::text, 'BAN'::text, b.ngay,
       max(b.luc), null::text,
       h.ma, round(sum(b.so_ly * x.luong / coalesce(h.quy_doi, 1)), 4), null::date
from public.ban_mon b
join public.mon mn on mn.ma = b.mon_ma
cross join lateral (
  -- nguyên liệu theo công thức của ngày bán
  select c->>'hang_ma' as hang_ma, (c->>'luong')::numeric as luong
  from (select l.dong from public.cong_thuc_ls l where l.mon_ma = b.mon_ma
        order by (l.tu_ngay <= b.ngay) desc, abs(l.tu_ngay - b.ngay) limit 1) v
  cross join lateral jsonb_array_elements(v.dong) c
  union all
  -- bao bì mặc định theo size
  select bb.hang_ma, bb.luong from public.bao_bi bb where bb.co = mn.co) x
join public.hang h on h.ma = x.hang_ma
where b.so_ly > 0
group by b.ngay, h.ma;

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
  -- size để tính bao bì: chỉ đổi khi có gửi lên
  update public.mon m set co = nullif(q->>'co', ''), sua_luc = now()
  from jsonb_array_elements(coalesce(p_mon, '[]')) q
  where m.ma = q->>'ma' and q ? 'co' and m.co is distinct from nullif(q->>'co', '');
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
