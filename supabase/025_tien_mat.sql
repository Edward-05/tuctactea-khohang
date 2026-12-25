-- 025: đối chiếu tiền mặt khi chốt ca (tiền đầu ca, tiền chi trong ca, tiền đếm thực tế). Chạy được nhiều lần.
alter table public.chot_ca add column if not exists tien_dau_ca numeric check (tien_dau_ca >= 0);
alter table public.chot_ca add column if not exists chi_ca numeric check (chi_ca >= 0);
alter table public.chot_ca add column if not exists tien_dem numeric check (tien_dem >= 0);
