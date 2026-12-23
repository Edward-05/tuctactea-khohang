-- 014: Mục Menu: cập nhật giá bán, món, công thức (từng món hoặc bằng file Excel).
--      Nhớ giá và công thức theo ngày: đổi hôm nay thì số của những ngày trước giữ nguyên.
-- Chạy được nhiều lần. Cần đã chạy 010, 011, 012.

-- 14a. Hàng tính theo kg / lít thì công thức ghi theo g / ml (1 kg = 1000 g, 1 lít = 1000 ml).
--      Không đụng hàng đã có quy đổi hoặc đã nằm trong công thức.
create or replace function public.quy_doi_mac_dinh() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.quy_doi is null and new.dv_dung is null then
    if lower(trim(new.dvt)) in ('kg','kí','ký') then new.dv_dung := 'g'; new.quy_doi := 1000;
    elsif lower(trim(new.dvt)) in ('lít','lit','l') then new.dv_dung := 'ml'; new.quy_doi := 1000; end if;
  end if;
  return new;
end $$;
drop trigger if exists quy_doi_mac_dinh on public.hang;
create trigger quy_doi_mac_dinh before insert on public.hang for each row execute function public.quy_doi_mac_dinh();
update public.hang h set quy_doi = 1000, dv_dung = case when lower(trim(h.dvt)) in ('kg','kí','ký') then 'g' else 'ml' end
where h.quy_doi is null and h.dv_dung is null and lower(trim(h.dvt)) in ('kg','kí','ký','lít','lit','l')
  and not exists (select 1 from public.cong_thuc c where c.hang_ma = h.ma);

-- 14b. Các lần đổi giá và đổi công thức. Mỗi dòng có hiệu lực từ tu_ngay cho tới lần đổi sau.
--      Ngày trước lần ghi đầu tiên thì dùng luôn lần ghi đầu tiên.
create table if not exists public.gia_mon (
  mon_ma  text not null references public.mon(ma) on update cascade on delete cascade,
  tu_ngay date not null,
  gia     numeric,
  nguoi   uuid references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now(),
  primary key (mon_ma, tu_ngay)
);
create table if not exists public.cong_thuc_ls (
  mon_ma  text not null references public.mon(ma) on update cascade on delete cascade,
  tu_ngay date not null,
  dong    jsonb not null default '[]'::jsonb,   -- [{hang_ma, luong}]
  nguoi   uuid references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now(),
  primary key (mon_ma, tu_ngay)
);

create or replace function public.ghi_gia_mon() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then if new.gia is null then return new; end if;
  elsif new.gia is not distinct from old.gia then return new; end if;
  insert into public.gia_mon (mon_ma, tu_ngay, gia, nguoi, luc)
  values (new.ma, (now() at time zone 'Asia/Ho_Chi_Minh')::date, new.gia, auth.uid(), now())
  on conflict (mon_ma, tu_ngay) do update set gia = excluded.gia, nguoi = excluded.nguoi, luc = excluded.luc;
  return new;
end $$;
drop trigger if exists ghi_gia_mon on public.mon;
create trigger ghi_gia_mon after insert or update on public.mon for each row execute function public.ghi_gia_mon();

create or replace function public.ghi_cong_thuc_ls() returns trigger
language plpgsql security definer set search_path = public as $$
declare m text := case when tg_op = 'DELETE' then old.mon_ma else new.mon_ma end;
begin
  if not exists (select 1 from public.mon where ma = m) then return null; end if;  -- đang xóa cả món
  insert into public.cong_thuc_ls (mon_ma, tu_ngay, dong, nguoi, luc)
  values (m, (now() at time zone 'Asia/Ho_Chi_Minh')::date,
    coalesce((select jsonb_agg(jsonb_build_object('hang_ma', c.hang_ma, 'luong', c.luong) order by c.hang_ma)
              from public.cong_thuc c where c.mon_ma = m), '[]'::jsonb), auth.uid(), now())
  on conflict (mon_ma, tu_ngay) do update set dong = excluded.dong, nguoi = excluded.nguoi, luc = excluded.luc;
  return null;
end $$;
drop trigger if exists ghi_cong_thuc_ls on public.cong_thuc;
create trigger ghi_cong_thuc_ls after insert or update or delete on public.cong_thuc for each row execute function public.ghi_cong_thuc_ls();

-- Giá và công thức đang có thành lần ghi đầu tiên
insert into public.gia_mon (mon_ma, tu_ngay, gia)
select ma, (now() at time zone 'Asia/Ho_Chi_Minh')::date, gia from public.mon m
where gia is not null and not exists (select 1 from public.gia_mon g where g.mon_ma = m.ma);
insert into public.cong_thuc_ls (mon_ma, tu_ngay, dong)
select c.mon_ma, (now() at time zone 'Asia/Ho_Chi_Minh')::date,
       jsonb_agg(jsonb_build_object('hang_ma', c.hang_ma, 'luong', c.luong) order by c.hang_ma)
from public.cong_thuc c where not exists (select 1 from public.cong_thuc_ls l where l.mon_ma = c.mon_ma)
group by c.mon_ma;

