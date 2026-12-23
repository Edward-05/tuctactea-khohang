-- 013: Nhớ tên món trên Sapo ứng với món nào trong app (dùng khi nhập file báo cáo Sapo ở Chốt ca).
-- Chạy được nhiều lần. Cần đã chạy 010 và 011.
create table if not exists public.ten_sapo (
  khoa    text primary key check (length(khoa) > 0),   -- tên (và đơn vị) đã bỏ dấu, viết thường
  ten     text not null,                               -- tên đúng như trên Sapo
  mon_ma  text references public.mon(ma) on update cascade on delete cascade,  -- null = không tính ly
  nguoi   uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now()
);
create or replace function public.kiem_ten_sapo() returns trigger
language plpgsql security definer set search_path = public as $$
begin new.nguoi := auth.uid(); new.luc := now(); return new; end $$;
drop trigger if exists kiem_ten_sapo on public.ten_sapo;
create trigger kiem_ten_sapo before insert or update on public.ten_sapo for each row execute function public.kiem_ten_sapo();

alter table public.ten_sapo enable row level security;
drop policy if exists ten_sapo_doc on public.ten_sapo;
create policy ten_sapo_doc on public.ten_sapo for select to authenticated using (public.co_quyen('chot_ca'));
drop policy if exists ten_sapo_them on public.ten_sapo;
create policy ten_sapo_them on public.ten_sapo for insert to authenticated with check (public.co_quyen('chot_ca'));
drop policy if exists ten_sapo_sua on public.ten_sapo;
create policy ten_sapo_sua on public.ten_sapo for update to authenticated
  using (public.co_quyen('chot_ca')) with check (public.co_quyen('chot_ca'));
drop policy if exists ten_sapo_xoa on public.ten_sapo;
create policy ten_sapo_xoa on public.ten_sapo for delete to authenticated using (public.vai_tro() = 'chu');
grant select, insert, update, delete on public.ten_sapo to authenticated;
grant select on public.ten_sapo to service_role;
revoke all on public.ten_sapo from anon;
