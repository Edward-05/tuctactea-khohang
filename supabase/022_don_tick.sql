-- 022: Ô tích "đã có" ở từng dòng đơn đặt hàng, để soát hàng trước khi bấm Nhận hàng. Chạy được nhiều lần.
-- Chỉ là đánh dấu: không cộng kho, không thay cho số đếm thực nhận. Lưu chung cho mọi máy.
create table if not exists public.don_tick (
  don_id uuid not null references public.phieu(id) on delete cascade,
  k      int  not null check (k >= 0),
  nguoi  uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc    timestamptz not null default now(),
  primary key (don_id, k)
);
alter table public.don_tick enable row level security;
revoke all on public.don_tick from anon, authenticated;
grant select, insert, delete on public.don_tick to authenticated;
drop policy if exists dt_doc on public.don_tick;
create policy dt_doc on public.don_tick for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists dt_them on public.don_tick;
create policy dt_them on public.don_tick for insert to authenticated
  with check (nguoi = auth.uid() and (public.co_quyen('NH') or public.co_quyen('DH')));
drop policy if exists dt_bo on public.don_tick;
create policy dt_bo on public.don_tick for delete to authenticated using (public.co_quyen('NH') or public.co_quyen('DH'));
do $$ begin
  begin alter publication supabase_realtime add table public.don_tick; exception when duplicate_object then null; end;
end $$;
