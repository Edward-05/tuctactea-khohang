-- =====================================================================
-- PHIẾU KHO TÚC TẮC TEA - cơ sở dữ liệu Supabase
-- Chạy 1 lần trong Supabase > SQL Editor > New query > dán toàn bộ > Run
-- Vai trò: chu (chủ quán), quan_ly, nhan_vien, xem (chỉ xem), moi (chờ cấp quyền)
-- Người đăng ký ĐẦU TIÊN tự động là "chu". Người sau mặc định "moi" (không thấy gì)
-- cho tới khi chủ cấp quyền trong tab Nhân sự.
-- =====================================================================

-- ---------- 1. Người dùng & vai trò ----------
create table if not exists public.nguoi_dung (
  id       uuid primary key references auth.users(id) on delete cascade,
  email    text,
  ten      text,
  vai_tro  text not null default 'moi' check (vai_tro in ('chu','quan_ly','nhan_vien','xem','moi')),
  tao_luc  timestamptz not null default now()
);

create or replace function public.vai_tro() returns text
language sql stable security definer set search_path = public as
$$ select vai_tro from public.nguoi_dung where id = auth.uid() $$;

create or replace function public.tao_nguoi_dung() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.nguoi_dung (id, email, ten, vai_tro)
  values (new.id, new.email,
          coalesce(nullif(new.raw_user_meta_data->>'ten',''), split_part(new.email,'@',1)),
          case when exists (select 1 from public.nguoi_dung where vai_tro = 'chu') then 'moi' else 'chu' end);
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.tao_nguoi_dung();

-- chỉ chủ đổi vai trò; không ai tự đổi vai trò của mình; luôn còn ít nhất 1 chủ
create or replace function public.kiem_nguoi_dung() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.id <> old.id or coalesce(new.email,'') <> coalesce(old.email,'') then
    raise exception 'Không được đổi id/email';
  end if;
  if new.vai_tro <> old.vai_tro then
    if public.vai_tro() is distinct from 'chu' then raise exception 'Chỉ chủ quán được đổi vai trò'; end if;
    if old.id = auth.uid() then raise exception 'Không tự đổi vai trò của chính mình'; end if;
  end if;
  return new;
end $$;
drop trigger if exists kiem_nguoi_dung on public.nguoi_dung;
create trigger kiem_nguoi_dung before update on public.nguoi_dung
  for each row execute function public.kiem_nguoi_dung();

alter table public.nguoi_dung enable row level security;
drop policy if exists nd_doc on public.nguoi_dung;
create policy nd_doc on public.nguoi_dung for select to authenticated
  using (id = auth.uid() or public.vai_tro() in ('chu','quan_ly','nhan_vien','xem'));
drop policy if exists nd_sua on public.nguoi_dung;
create policy nd_sua on public.nguoi_dung for update to authenticated
  using (public.vai_tro() = 'chu' or id = auth.uid())
  with check (public.vai_tro() = 'chu' or id = auth.uid());
drop policy if exists nd_xoa on public.nguoi_dung;
create policy nd_xoa on public.nguoi_dung for delete to authenticated
  using (public.vai_tro() = 'chu' and id <> auth.uid());

-- ---------- 2. Danh mục hàng ----------
create table if not exists public.hang (
  ma        text primary key check (ma ~ '^[A-Z0-9_-]+$'),
  ten       text not null,
  nhom      text not null check (nhom in ('NL','TP','BB','CC','TB','TPH')),
  dvt       text,
  ghi_chu   text,
  sua_luc   timestamptz not null default now()
);
alter table public.hang enable row level security;
drop policy if exists hang_doc on public.hang;
create policy hang_doc on public.hang for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','nhan_vien','xem'));
drop policy if exists hang_ghi on public.hang;
create policy hang_ghi on public.hang for all to authenticated
  using (public.vai_tro() in ('chu','quan_ly'))
  with check (public.vai_tro() in ('chu','quan_ly'));