-- Chỉ đọc; ghi qua trigger
do $$ declare t text; begin
  foreach t in array array['gia_mon','cong_thuc_ls'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists %I on public.%I', t||'_doc', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.vai_tro() in (''chu'',''quan_ly'',''truong_ca'',''nhan_vien'',''xem''))', t||'_doc', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated, service_role', t);
  end loop;
end $$;

-- 14c. Trừ kho theo công thức đang dùng vào ngày bán
create or replace view public.kho_dong with (security_invoker = on) as
select p.id as phieu_id, p.so, p.loai, p.ngay, p.gui_luc, p.ncc,
       upper(trim(x->>'ma')) as ma,
       case when x->>'sl' ~ '^-?[0-9]+(\.[0-9]+)?$' then (x->>'sl')::numeric else 0 end as sl,
       case when x->>'hsd' ~ '^\d{4}-\d{2}-\d{2}$' then (x->>'hsd')::date end as hsd
from public.phieu p cross join lateral jsonb_array_elements(p.dong) x
where p.trang_thai = 'ok' and p.loai in ('NH','KK','HH','XD','TR') and coalesce(trim(x->>'ma'),'') <> ''
union all
select null::uuid, null::text, 'BAN'::text, b.ngay,
       max(b.luc), null::text,
       h.ma, round(sum(b.so_ly * (c->>'luong')::numeric / coalesce(h.quy_doi, 1)), 4), null::date
from public.ban_mon b
cross join lateral (
  select l.dong from public.cong_thuc_ls l where l.mon_ma = b.mon_ma
  order by (l.tu_ngay <= b.ngay) desc, abs(l.tu_ngay - b.ngay) limit 1) v
cross join lateral jsonb_array_elements(v.dong) c
join public.hang h on h.ma = c->>'hang_ma'
where b.so_ly > 0
group by b.ngay, h.ma;

-- 14d. Lưu menu một lần: món và giá, công thức, quy đổi. Có lỗi thì không lưu gì cả.
--      p_mon [{ma,ten,nhom,gia,dang_ban}], p_ct [{mon_ma, dong:[{hang_ma,luong}]}] (thay trọn công thức của món),
--      p_qd [{ma,quy_doi,dv_dung}], p_ca_cu = true: công thức cũ ghi sai, tính lại cả những ngày trước.
create or replace function public.luu_menu(p_mon jsonb default '[]', p_ct jsonb default '[]', p_qd jsonb default '[]', p_ca_cu boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; nay date := (now() at time zone 'Asia/Ho_Chi_Minh')::date;
begin
  if coalesce(public.vai_tro(), '') not in ('chu','quan_ly') then raise exception 'Chỉ chủ quán hoặc quản lý sửa được menu'; end if;
  update public.hang h set quy_doi = (q->>'quy_doi')::numeric, dv_dung = q->>'dv_dung', sua_luc = now()
  from jsonb_array_elements(coalesce(p_qd, '[]')) q where h.ma = q->>'ma';
  insert into public.mon as m (ma, ten, nhom, gia, dang_ban, sua_luc)
  select q->>'ma', q->>'ten', nullif(trim(q->>'nhom'), ''), (q->>'gia')::numeric, coalesce((q->>'dang_ban')::boolean, true), now()
  from jsonb_array_elements(coalesce(p_mon, '[]')) q
  on conflict (ma) do update set ten = excluded.ten, nhom = excluded.nhom, gia = excluded.gia, dang_ban = excluded.dang_ban, sua_luc = now()
  where (m.ten, m.nhom, m.gia, m.dang_ban) is distinct from (excluded.ten, excluded.nhom, excluded.gia, excluded.dang_ban);
  for x in select * from jsonb_array_elements(coalesce(p_ct, '[]')) loop
    delete from public.cong_thuc c where c.mon_ma = x->>'mon_ma'
      and not exists (select 1 from jsonb_array_elements(x->'dong') d where d->>'hang_ma' = c.hang_ma);
    insert into public.cong_thuc as c (mon_ma, hang_ma, luong)
    select x->>'mon_ma', d->>'hang_ma', (d->>'luong')::numeric from jsonb_array_elements(x->'dong') d
    on conflict (mon_ma, hang_ma) do update set luong = excluded.luong where c.luong is distinct from excluded.luong;
    if p_ca_cu then
      insert into public.cong_thuc_ls (mon_ma, tu_ngay, dong, nguoi)
      select x->>'mon_ma', nay, coalesce(jsonb_agg(jsonb_build_object('hang_ma', c.hang_ma, 'luong', c.luong) order by c.hang_ma), '[]'::jsonb), auth.uid()
      from public.cong_thuc c where c.mon_ma = x->>'mon_ma'
      on conflict (mon_ma, tu_ngay) do update set dong = excluded.dong;
      delete from public.cong_thuc_ls where mon_ma = x->>'mon_ma' and tu_ngay < nay;
    end if;
  end loop;
end $$;
revoke all on function public.luu_menu(jsonb, jsonb, jsonb, boolean) from public, anon;
grant execute on function public.luu_menu(jsonb, jsonb, jsonb, boolean) to authenticated;
