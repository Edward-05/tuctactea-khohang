-- 008: phiếu Trả hàng NCC (TR), hạn sử dụng trên phiếu nhập, nhập-xuất-tồn theo kỳ,
--      báo cáo tháng (7:00 ngày 1) và năm (7:00 ngày 1/1). Chạy được nhiều lần.

-- 8a. Loại phiếu TR = Trả hàng cho nhà cung cấp (giảm tồn)
do $$ declare c text; begin
  select conname into c from pg_constraint
   where conrelid = 'public.phieu'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%loai%';
  if c is not null then execute format('alter table public.phieu drop constraint %I', c); end if;
end $$;
alter table public.phieu add constraint phieu_loai_check check (loai in ('NH','KK','HH','HD','XD','TR','KH'));

-- Phiếu hủy / hư hỏng / trả hàng đều phải ghi lý do
create or replace function public.kiem_phieu() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro();
begin
  if tg_op = 'INSERT' then
    new.nguoi_gui := auth.uid(); new.gui_luc := now(); new.trang_thai := 'cho';
    new.nguoi_duyet := null; new.duyet_luc := null; new.ghi_chu_duyet := null;
    if new.loai in ('HD','HH','TR') and coalesce(trim(new.ghi_chu),'') = '' then
      raise exception 'Phiếu hủy / hư hỏng / trả hàng phải ghi lý do';
    end if;
    return new;
  end if;
  if (new.so, new.loai, new.ngay, new.ncc, new.ma_don, new.tien, new.dong, new.ghi_chu, new.nguoi_gui, new.gui_luc)
     is distinct from
     (old.so, old.loai, old.ngay, old.ncc, old.ma_don, old.tien, old.dong, old.ghi_chu, old.nguoi_gui, old.gui_luc) then
    raise exception 'Không được sửa nội dung phiếu đã gửi. Từ chối và gửi phiếu mới.';
  end if;
  if old.trang_thai <> 'cho' and r <> 'chu' then
    raise exception 'Phiếu đã được xử lý, chỉ chủ quán mới đổi lại được';
  end if;
  if old.nguoi_gui = auth.uid() and r <> 'chu' then
    raise exception 'Không tự duyệt phiếu của chính mình';
  end if;
  if new.trang_thai = 'tuchoi' and coalesce(trim(new.ghi_chu_duyet),'') = '' then
    raise exception 'Từ chối phải ghi lý do';
  end if;
  if new.trang_thai = 'cho' then
    new.nguoi_duyet := null; new.duyet_luc := null;
  else
    new.nguoi_duyet := auth.uid(); new.duyet_luc := now();
  end if;
  return new;
end $$;

-- 8b. Từng dòng hàng của phiếu đã duyệt (nguồn chung cho tồn kho, nhập-xuất-tồn, hạn dùng)
create or replace view public.kho_dong with (security_invoker = on) as
select p.id as phieu_id, p.so, p.loai, p.ngay, p.gui_luc, p.ncc,
       upper(trim(x->>'ma')) as ma,
       case when x->>'sl' ~ '^-?[0-9]+(\.[0-9]+)?$' then (x->>'sl')::numeric else 0 end as sl,
       case when x->>'hsd' ~ '^\d{4}-\d{2}-\d{2}$' then (x->>'hsd')::date end as hsd
from public.phieu p cross join lateral jsonb_array_elements(p.dong) x
where p.trang_thai = 'ok' and p.loai in ('NH','KK','HH','XD','TR') and coalesce(trim(x->>'ma'),'') <> '';
grant select on public.kho_dong to authenticated, service_role;
revoke all on public.kho_dong from anon;

-- Tồn cuối ngày p_ngay của từng mặt hàng = kiểm kê gần nhất tới hết ngày đó + nhập − (dùng, hủy, trả) sau kiểm kê
create or replace function public.ton_tai(p_ngay date)
returns table (ma text, ton numeric, co_ps boolean)
language sql stable set search_path = public as $$
  with d as (select * from public.kho_dong where ngay <= p_ngay),
  kk as (select distinct on (ma) ma, ngay, gui_luc, sl from d where loai = 'KK' order by ma, ngay desc, gui_luc desc),
  ps as (
    select d.ma, sum(case d.loai when 'NH' then d.sl else -d.sl end) as ps
    from d left join kk on kk.ma = d.ma
    where d.loai <> 'KK' and (kk.ma is null or (d.ngay, d.gui_luc) > (kk.ngay, kk.gui_luc))
    group by d.ma)
  select coalesce(kk.ma, ps.ma), coalesce(kk.sl, 0) + coalesce(ps.ps, 0), true
  from kk full join ps on ps.ma = kk.ma
$$;