-- ---------- 3. Phiếu ----------
-- loai: NH nhập hàng, KK kiểm kê, HH hư hỏng/hủy hàng, HD hủy đơn POS, KH khác
create table if not exists public.phieu (
  id             uuid primary key default gen_random_uuid(),
  so             text not null unique,
  loai           text not null check (loai in ('NH','KK','HH','HD','KH')),
  ngay           date not null default current_date,
  ncc            text,
  ma_don         text,
  tien           numeric not null default 0,
  dong           jsonb not null default '[]'::jsonb,
  ghi_chu        text,
  nguoi_gui      uuid not null default auth.uid() references public.nguoi_dung(id),
  gui_luc        timestamptz not null default now(),
  trang_thai     text not null default 'cho' check (trang_thai in ('cho','ok','tuchoi')),
  nguoi_duyet    uuid references public.nguoi_dung(id),
  duyet_luc      timestamptz,
  ghi_chu_duyet  text
);
create index if not exists phieu_ngay on public.phieu (ngay desc);
create index if not exists phieu_tt on public.phieu (trang_thai);

create or replace function public.kiem_phieu() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro();
begin
  if tg_op = 'INSERT' then
    new.nguoi_gui := auth.uid(); new.gui_luc := now(); new.trang_thai := 'cho';
    new.nguoi_duyet := null; new.duyet_luc := null; new.ghi_chu_duyet := null;
    if new.loai in ('HD','HH') and coalesce(trim(new.ghi_chu),'') = '' then
      raise exception 'Phiếu hủy / hư hỏng phải ghi lý do';
    end if;
    return new;
  end if;
  -- UPDATE: chỉ được duyệt, không sửa nội dung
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
drop trigger if exists kiem_phieu on public.phieu;
create trigger kiem_phieu before insert or update on public.phieu
  for each row execute function public.kiem_phieu();

alter table public.phieu enable row level security;
drop policy if exists phieu_doc on public.phieu;
create policy phieu_doc on public.phieu for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','nhan_vien','xem'));
drop policy if exists phieu_gui on public.phieu;
create policy phieu_gui on public.phieu for insert to authenticated
  with check (public.vai_tro() in ('chu','quan_ly','nhan_vien'));
drop policy if exists phieu_duyet on public.phieu;
create policy phieu_duyet on public.phieu for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly'))
  with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists phieu_rut on public.phieu;
create policy phieu_rut on public.phieu for delete to authenticated
  using ((nguoi_gui = auth.uid() and trang_thai = 'cho') or public.vai_tro() = 'chu');

