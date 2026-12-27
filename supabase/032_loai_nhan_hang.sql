-- 032: Loại hàng khi nhận (khô, bếp nấu sẵn, tươi) và khoảng nhiệt độ chuẩn. Để trống = hàng khô. Chạy được nhiều lần.
alter table public.hang add column if not exists kieu text check (kieu in ('bep','tuoi'));
alter table public.hang add column if not exists nhiet_min numeric;
alter table public.hang add column if not exists nhiet_max numeric;
