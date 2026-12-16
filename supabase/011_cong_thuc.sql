-- 011: Món bán + công thức (định lượng), số ly bán mỗi ngày tự trừ kho, hộp đã khui.
-- Chạy được nhiều lần. Cần đã chạy 008 và 010.
--
-- Cách trừ kho khi bán:
--   số ly bán (ban_mon) × lượng mỗi ly trong công thức (cong_thuc.luong, tính theo đơn vị dùng của hàng)
--   ÷ quy đổi (hang.quy_doi: 1 đơn vị kho = bao nhiêu đơn vị dùng, vd 1 hộp = 380 g)
--   = số lượng trừ khỏi tồn kho, ghi như một dòng loại 'BAN' trong kho_dong.

-- 11a. Thông tin thêm cho mặt hàng
alter table public.hang add column if not exists dv_dung text;             -- đơn vị khi pha chế (g, ml...)
alter table public.hang add column if not exists quy_doi numeric check (quy_doi is null or quy_doi > 0); -- 1 đơn vị kho = ? đơn vị dùng
alter table public.hang add column if not exists dung_sau_khui int check (dung_sau_khui is null or dung_sau_khui between 0 and 365); -- số ngày dùng được sau khi khui

-- 11b. Món bán
create table if not exists public.mon (
  ma        text primary key check (ma ~ '^[A-Z0-9_-]+$'),
  ten       text not null,
  nhom      text,
  gia       numeric check (gia is null or gia >= 0),
  dang_ban  boolean not null default true,
  sua_luc   timestamptz not null default now()
);
create table if not exists public.cong_thuc (
  mon_ma   text not null references public.mon(ma) on update cascade on delete cascade,
  hang_ma  text not null references public.hang(ma) on update cascade,
  luong    numeric not null check (luong > 0),
  primary key (mon_ma, hang_ma)
);
-- Số ly bán mỗi ngày (nhập khi chốt ca, sau này lấy từ Sapo)
create table if not exists public.ban_mon (
  ngay    date not null,
  mon_ma  text not null references public.mon(ma) on update cascade,
  so_ly   integer not null check (so_ly >= 0),
  nguoi   uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now(),
  primary key (ngay, mon_ma)
);
create or replace function public.kiem_ban_mon() returns trigger
language plpgsql security definer set search_path = public as $$
begin new.nguoi := auth.uid(); new.luc := now(); return new; end $$;
drop trigger if exists kiem_ban_mon on public.ban_mon;
create trigger kiem_ban_mon before insert or update on public.ban_mon for each row execute function public.kiem_ban_mon();

-- 11c. Hộp / chai đã khui
create table if not exists public.hop_khui (
  id          uuid primary key default gen_random_uuid(),
  ma          text not null references public.hang(ma) on update cascade,
  khui_luc    timestamptz not null default now(),
  nguoi       uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  dung_tich   numeric check (dung_tich is null or dung_tich > 0),   -- theo đơn vị dùng
  han_dung    date,                                                -- dùng tới hết ngày này
  con_lai_ghi numeric check (con_lai_ghi is null or con_lai_ghi >= 0), -- số còn lại nhân viên cân/đo thực tế
  ghi_luc     timestamptz,
  trang_thai  text not null default 'mo' check (trang_thai in ('mo','het','bo')),
  xong_luc    timestamptz,
  nguoi_xong  uuid references public.nguoi_dung(id) on delete set null,
  ghi_chu     text
);
create or replace function public.kiem_hop_khui() returns trigger
language plpgsql security definer set search_path = public as $$
declare h public.hang;
begin
  if tg_op = 'INSERT' then
    select * into h from public.hang where ma = new.ma;
    new.nguoi := auth.uid(); new.khui_luc := now(); new.trang_thai := 'mo'; new.xong_luc := null; new.nguoi_xong := null;
    new.dung_tich := coalesce(new.dung_tich, h.quy_doi);
    if h.dung_sau_khui is not null then
      new.han_dung := (now() at time zone 'Asia/Ho_Chi_Minh')::date + h.dung_sau_khui;
    end if;
    if new.con_lai_ghi is not null then new.ghi_luc := now(); end if;
    return new;
  end if;
  if (new.ma, new.khui_luc, new.nguoi) is distinct from (old.ma, old.khui_luc, old.nguoi) then
    raise exception 'Không sửa được hàng / giờ khui. Ghi hộp mới nếu nhập nhầm.';
  end if;
  if new.con_lai_ghi is distinct from old.con_lai_ghi then new.ghi_luc := now(); end if;
  if new.trang_thai <> old.trang_thai then
    if new.trang_thai = 'mo' then new.xong_luc := null; new.nguoi_xong := null;
    else new.xong_luc := now(); new.nguoi_xong := auth.uid(); end if;
  end if;
  return new;
