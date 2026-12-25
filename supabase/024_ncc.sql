-- 024: danh bạ nhà cung cấp (tên, số điện thoại/Zalo, ghi chú). Chạy được nhiều lần.
create table if not exists public.ncc (
  ten text primary key check (length(trim(ten)) > 0),
  sdt text,
  ghi_chu text,
  sua_luc timestamptz not null default now()
);
alter table public.ncc enable row level security;
grant select, insert, update, delete on public.ncc to authenticated;
grant select on public.ncc to service_role;
drop policy if exists ncc_doc on public.ncc;
create policy ncc_doc on public.ncc for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists ncc_them on public.ncc;
create policy ncc_them on public.ncc for insert to authenticated with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists ncc_sua on public.ncc;
create policy ncc_sua on public.ncc for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')) with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists ncc_xoa on public.ncc;
create policy ncc_xoa on public.ncc for delete to authenticated using (public.vai_tro() = 'chu');
drop trigger if exists nk_ncc on public.ncc;
create trigger nk_ncc after insert or update or delete on public.ncc for each row execute function public.ghi_nhat_ky();
