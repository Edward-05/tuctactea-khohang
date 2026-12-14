-- 006: chốt ca doanh thu, thông báo đẩy (Web Push), báo cáo cuối ngày tự động.
-- Chạy được nhiều lần. Cần đã chạy 003 (pg_net) và 004 (view ton_kho).

-- ---------- 6a. Chốt ca: doanh thu mỗi ngày (nhập tay cho tới khi có Sapo) ----------
create table if not exists public.chot_ca (
  ngay          date primary key,
  tien_mat      numeric not null default 0 check (tien_mat >= 0),
  chuyen_khoan  numeric not null default 0 check (chuyen_khoan >= 0),
  khac          numeric not null default 0 check (khac >= 0),
  tong          numeric generated always as (tien_mat + chuyen_khoan + khac) stored,
  so_don        integer not null default 0 check (so_don >= 0),
  so_don_huy    integer not null default 0 check (so_don_huy >= 0),
  tien_huy      numeric not null default 0 check (tien_huy >= 0),
  ghi_chu       text,
  nguoi_tao     uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  tao_luc       timestamptz not null default now(),
  nguoi_sua     uuid references public.nguoi_dung(id) on delete set null,
  sua_luc       timestamptz
);

create or replace function public.kiem_chot_ca() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.nguoi_tao := auth.uid(); new.tao_luc := now(); new.nguoi_sua := null; new.sua_luc := null;
  else
    new.ngay := old.ngay; new.nguoi_tao := old.nguoi_tao; new.tao_luc := old.tao_luc;
    new.nguoi_sua := auth.uid(); new.sua_luc := now();
  end if;
  return new;
end $$;
drop trigger if exists kiem_chot_ca on public.chot_ca;
create trigger kiem_chot_ca before insert or update on public.chot_ca
  for each row execute function public.kiem_chot_ca();
drop trigger if exists nk_chot_ca on public.chot_ca;
create trigger nk_chot_ca after insert or update or delete on public.chot_ca
  for each row execute function public.ghi_nhat_ky();

alter table public.chot_ca enable row level security;
-- Chủ, quản lý, chỉ xem: xem mọi ngày. Nhân viên: chỉ xem ca mình nhập.
drop policy if exists cc_doc on public.chot_ca;
create policy cc_doc on public.chot_ca for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','xem') or (public.vai_tro() = 'nhan_vien' and nguoi_tao = auth.uid()));
drop policy if exists cc_them on public.chot_ca;
create policy cc_them on public.chot_ca for insert to authenticated
  with check (public.vai_tro() in ('chu','quan_ly','nhan_vien'));
-- Sửa: chủ / quản lý; nhân viên chỉ sửa ca mình nhập trong ngày hôm đó.
drop policy if exists cc_sua on public.chot_ca;
create policy cc_sua on public.chot_ca for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')
         or (public.vai_tro() = 'nhan_vien' and nguoi_tao = auth.uid() and ngay = (now() at time zone 'Asia/Ho_Chi_Minh')::date))
  with check (public.vai_tro() in ('chu','quan_ly','nhan_vien'));
drop policy if exists cc_xoa on public.chot_ca;
create policy cc_xoa on public.chot_ca for delete to authenticated using (public.vai_tro() = 'chu');
grant select, insert, update, delete on public.chot_ca to authenticated;
grant select on public.chot_ca to service_role;
do $$ begin
  begin alter publication supabase_realtime add table public.chot_ca; exception when duplicate_object then null; end;
end $$;

-- ---------- 6b. Thông báo đẩy: thiết bị đã bật thông báo ----------
create table if not exists public.push_sub (
  endpoint  text primary key,
  nguoi     uuid not null references public.nguoi_dung(id) on delete cascade,
  p256dh    text not null,
  auth      text not null,
  thiet_bi  text,
  tao_luc   timestamptz not null default now()
);
alter table public.push_sub enable row level security;
drop policy if exists ps_doc on public.push_sub;
create policy ps_doc on public.push_sub for select to authenticated using (nguoi = auth.uid());
revoke all on public.push_sub from anon;
grant select on public.push_sub to authenticated;
grant select, delete on public.push_sub to service_role;

-- Đăng ký / hủy thiết bị (máy dùng chung: thiết bị thuộc về người đăng nhập gần nhất).
create or replace function public.dang_ky_push(p_endpoint text, p_p256dh text, p_auth text, p_thiet_bi text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.vai_tro() not in ('chu','quan_ly','nhan_vien','xem') then
    raise exception 'Không có quyền';
  end if;
  if p_endpoint !~ '^https://' then raise exception 'endpoint không hợp lệ'; end if;
  insert into public.push_sub (endpoint, nguoi, p256dh, auth, thiet_bi)
  values (p_endpoint, auth.uid(), p_p256dh, p_auth, left(p_thiet_bi, 200))
  on conflict (endpoint) do update set nguoi = excluded.nguoi, p256dh = excluded.p256dh,
    auth = excluded.auth, thiet_bi = excluded.thiet_bi, tao_luc = now();
end $$;
create or replace function public.huy_push(p_endpoint text)
returns void language sql security definer set search_path = public as
$$ delete from public.push_sub where endpoint = p_endpoint and nguoi = auth.uid() $$;
revoke all on function public.dang_ky_push(text,text,text,text), public.huy_push(text) from public, anon;
grant execute on function public.dang_ky_push(text,text,text,text), public.huy_push(text) to authenticated;

-- Khóa VAPID: Edge Function tự tạo lần đầu và giữ ở đây; khóa riêng không ai đọc được ngoài service role.
create table if not exists public.push_khoa (
  id     int primary key default 1 check (id = 1),
  cong   text not null,      -- khóa công khai (applicationServerKey)
  rieng  jsonb not null      -- cặp khóa JWK
);
alter table public.push_khoa enable row level security;   -- không policy
revoke all on public.push_khoa from anon, authenticated;
grant select, insert on public.push_khoa to service_role;
create or replace function public.khoa_push() returns text
language sql stable security definer set search_path = public as $$ select cong from public.push_khoa where id = 1 $$;
revoke all on function public.khoa_push() from public, anon;
grant execute on function public.khoa_push() to authenticated;

-- ---------- 6c. Báo cáo cuối ngày ----------
create table if not exists public.bao_cao_da_gui (
  ngay  date primary key,
  luc   timestamptz not null default now()
);
alter table public.bao_cao_da_gui enable row level security;
revoke all on public.bao_cao_da_gui from anon, authenticated;
grant select, insert on public.bao_cao_da_gui to service_role;

grant select on public.ton_kho to service_role;

-- Hẹn giờ 22:00 giờ Việt Nam (15:00 UTC) mỗi ngày gọi Edge Function gửi báo cáo.
create extension if not exists pg_cron;
do $$ begin
  perform cron.unschedule('bao-cao-cuoi-ngay');
exception when others then null; end $$;
select cron.schedule('bao-cao-cuoi-ngay', '0 15 * * *', $cron$
  select net.http_post(
    url := 'https://lxdppumfdryaotdzvzhs.supabase.co/functions/v1/thong-bao',
    body := '{"bao_cao":"ngay"}'::jsonb,
    headers := '{"Content-Type":"application/json"}'::jsonb,
    timeout_milliseconds := 20000);
$cron$);
