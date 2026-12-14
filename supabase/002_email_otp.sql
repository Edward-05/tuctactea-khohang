-- 002: tên đăng nhập cố định + email thật + đăng nhập bằng mã OTP
-- Chạy được nhiều lần. Đã gộp vào cuối schema.sql (mục 7).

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
