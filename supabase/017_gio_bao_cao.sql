-- 017: Cài đặt giờ gửi báo cáo (chủ quán, quản lý chỉnh trong app). Chạy lại nhiều lần được.
create table if not exists public.cai_dat_bc (
  id        int primary key default 1 check (id = 1),
  gio_ngay  time not null default '22:00' check (gio_ngay between '05:00' and '23:45'),
  gio_ky    time not null default '07:00' check (gio_ky <= '23:30'),
  bat_ngay  boolean not null default true,
  bat_thang boolean not null default true,
  bat_nam   boolean not null default true,
  sua_luc   timestamptz not null default now()
);
insert into public.cai_dat_bc (id) values (1) on conflict do nothing;
alter table public.cai_dat_bc enable row level security;
drop policy if exists cd_doc on public.cai_dat_bc;
create policy cd_doc on public.cai_dat_bc for select to authenticated using (true);
drop policy if exists cd_sua on public.cai_dat_bc;
create policy cd_sua on public.cai_dat_bc for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')) with check (public.vai_tro() in ('chu','quan_ly'));
revoke all on public.cai_dat_bc from anon, authenticated;
grant select, update on public.cai_dat_bc to authenticated;

-- Cứ 5 phút xem đã tới giờ chưa. Edge Function thong-bao tự chống gửi trùng (bao_cao_da_gui, bao_cao_ky_da_gui).
create or replace function public.bao_cao_den_gio(p_luc timestamptz default now())
returns text[] language plpgsql security definer set search_path = public as $$
declare
  c public.cai_dat_bc;
  vn timestamp := p_luc at time zone 'Asia/Ho_Chi_Minh';
  ds text[] := '{}';
  x text;
begin
  select * into c from public.cai_dat_bc where id = 1;
  if c.bat_ngay and vn::time >= c.gio_ngay
     and not exists (select 1 from public.bao_cao_da_gui where ngay = vn::date) then
    ds := array_append(ds, 'ngay');
  end if;
  if extract(day from vn) = 1 and vn::time >= c.gio_ky then
    if c.bat_thang and not exists (select 1 from public.bao_cao_ky_da_gui
         where ky = 'T' || to_char(vn - interval '1 month', 'YYYY-MM')) then
      ds := array_append(ds, 'thang');
    end if;
    if c.bat_nam and extract(month from vn) = 1 and not exists (select 1 from public.bao_cao_ky_da_gui
         where ky = 'N' || (extract(year from vn)::int - 1)) then
      ds := array_append(ds, 'nam');
    end if;
  end if;
  foreach x in array ds loop
    perform net.http_post(
      url := 'https://lxdppumfdryaotdzvzhs.supabase.co/functions/v1/thong-bao',
      body := jsonb_build_object('bao_cao', x),
      headers := '{"Content-Type":"application/json"}'::jsonb,
      timeout_milliseconds := 60000);
  end loop;
  return ds;
end $$;
revoke all on function public.bao_cao_den_gio(timestamptz) from public, anon, authenticated;

-- Thay 3 lịch giờ cố định (006, 008) bằng một lịch 5 phút.
do $$ declare j text; begin
  foreach j in array array['bao-cao-cuoi-ngay','bao-cao-thang','bao-cao-nam','bao-cao-theo-gio'] loop
    begin perform cron.unschedule(j); exception when others then null; end;
  end loop;
end $$;
select cron.schedule('bao-cao-theo-gio', '*/5 * * * *', $cron$ select public.bao_cao_den_gio(); $cron$);
