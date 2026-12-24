-- 023: Lưu dở số liệu đã kiểm khi nhận hàng (thực nhận, giá, HSD, NSX, số lô) ngay trên dòng đánh dấu. Chạy được nhiều lần.
-- Chưa cộng kho: chỉ cộng khi bấm xác nhận (nhan_hang). Lưu chung cho mọi máy.
alter table public.don_tick add column if not exists du_lieu jsonb;
grant update on public.don_tick to authenticated;
drop policy if exists dt_sua on public.don_tick;
create policy dt_sua on public.don_tick for update to authenticated
  using (public.co_quyen('NH') or public.co_quyen('DH'))
  with check (nguoi = auth.uid() and (public.co_quyen('NH') or public.co_quyen('DH')));
