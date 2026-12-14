-- 004: app tự tính tồn kho khi chưa có Sapo.
-- Tồn = số kiểm kê gần nhất (phiếu KK đã duyệt) + Nhập (NH) − Hư hỏng (HH) − Xuất dùng (XD) phát sinh sau đó.
-- Chỉ tính phiếu ĐÃ DUYỆT. Chạy được nhiều lần.

-- 4a. Thêm loại phiếu XD = Xuất dùng (lấy hàng ra pha chế / bán)
do $$ declare c text; begin
  select conname into c from pg_constraint
   where conrelid = 'public.phieu'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%loai%';
  if c is not null then execute format('alter table public.phieu drop constraint %I', c); end if;
end $$;
alter table public.phieu add constraint phieu_loai_check check (loai in ('NH','KK','HH','HD','XD','KH'));

-- 4b. Mức tối thiểu để báo "Sắp hết"
alter table public.hang add column if not exists muc_toi_thieu numeric check (muc_toi_thieu is null or muc_toi_thieu >= 0);

-- 4c. Bảng tính tồn (theo quyền của người xem)
create or replace view public.ton_kho with (security_invoker = on) as
with d as (
  select p.loai, p.ngay, p.gui_luc, upper(trim(x->>'ma')) as ma,
         case when x->>'sl' ~ '^-?[0-9]+(\.[0-9]+)?$' then (x->>'sl')::numeric else 0 end as sl
  from public.phieu p cross join lateral jsonb_array_elements(p.dong) x
  where p.trang_thai = 'ok' and p.loai in ('NH','KK','HH','XD') and coalesce(trim(x->>'ma'),'') <> ''
), kk as (
  select distinct on (ma) ma, ngay, gui_luc, sl from d where loai = 'KK' order by ma, ngay desc, gui_luc desc
), ps as (
  select d.ma,
         sum(case d.loai when 'NH' then d.sl else 0 end) as nhap,
         sum(case when d.loai in ('HH','XD') then d.sl else 0 end) as xuat,
         count(*) as so_dong
  from d left join kk on kk.ma = d.ma
  where d.loai <> 'KK' and (kk.ma is null or (d.ngay, d.gui_luc) > (kk.ngay, kk.gui_luc))
  group by d.ma
)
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
       end as trang_thai
from public.hang h
left join kk on kk.ma = h.ma
left join ps on ps.ma = h.ma;

grant select on public.ton_kho to authenticated;
revoke all on public.ton_kho from anon;
