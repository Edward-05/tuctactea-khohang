-- 012: Giá nhập (để tính lời lỗ từng món), công nợ nhà cung cấp, thu chi trong ngày.
-- Chạy được nhiều lần. Cần đã chạy 010 và 011.
--
-- Giá nhập từng dòng nằm trong phieu.dong[].don_gia (đồng / 1 đơn vị kho), không cần cột mới.
-- Giá vốn 1 ly = tổng (lượng trong công thức ÷ quy đổi × giá nhập gần nhất), tính trên app.

-- 12a. Giá nhập tham khảo của mặt hàng (dùng khi chưa có phiếu nhập nào ghi giá)
alter table public.hang add column if not exists gia_nhap numeric check (gia_nhap is null or gia_nhap >= 0);

-- 12b. Công nợ: phiếu nhập ghi số đã trả ngay lúc nhận hàng và hạn trả phần còn lại
alter table public.phieu add column if not exists da_tra numeric not null default 0 check (da_tra >= 0);
alter table public.phieu add column if not exists han_tra date;

-- 12c. Thu chi. Trả tiền nhà cung cấp = một khoản chi có nhom 'tra_ncc' và tên ncc.
create table if not exists public.thu_chi (
  id        uuid primary key default gen_random_uuid(),
  ngay      date not null default ((now() at time zone 'Asia/Ho_Chi_Minh')::date),
  loai      text not null check (loai in ('thu','chi')),
  nhom      text not null check (length(trim(nhom)) > 0),
  so_tien   numeric not null check (so_tien > 0),
  hinh_thuc text not null default 'tien_mat' check (hinh_thuc in ('tien_mat','chuyen_khoan','the')),
  ncc       text,
  ghi_chu   text,
  nguoi     uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc       timestamptz not null default now(),
  constraint thu_chi_tra_ncc check (nhom <> 'tra_ncc' or (loai = 'chi' and coalesce(trim(ncc),'') <> ''))
);
create index if not exists thu_chi_ngay on public.thu_chi (ngay desc);

create or replace function public.kiem_thu_chi() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.nguoi := auth.uid(); new.luc := now();
  else
    new.nguoi := old.nguoi; new.luc := old.luc;
  end if;
  new.ncc := nullif(trim(new.ncc), '');
  return new;
end $$;
drop trigger if exists kiem_thu_chi on public.thu_chi;
create trigger kiem_thu_chi before insert or update on public.thu_chi for each row execute function public.kiem_thu_chi();

alter table public.thu_chi enable row level security;
drop policy if exists thu_chi_doc on public.thu_chi;
create policy thu_chi_doc on public.thu_chi for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or public.co_quyen('xem_dt') or nguoi = auth.uid());
drop policy if exists thu_chi_them on public.thu_chi;
create policy thu_chi_them on public.thu_chi for insert to authenticated
  with check (public.vai_tro() in ('chu','quan_ly') or (public.co_quyen('chot_ca') and nhom <> 'tra_ncc'));
drop policy if exists thu_chi_sua on public.thu_chi;
create policy thu_chi_sua on public.thu_chi for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')) with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists thu_chi_xoa on public.thu_chi;
create policy thu_chi_xoa on public.thu_chi for delete to authenticated
  using (public.vai_tro() = 'chu');

grant select, insert, update, delete on public.thu_chi to authenticated;
grant select on public.thu_chi to service_role;
revoke all on public.thu_chi from anon;

drop trigger if exists nk_thu_chi on public.thu_chi;
create trigger nk_thu_chi after insert or update or delete on public.thu_chi for each row execute function public.ghi_nhat_ky();
do $$ begin
  begin alter publication supabase_realtime add table public.thu_chi; exception when duplicate_object then null; end;
end $$;