-- Tồn kho hiện tại: TR cũng trừ tồn (cùng cột như trước để app không đổi)
create or replace view public.ton_kho with (security_invoker = on) as
with d as (select * from public.kho_dong),
kk as (select distinct on (ma) ma, ngay, gui_luc, sl from d where loai = 'KK' order by ma, ngay desc, gui_luc desc),
ps as (
  select d.ma,
         sum(case d.loai when 'NH' then d.sl else 0 end) as nhap,
         sum(case when d.loai in ('HH','XD','TR') then d.sl else 0 end) as xuat,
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
       end as trang_thai
from public.hang h
left join kk on kk.ma = h.ma
left join ps on ps.ma = h.ma;
grant select on public.ton_kho to authenticated, service_role;
revoke all on public.ton_kho from anon;

-- 8c. Nhập - xuất - tồn của một kỳ (ngày / tháng / năm)
-- chenh_kk = chênh lệch do kiểm kê trong kỳ (đếm thực tế khác sổ sách)
create or replace function public.nxt(p_tu date, p_den date)
returns table (ma text, ten text, nhom text, dvt text, ton_dau numeric, nhap numeric, dung numeric, huy numeric, tra numeric,
               chenh_kk numeric, ton_cuoi numeric)
language sql stable set search_path = public as $$
  with dau as (select * from public.ton_tai(p_tu - 1)),
  cuoi as (select * from public.ton_tai(p_den)),
  ky as (
    select ma, sum(sl) filter (where loai = 'NH') as nhap, sum(sl) filter (where loai = 'XD') as dung,
           sum(sl) filter (where loai = 'HH') as huy, sum(sl) filter (where loai = 'TR') as tra, count(*) as n
    from public.kho_dong where ngay between p_tu and p_den group by ma)
  select h.ma, h.ten, h.nhom, h.dvt,
         coalesce(dau.ton, 0), coalesce(ky.nhap, 0), coalesce(ky.dung, 0), coalesce(ky.huy, 0), coalesce(ky.tra, 0),
         coalesce(cuoi.ton, 0) - (coalesce(dau.ton, 0) + coalesce(ky.nhap, 0) - coalesce(ky.dung, 0) - coalesce(ky.huy, 0) - coalesce(ky.tra, 0)),
         coalesce(cuoi.ton, 0)
  from public.hang h
  left join dau on dau.ma = h.ma left join cuoi on cuoi.ma = h.ma left join ky on ky.ma = h.ma
  where dau.ma is not null or cuoi.ma is not null or ky.ma is not null
  order by h.nhom, h.ma
$$;
revoke all on function public.ton_tai(date), public.nxt(date, date) from public, anon;
grant execute on function public.ton_tai(date), public.nxt(date, date) to authenticated, service_role;

-- 8d. Hạn sử dụng theo lô nhập. Giả định dùng hàng cũ trước (nhập trước xuất trước):
-- số còn lại được tính dồn vào các lô nhập gần nhất.
create or replace view public.han_dung with (security_invoker = on) as
with lo as (
  select d.ma, d.so, d.ngay, d.gui_luc, d.ncc, d.sl, d.hsd, t.ton,
         coalesce(sum(d.sl) over (partition by d.ma order by d.ngay desc, d.gui_luc desc
                                  rows between unbounded preceding and 1 preceding), 0) as moi_hon
  from public.kho_dong d join public.ton_kho t on t.ma = d.ma
  where d.loai = 'NH'),
c as (
  select lo.*, greatest(0, least(lo.sl, lo.ton - lo.moi_hon)) as con_lai,
         lo.hsd - (now() at time zone 'Asia/Ho_Chi_Minh')::date as so_ngay
  from lo where lo.hsd is not null)
select c.ma, h.ten, h.nhom, h.dvt, c.so, c.ngay as ngay_nhap, c.ncc, c.sl as sl_nhap, c.con_lai, c.hsd, c.so_ngay,
       case when c.so_ngay < 0 then 'het_han' when c.so_ngay <= 3 then 'sap_het_han' else 'con_han' end as trang_thai
from c join public.hang h on h.ma = c.ma
where c.con_lai > 0
order by c.hsd, c.ma;
grant select on public.han_dung to authenticated, service_role;
revoke all on public.han_dung from anon;

-- 8e. Chống gửi trùng báo cáo tháng / năm (ky = 'T2026-12' hoặc 'N2026')
create table if not exists public.bao_cao_ky_da_gui (
  ky   text primary key,
  luc  timestamptz not null default now()
);
alter table public.bao_cao_ky_da_gui enable row level security;
revoke all on public.bao_cao_ky_da_gui from anon, authenticated;
grant select, insert, delete on public.bao_cao_ky_da_gui to service_role;
grant select on public.phieu, public.hang, public.chot_ca to service_role;

-- 8f. Lịch gửi: 00:00 UTC = 7:00 sáng giờ Việt Nam
do $$ begin perform cron.unschedule('bao-cao-thang'); exception when others then null; end $$;
do $$ begin perform cron.unschedule('bao-cao-nam'); exception when others then null; end $$;
select cron.schedule('bao-cao-thang', '0 0 1 * *', $cron$
  select net.http_post(
    url := 'https://lxdppumfdryaotdzvzhs.supabase.co/functions/v1/thong-bao',
    body := '{"bao_cao":"thang"}'::jsonb,
    headers := '{"Content-Type":"application/json"}'::jsonb,
    timeout_milliseconds := 60000);
$cron$);
select cron.schedule('bao-cao-nam', '10 0 1 1 *', $cron$
  select net.http_post(
    url := 'https://lxdppumfdryaotdzvzhs.supabase.co/functions/v1/thong-bao',
    body := '{"bao_cao":"nam"}'::jsonb,
    headers := '{"Content-Type":"application/json"}'::jsonb,
    timeout_milliseconds := 60000);
$cron$);