end $$;
drop trigger if exists kiem_hop_khui on public.hop_khui;
create trigger kiem_hop_khui before insert or update on public.hop_khui for each row execute function public.kiem_hop_khui();

-- 11d. Quyền
alter table public.mon enable row level security;
alter table public.cong_thuc enable row level security;
alter table public.ban_mon enable row level security;
alter table public.hop_khui enable row level security;
do $$ declare t text; begin
  foreach t in array array['mon','cong_thuc','ban_mon','hop_khui'] loop
    execute format('drop policy if exists %I on public.%I', t||'_doc', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.vai_tro() in (''chu'',''quan_ly'',''truong_ca'',''nhan_vien'',''xem''))', t||'_doc', t);
    execute format('drop policy if exists %I on public.%I', t||'_xoa', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.vai_tro() = ''chu'')', t||'_xoa', t);
  end loop;
  foreach t in array array['mon','cong_thuc'] loop
    execute format('drop policy if exists %I on public.%I', t||'_them', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.vai_tro() in (''chu'',''quan_ly''))', t||'_them', t);
    execute format('drop policy if exists %I on public.%I', t||'_sua', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.vai_tro() in (''chu'',''quan_ly'')) with check (public.vai_tro() in (''chu'',''quan_ly''))', t||'_sua', t);
  end loop;
end $$;
-- Sửa công thức (bỏ bớt nguyên liệu) là chỉnh món, quản lý cũng làm được
drop policy if exists cong_thuc_xoa on public.cong_thuc;
create policy cong_thuc_xoa on public.cong_thuc for delete to authenticated using (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists ban_mon_them on public.ban_mon;
create policy ban_mon_them on public.ban_mon for insert to authenticated with check (public.co_quyen('chot_ca'));
drop policy if exists ban_mon_sua on public.ban_mon;
create policy ban_mon_sua on public.ban_mon for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or (public.co_quyen('chot_ca') and ngay = (now() at time zone 'Asia/Ho_Chi_Minh')::date))
  with check (public.co_quyen('chot_ca'));
