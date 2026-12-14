-- 007: tách doanh thu Tại quán / App giao đồ ăn. Chạy được nhiều lần.
alter table public.chot_ca
  add column if not exists tien_the    numeric not null default 0 check (tien_the >= 0),
  add column if not exists grab        numeric not null default 0 check (grab >= 0),
  add column if not exists shopee      numeric not null default 0 check (shopee >= 0),
  add column if not exists app_khac    numeric not null default 0 check (app_khac >= 0),
  add column if not exists so_don_app  integer not null default 0 check (so_don_app >= 0);

do $$ begin
  -- cột cũ "khac" (thẻ, app) dồn vào "app_khac", rồi bỏ
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='chot_ca' and column_name='khac') then
    alter table public.chot_ca drop column if exists tong;
    update public.chot_ca set app_khac = app_khac + khac;
    alter table public.chot_ca drop column khac;
  end if;
  if exists (select 1 from information_schema.columns where table_schema='public' and table_name='chot_ca' and column_name='so_don'
             and is_generated = 'NEVER') then
    alter table public.chot_ca rename column so_don to so_don_quan;
  end if;
end $$;

alter table public.chot_ca
  add column if not exists tai_quan numeric generated always as (tien_mat + chuyen_khoan + tien_the) stored,
  add column if not exists app      numeric generated always as (grab + shopee + app_khac) stored,
  add column if not exists tong     numeric generated always as (tien_mat + chuyen_khoan + tien_the + grab + shopee + app_khac) stored,
  add column if not exists so_don   integer generated always as (so_don_quan + so_don_app) stored;