-- ---------- 4. Nhật ký thay đổi (không ai sửa được) ----------
create table if not exists public.nhat_ky (
  id         bigint generated always as identity primary key,
  luc        timestamptz not null default now(),
  nguoi      uuid,
  bang       text not null,
  hanh_dong  text not null,
  ban_ghi    text,
  cu         jsonb,
  moi        jsonb
);
create or replace function public.ghi_nhat_ky() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.nhat_ky (nguoi, bang, hanh_dong, ban_ghi, cu, moi)
  values (auth.uid(), tg_table_name, tg_op,
          coalesce(to_jsonb(new)->>'so', to_jsonb(new)->>'ma', to_jsonb(new)->>'email',
                   to_jsonb(old)->>'so', to_jsonb(old)->>'ma', to_jsonb(old)->>'email'),
          case when tg_op <> 'INSERT' then to_jsonb(old) end,
          case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;
drop trigger if exists nk_phieu on public.phieu;
create trigger nk_phieu after insert or update or delete on public.phieu for each row execute function public.ghi_nhat_ky();
drop trigger if exists nk_hang on public.hang;
create trigger nk_hang after insert or update or delete on public.hang for each row execute function public.ghi_nhat_ky();
drop trigger if exists nk_nd on public.nguoi_dung;
create trigger nk_nd after update or delete on public.nguoi_dung for each row execute function public.ghi_nhat_ky();

alter table public.nhat_ky enable row level security;
drop policy if exists nk_doc on public.nhat_ky;
create policy nk_doc on public.nhat_ky for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly'));

-- ---------- 5. Cập nhật trực tiếp (realtime) ----------
do $$ begin
  begin alter publication supabase_realtime add table public.phieu; exception when duplicate_object then null; end;
  begin alter publication supabase_realtime add table public.hang;  exception when duplicate_object then null; end;
end $$;

-- ---------- 6. Quyền truy cập API (cần khi project tắt "Grant API access to new tables automatically") ----------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.nguoi_dung, public.hang, public.phieu to authenticated;
grant select on public.nhat_ky to authenticated;
grant execute on function public.vai_tro() to authenticated;
revoke all on public.nguoi_dung, public.hang, public.phieu, public.nhat_ky from anon;

-- ---------- 7. Email thật + OTP (bản riêng: supabase/002_email_otp.sql) ----------

-- 7a. Cột tên đăng nhập (không đổi khi người dùng thêm email thật)
alter table public.nguoi_dung add column if not exists ten_dang_nhap text;
create unique index if not exists nguoi_dung_tdn on public.nguoi_dung (ten_dang_nhap);
update public.nguoi_dung set ten_dang_nhap = split_part(email,'@',1)
  where ten_dang_nhap is null and email like '%@tuctactea.app';

-- 7b. Khi đăng ký: lưu tên đăng nhập
create or replace function public.tao_nguoi_dung() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.nguoi_dung (id, email, ten, vai_tro, ten_dang_nhap)
  values (new.id, new.email,
          coalesce(nullif(new.raw_user_meta_data->>'ten',''), split_part(new.email,'@',1)),
          case when exists (select 1 from public.nguoi_dung where vai_tro = 'chu') then 'moi' else 'chu' end,
          case when new.email like '%@tuctactea.app' then split_part(new.email,'@',1) end);
  return new;
end $$;

-- 7c. Khi email đăng nhập đổi (sau khi xác nhận mã): chép sang nguoi_dung
create or replace function public.dong_bo_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform set_config('kho.dong_bo_email', '1', true);
  update public.nguoi_dung set email = new.email where id = new.id;
  perform set_config('kho.dong_bo_email', '', true);
  return new;
end $$;
drop trigger if exists on_auth_user_email on auth.users;
create trigger on_auth_user_email after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function public.dong_bo_email();

-- 7d. Người dùng không tự sửa email / tên đăng nhập trong bảng (chỉ qua bước xác nhận mã)
create or replace function public.kiem_nguoi_dung() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.id <> old.id
     or coalesce(new.ten_dang_nhap,'') <> coalesce(old.ten_dang_nhap,'')
     or (coalesce(new.email,'') <> coalesce(old.email,'')
         and coalesce(current_setting('kho.dong_bo_email', true),'') <> '1') then
    raise exception 'Không được đổi id/email/tên đăng nhập';
  end if;
  if new.vai_tro <> old.vai_tro then
    if public.vai_tro() is distinct from 'chu' then raise exception 'Chỉ chủ quán được đổi vai trò'; end if;
    if old.id = auth.uid() then raise exception 'Không tự đổi vai trò của chính mình'; end if;
  end if;
  return new;
end $$;

-- 7e. Màn đăng nhập: tra email theo tên đăng nhập
create or replace function public.email_dang_nhap(p text) returns text
language sql stable security definer set search_path = public as $$
  select email from public.nguoi_dung where ten_dang_nhap = lower(trim(p)) limit 1
$$;
revoke all on function public.email_dang_nhap(text) from public;
grant execute on function public.email_dang_nhap(text) to anon, authenticated;

-- ===== 8. Quyền cho service_role (Edge Function thong-bao) =====
grant usage on schema public to service_role;
grant select on public.phieu, public.nguoi_dung, public.hang to service_role;
