-- 026: chốt 2 ca một ngày. Mỗi ca một dòng trong chot_ca_ca; chot_ca là tổng cả ngày,
-- tự cộng từ 2 ca (báo cáo email, doanh thu tháng/năm vẫn đọc chot_ca). Chạy được nhiều lần.
create table if not exists public.chot_ca_ca (
  ngay          date not null,
  ca            smallint not null check (ca in (1,2)),
  tien_mat      numeric not null default 0 check (tien_mat >= 0),
  chuyen_khoan  numeric not null default 0 check (chuyen_khoan >= 0),
  tien_the      numeric not null default 0 check (tien_the >= 0),
  grab          numeric not null default 0 check (grab >= 0),
  shopee        numeric not null default 0 check (shopee >= 0),
  app_khac      numeric not null default 0 check (app_khac >= 0),
  so_don_quan   integer not null default 0 check (so_don_quan >= 0),
  so_don_app    integer not null default 0 check (so_don_app >= 0),
  so_don_huy    integer not null default 0 check (so_don_huy >= 0),
  tien_huy      numeric not null default 0 check (tien_huy >= 0),
  tien_dau_ca   numeric check (tien_dau_ca >= 0),
  chi_ca        numeric check (chi_ca >= 0),
  tien_dem      numeric check (tien_dem >= 0),
  ghi_chu       text,
  tai_quan      numeric generated always as (tien_mat + chuyen_khoan + tien_the) stored,
  app           numeric generated always as (grab + shopee + app_khac) stored,
  tong          numeric generated always as (tien_mat + chuyen_khoan + tien_the + grab + shopee + app_khac) stored,
  so_don        integer generated always as (so_don_quan + so_don_app) stored,
  nguoi_tao     uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  tao_luc       timestamptz not null default now(),
  nguoi_sua     uuid references public.nguoi_dung(id) on delete set null,
  sua_luc       timestamptz,
  primary key (ngay, ca)
);
alter table public.chot_ca add column if not exists lech_ket numeric;

-- ngày đã chốt trước đây (một lần) thành ca 1
insert into public.chot_ca_ca (ngay, ca, tien_mat, chuyen_khoan, tien_the, grab, shopee, app_khac, so_don_quan, so_don_app,
  so_don_huy, tien_huy, tien_dau_ca, chi_ca, tien_dem, ghi_chu, nguoi_tao, tao_luc, nguoi_sua, sua_luc)
select ngay, 1, tien_mat, chuyen_khoan, tien_the, grab, shopee, app_khac, so_don_quan, so_don_app,
  so_don_huy, tien_huy, tien_dau_ca, chi_ca, tien_dem, ghi_chu, nguoi_tao, tao_luc, nguoi_sua, sua_luc
from public.chot_ca c where not exists (select 1 from public.chot_ca_ca x where x.ngay = c.ngay);

create or replace function public.kiem_chot_ca_ca() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.nguoi_tao := auth.uid(); new.tao_luc := now(); new.nguoi_sua := null; new.sua_luc := null;
  else
    new.ngay := old.ngay; new.ca := old.ca; new.nguoi_tao := old.nguoi_tao; new.tao_luc := old.tao_luc;
    new.nguoi_sua := auth.uid(); new.sua_luc := now();
  end if;
  return new;
end $$;
drop trigger if exists kiem_chot_ca_ca on public.chot_ca_ca;
create trigger kiem_chot_ca_ca before insert or update on public.chot_ca_ca
  for each row execute function public.kiem_chot_ca_ca();

create or replace function public.cong_chot_ca() returns trigger
language plpgsql security definer set search_path = public as $$
declare d date := coalesce(new.ngay, old.ngay);
begin
  perform pg_advisory_xact_lock(hashtext('chot_ca'), d - date '2000-01-01');
  if not exists (select 1 from chot_ca_ca where ngay = d) then
    delete from chot_ca where ngay = d;
    return null;
  end if;
  insert into chot_ca (ngay, tien_mat, chuyen_khoan, tien_the, grab, shopee, app_khac, so_don_quan, so_don_app, so_don_huy, tien_huy, lech_ket, ghi_chu)
  select d, sum(tien_mat), sum(chuyen_khoan), sum(tien_the), sum(grab), sum(shopee), sum(app_khac), sum(so_don_quan), sum(so_don_app),
    sum(so_don_huy), sum(tien_huy),
    sum(tien_dem - (coalesce(tien_dau_ca,0) + tien_mat - coalesce(chi_ca,0))),  -- chỉ cộng ca có đếm két
    string_agg('Ca ' || ca || ': ' || ghi_chu, '; ' order by ca)
  from chot_ca_ca where ngay = d
  on conflict (ngay) do update set tien_mat = excluded.tien_mat, chuyen_khoan = excluded.chuyen_khoan, tien_the = excluded.tien_the,
    grab = excluded.grab, shopee = excluded.shopee, app_khac = excluded.app_khac, so_don_quan = excluded.so_don_quan,
    so_don_app = excluded.so_don_app, so_don_huy = excluded.so_don_huy, tien_huy = excluded.tien_huy,
    lech_ket = excluded.lech_ket, ghi_chu = excluded.ghi_chu;
  return null;
end $$;
drop trigger if exists cong_chot_ca on public.chot_ca_ca;
create trigger cong_chot_ca after insert or update or delete on public.chot_ca_ca
  for each row execute function public.cong_chot_ca();

-- lịch sử thao tác ghi theo từng ca
drop trigger if exists nk_chot_ca on public.chot_ca;
drop trigger if exists nk_chot_ca_ca on public.chot_ca_ca;
create trigger nk_chot_ca_ca after insert or update or delete on public.chot_ca_ca
  for each row execute function public.ghi_nhat_ky();

alter table public.chot_ca_ca enable row level security;
drop policy if exists ccc_doc on public.chot_ca_ca;
create policy ccc_doc on public.chot_ca_ca for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','xem') or public.co_quyen('xem_dt')
         or (public.co_quyen('chot_ca') and nguoi_tao = auth.uid()));
drop policy if exists ccc_them on public.chot_ca_ca;
create policy ccc_them on public.chot_ca_ca for insert to authenticated
  with check (public.co_quyen('chot_ca'));
drop policy if exists ccc_sua on public.chot_ca_ca;
create policy ccc_sua on public.chot_ca_ca for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')
         or (public.co_quyen('chot_ca') and nguoi_tao = auth.uid() and ngay = (now() at time zone 'Asia/Ho_Chi_Minh')::date))
  with check (public.co_quyen('chot_ca'));
drop policy if exists ccc_xoa on public.chot_ca_ca;
create policy ccc_xoa on public.chot_ca_ca for delete to authenticated using (public.vai_tro() = 'chu');
revoke all on public.chot_ca_ca from anon;
grant select, insert, update, delete on public.chot_ca_ca to authenticated;
grant select on public.chot_ca_ca to service_role;

-- tổng ngày chỉ do hệ thống cộng; người dùng không ghi thẳng, và chỉ người được xem doanh thu mới đọc
drop policy if exists cc_them on public.chot_ca;
drop policy if exists cc_sua on public.chot_ca;
drop policy if exists cc_xoa on public.chot_ca;
drop policy if exists cc_doc on public.chot_ca;
create policy cc_doc on public.chot_ca for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','xem') or public.co_quyen('xem_dt'));
do $$ begin
  begin alter publication supabase_realtime add table public.chot_ca_ca; exception when duplicate_object then null; end;
end $$;
