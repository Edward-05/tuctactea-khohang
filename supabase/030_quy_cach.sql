-- 030: quy cách đóng gói để kiểm kê: 1 "hàng nguyên" (cây, bịch, thùng…) bằng bao nhiêu đơn vị trong kho.
-- Chạy được nhiều lần.
alter table public.hang add column if not exists quy_cach numeric check (quy_cach > 0);
