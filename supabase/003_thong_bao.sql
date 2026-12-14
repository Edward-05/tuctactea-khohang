-- 003: tự gửi email khi có phiếu mới / phiếu được duyệt hoặc từ chối.
-- Cần: Edge Function "thong-bao" đã deploy (tắt "Verify JWT"), secrets SMTP_USER, SMTP_PASS.
create extension if not exists pg_net with schema extensions;

create table if not exists public.thong_bao_da_gui (
  phieu_id uuid not null,
  su_kien  text not null,
  luc      timestamptz not null default now(),
  primary key (phieu_id, su_kien)
);
alter table public.thong_bao_da_gui enable row level security;   -- không policy: chỉ service role dùng
revoke all on public.thong_bao_da_gui from anon, authenticated;

create or replace function public.goi_thong_bao() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' or (tg_op = 'UPDATE' and new.trang_thai is distinct from old.trang_thai and new.trang_thai <> 'cho') then
    begin
    perform net.http_post(
      url := 'https://lxdppumfdryaotdzvzhs.supabase.co/functions/v1/thong-bao',
      body := jsonb_build_object('id', new.id),
      headers := '{"Content-Type":"application/json"}'::jsonb,
      timeout_milliseconds := 5000);
    exception when others then
      raise warning 'thong_bao: %', sqlerrm;   -- không bao giờ chặn việc lưu phiếu
    end;
  end if;
  return new;
end $$;
drop trigger if exists thong_bao on public.phieu;
create trigger thong_bao after insert or update on public.phieu
  for each row execute function public.goi_thong_bao();
grant select, insert on public.thong_bao_da_gui to service_role;
