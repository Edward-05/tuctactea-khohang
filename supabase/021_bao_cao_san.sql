-- 021: Báo cáo doanh thu do sàn giao đồ ăn gửi (GrabFood, ShopeeFood...). Chạy được nhiều lần.
-- Mỗi sàn mỗi ngày một dòng; nhập lại cùng ngày là cập nhật. Không cộng vào chốt ca, chỉ để đối chiếu.
create table if not exists public.bao_cao_san (
  id        uuid primary key default gen_random_uuid(),
  ngay      date not null,
  san       text not null check (san in ('grab','shopee','be','xanhsm','khac')),
  tri_gia   numeric not null default 0 check (tri_gia >= 0),
  thuc_nhan numeric not null default 0,
  so_don    int not null default 0 check (so_don >= 0),
  chi_tiet  jsonb not null default '{}'::jsonb,
  ten_file  text,
  ghi_chu   text,
  nguoi     uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc       timestamptz not null default now(),
  unique (ngay, san)
);
create or replace function public.kiem_bao_cao_san() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.nguoi := auth.uid(); new.luc := now();
  return new;
end $$;
drop trigger if exists kiem_bao_cao_san on public.bao_cao_san;
create trigger kiem_bao_cao_san before insert or update on public.bao_cao_san for each row
  execute function public.kiem_bao_cao_san();

alter table public.bao_cao_san enable row level security;
drop policy if exists bcs_doc on public.bao_cao_san;
create policy bcs_doc on public.bao_cao_san for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or public.co_quyen('xem_dt'));
drop policy if exists bcs_them on public.bao_cao_san;
create policy bcs_them on public.bao_cao_san for insert to authenticated with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists bcs_sua on public.bao_cao_san;
create policy bcs_sua on public.bao_cao_san for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')) with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists bcs_xoa on public.bao_cao_san;
create policy bcs_xoa on public.bao_cao_san for delete to authenticated using (public.vai_tro() = 'chu');
grant select, insert, update, delete on public.bao_cao_san to authenticated;
revoke all on public.bao_cao_san from anon;

drop trigger if exists nk_bao_cao_san on public.bao_cao_san;
create trigger nk_bao_cao_san after insert or update or delete on public.bao_cao_san for each row execute function public.ghi_nhat_ky();
do $$ begin
  begin alter publication supabase_realtime add table public.bao_cao_san; exception when duplicate_object then null; end;
end $$;