drop policy if exists hop_khui_them on public.hop_khui;
create policy hop_khui_them on public.hop_khui for insert to authenticated
  with check (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien'));
drop policy if exists hop_khui_sua on public.hop_khui;
create policy hop_khui_sua on public.hop_khui for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien'))
  with check (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien'));

grant select, insert, update, delete on public.mon, public.cong_thuc, public.ban_mon, public.hop_khui to authenticated;
grant select on public.mon, public.cong_thuc, public.ban_mon, public.hop_khui to service_role;
revoke all on public.mon, public.cong_thuc, public.ban_mon, public.hop_khui from anon;

do $$ declare t text; begin
  foreach t in array array['mon','cong_thuc','ban_mon','hop_khui'] loop
    execute format('drop trigger if exists %I on public.%I', 'nk_'||t, t);
    execute format('create trigger %I after insert or update or delete on public.%I for each row execute function public.ghi_nhat_ky()', 'nk_'||t, t);
    begin execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object or undefined_object then null; end;
  end loop;
end $$;

-- 11e. Dòng kho: thêm phần trừ kho do bán (loại BAN). Thời điểm = lúc nhập số ly,
--      nên phiếu kiểm kê làm SAU khi nhập số ly đã tính phần bán trong ngày (không trừ hai lần).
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
       c.hang_ma, round(sum(b.so_ly * c.luong / coalesce(h.quy_doi, 1)), 4), null::date
from public.ban_mon b
join public.cong_thuc c on c.mon_ma = b.mon_ma
join public.hang h on h.ma = c.hang_ma
where b.so_ly > 0
group by b.ngay, c.hang_ma;

-- Tồn kho hiện tại: bán ra trừ như xuất dùng. Thêm cột ban_sau_kk (đã gồm trong xuat_sau_kk).
create or replace view public.ton_kho with (security_invoker = on) as
with d as (select * from public.kho_dong),
kk as (select distinct on (ma) ma, ngay, gui_luc, sl from d where loai = 'KK' order by ma, ngay desc, gui_luc desc),
ps as (
  select d.ma,
         sum(case d.loai when 'NH' then d.sl else 0 end) as nhap,
         sum(case when d.loai in ('HH','XD','TR','BAN') then d.sl else 0 end) as xuat,
         sum(case d.loai when 'BAN' then d.sl else 0 end) as ban,
         count(*) as so_dong
  from d left join kk on kk.ma = d.ma
  where d.loai <> 'KK' and (kk.ma is null or (d.ngay, d.gui_luc) > (kk.ngay, kk.gui_luc))
  group by d.ma)
select h.ma, h.ten, h.nhom, h.dvt, h.muc_toi_thieu,
       kk.ngay as ngay_kiem_ke, kk.sl as sl_kiem_ke,
       coalesce(ps.nhap, 0) as nhap_sau_kk, coalesce(ps.xuat, 0) as xuat_sau_kk,
       coalesce(kk.sl, 0) + coalesce(ps.nhap, 0) - coalesce(ps.xuat, 0) as ton,
       case
         when kk.ma is null and ps.ma is null then 'chua'
         when coalesce(kk.sl, 0) + coalesce(ps.nhap, 0) - coalesce(ps.xuat, 0) <= 0 then 'het'
         when h.muc_toi_thieu is not null
              and coalesce(kk.sl, 0) + coalesce(ps.nhap, 0) - coalesce(ps.xuat, 0) <= h.muc_toi_thieu then 'sap_het'
         else 'con'
       end as trang_thai,
       coalesce(ps.ban, 0) as ban_sau_kk
from public.hang h
left join kk on kk.ma = h.ma
left join ps on ps.ma = h.ma;

-- Nhập - xuất - tồn: "dung" gồm cả phần bán ra; cột "ban" cho biết riêng phần bán.
drop function if exists public.nxt(date, date);
create function public.nxt(p_tu date, p_den date)
returns table (ma text, ten text, nhom text, dvt text, ton_dau numeric, nhap numeric, dung numeric, huy numeric, tra numeric,
               chenh_kk numeric, ton_cuoi numeric, ban numeric)
language sql stable set search_path = public as $$
  with dau as (select * from public.ton_tai(p_tu - 1)),
  cuoi as (select * from public.ton_tai(p_den)),
  ky as (
    select ma, sum(sl) filter (where loai = 'NH') as nhap, sum(sl) filter (where loai in ('XD','BAN')) as dung,
           sum(sl) filter (where loai = 'HH') as huy, sum(sl) filter (where loai = 'TR') as tra,
           sum(sl) filter (where loai = 'BAN') as ban, count(*) as n
    from public.kho_dong where ngay between p_tu and p_den group by ma)
  select h.ma, h.ten, h.nhom, h.dvt,
         coalesce(dau.ton, 0), coalesce(ky.nhap, 0), coalesce(ky.dung, 0), coalesce(ky.huy, 0), coalesce(ky.tra, 0),
         coalesce(cuoi.ton, 0) - (coalesce(dau.ton, 0) + coalesce(ky.nhap, 0) - coalesce(ky.dung, 0) - coalesce(ky.huy, 0) - coalesce(ky.tra, 0)),
         coalesce(cuoi.ton, 0), coalesce(ky.ban, 0)
  from public.hang h
  left join dau on dau.ma = h.ma left join cuoi on cuoi.ma = h.ma left join ky on ky.ma = h.ma
  where dau.ma is not null or cuoi.ma is not null or ky.ma is not null
  order by h.nhom, h.ma
$$;
revoke all on function public.nxt(date, date) from public, anon;
grant execute on function public.nxt(date, date) to authenticated, service_role;
