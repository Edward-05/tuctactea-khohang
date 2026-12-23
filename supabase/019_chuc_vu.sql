-- 019: Chức vụ do chủ quán tự đặt (thêm, sửa, xóa). Mỗi chức vụ dựa trên một mức quyền có sẵn
-- (quản lý, trưởng ca, nhân viên, chỉ xem) nên các luật bảo mật cũ giữ nguyên. Chạy lại nhiều lần được.

create table if not exists public.chuc_vu (
  id      uuid primary key default gen_random_uuid(),
  ten     text not null check (length(btrim(ten)) between 1 and 40),
  cap     text not null check (cap in ('quan_ly','truong_ca','nhan_vien','xem')),
  quyen   text[] not null default '{}',
  mo_ta   text check (mo_ta is null or length(mo_ta) <= 200),
  tao_luc timestamptz not null default now()
);
create unique index if not exists chuc_vu_ten on public.chuc_vu (lower(btrim(ten)));
alter table public.nguoi_dung add column if not exists chuc_vu uuid references public.chuc_vu(id) on delete set null;

alter table public.chuc_vu enable row level security;
drop policy if exists cv_doc on public.chuc_vu;
create policy cv_doc on public.chuc_vu for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists cv_ghi on public.chuc_vu;
create policy cv_ghi on public.chuc_vu for all to authenticated
  using (public.vai_tro() = 'chu') with check (public.vai_tro() = 'chu');
revoke all on public.chuc_vu from anon, authenticated;
grant select, insert, update, delete on public.chuc_vu to authenticated;

create or replace function public.kiem_chuc_vu() returns trigger
language plpgsql set search_path = public as $$
begin
  new.ten := btrim(new.ten);
  new.quyen := case
    when new.cap = 'truong_ca' then array(select distinct x from unnest(new.quyen) x
      where x in ('NH','XD','KK','HH','HD','TR','DH','KH','chot_ca','xem_dt','duyet'))
    when new.cap = 'nhan_vien' then array(select distinct x from unnest(new.quyen) x
      where x in ('NH','XD','KK','HH','HD','TR','DH','KH','chot_ca','xem_dt'))
    else '{}'::text[] end;
  return new;
end $$;
drop trigger if exists kiem_chuc_vu on public.chuc_vu;
create trigger kiem_chuc_vu before insert or update on public.chuc_vu
  for each row execute function public.kiem_chuc_vu();

-- Gán chức vụ thì vai trò và quyền đi theo. Tên "ap_..." để chạy trước kiem_nguoi_dung,
-- nhờ vậy các giới hạn cũ (không tự đổi quyền, quản lý không cấp quyền quản lý) vẫn áp dụng.
create or replace function public.ap_chuc_vu() returns trigger
language plpgsql security definer set search_path = public as $$
declare c public.chuc_vu; r text := public.vai_tro();
begin
  if new.chuc_vu is distinct from old.chuc_vu and new.chuc_vu is null
     and auth.uid() is not null and old.id = auth.uid() then
    raise exception 'Không tự đổi chức vụ của chính mình';
  end if;
  if new.chuc_vu is distinct from old.chuc_vu and new.chuc_vu is not null then
    if auth.uid() is not null and coalesce(auth.role(),'') <> 'service_role' then
      if r is null or r not in ('chu','quan_ly') then raise exception 'Chỉ chủ quán hoặc quản lý được đổi chức vụ'; end if;
      if old.id = auth.uid() then raise exception 'Không tự đổi chức vụ của chính mình'; end if;
    end if;
    if old.vai_tro = 'chu' then raise exception 'Chủ quán không gán chức vụ khác'; end if;
    select * into c from public.chuc_vu where id = new.chuc_vu;
    if found then new.vai_tro := c.cap; new.quyen := c.quyen; end if;
  elsif new.chuc_vu is not null and new.vai_tro is distinct from old.vai_tro then
    if not exists (select 1 from public.chuc_vu where id = new.chuc_vu and cap = new.vai_tro) then
      new.chuc_vu := null;
    end if;
  end if;
  return new;
end $$;
drop trigger if exists ap_chuc_vu on public.nguoi_dung;
create trigger ap_chuc_vu before update on public.nguoi_dung
  for each row execute function public.ap_chuc_vu();

-- Sửa mức quyền của chức vụ thì những người đang giữ chức vụ đó đổi theo.
create or replace function public.lan_chuc_vu() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.cap is distinct from old.cap or new.quyen is distinct from old.quyen then
    update public.nguoi_dung set vai_tro = new.cap, quyen = new.quyen
      where chuc_vu = new.id and vai_tro <> 'chu';
  end if;
  return new;
end $$;
drop trigger if exists lan_chuc_vu on public.chuc_vu;
create trigger lan_chuc_vu after update on public.chuc_vu
  for each row execute function public.lan_chuc_vu();

-- Bốn chức vụ sẵn có (chỉ tạo khi bảng còn trống), gắn cho tài khoản đang dùng
do $$ begin
  if not exists (select 1 from public.chuc_vu) then
    insert into public.chuc_vu (ten, cap, quyen) values
      ('Quản lý', 'quan_ly', '{}'),
      ('Trưởng ca', 'truong_ca', array['NH','XD','KK','HH','HD','TR','DH','KH','chot_ca','xem_dt','duyet']),
      ('Nhân viên', 'nhan_vien', array['NH','XD','KK','HH','HD','TR','DH','KH','chot_ca']),
      ('Chỉ xem', 'xem', '{}');
    -- chỉ gắn tên chức vụ, giữ nguyên quyền riêng từng người đang có
    alter table public.nguoi_dung disable trigger ap_chuc_vu;
    update public.nguoi_dung n set chuc_vu = c.id from public.chuc_vu c where c.cap = n.vai_tro;
    alter table public.nguoi_dung enable trigger ap_chuc_vu;
  end if;
end $$;

drop trigger if exists nk_chuc_vu on public.chuc_vu;
create trigger nk_chuc_vu after insert or update or delete on public.chuc_vu
  for each row execute function public.ghi_nhat_ky();
