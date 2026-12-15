-- 009: mã vạch cho từng mặt hàng (một hàng có thể có nhiều mã vạch, ví dụ mỗi nhà cung cấp một mã).
-- Một mã vạch chỉ thuộc về một mặt hàng. Chạy được nhiều lần.
alter table public.hang add column if not exists ma_vach text[] not null default '{}';
create index if not exists hang_ma_vach on public.hang using gin (ma_vach);

create or replace function public.kiem_ma_vach() returns trigger
language plpgsql set search_path = public as $$
declare trung text;
begin
  -- bỏ khoảng trắng, bỏ trùng, bỏ ô rỗng
  new.ma_vach := coalesce((select array_agg(distinct v order by v) from (select trim(x) as v from unnest(new.ma_vach) x) s where v <> ''), '{}');
  select h.ma into trung from public.hang h where h.ma <> new.ma and h.ma_vach && new.ma_vach limit 1;
  if trung is not null then
    raise exception 'Mã vạch đã được gắn cho mặt hàng %', trung;
  end if;
  return new;
end $$;
drop trigger if exists kiem_ma_vach on public.hang;
create trigger kiem_ma_vach before insert or update of ma_vach on public.hang
  for each row execute function public.kiem_ma_vach();
