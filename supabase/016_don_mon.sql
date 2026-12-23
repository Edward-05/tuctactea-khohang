-- 016: Đơn đặt hàng: món giao thiếu thì chọn chờ hay đóng cho riêng từng món.
-- Chạy được nhiều lần. Cần đã chạy 015.

-- 16a. Món không chờ giao nữa. k = thứ tự dòng trong đơn. nhap_id: đóng khi nhận hàng (phiếu nhập bị từ chối thì món mở lại).
create table if not exists public.don_bo (
  don_id  uuid not null references public.phieu(id) on delete cascade,
  k       int  not null check (k >= 0),
  nhap_id uuid references public.phieu(id) on delete cascade,
  nguoi   uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now(),
  primary key (don_id, k)
);
alter table public.don_bo enable row level security;
revoke all on public.don_bo from anon, authenticated;
grant select, insert, update, delete on public.don_bo to authenticated;
drop policy if exists db_doc on public.don_bo;
create policy db_doc on public.don_bo for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists db_them on public.don_bo;
create policy db_them on public.don_bo for insert to authenticated
  with check (nguoi = auth.uid() and (public.co_quyen('duyet') or (nhap_id is not null and public.co_quyen('NH'))));
drop policy if exists db_sua on public.don_bo;
create policy db_sua on public.don_bo for update to authenticated
  using (public.co_quyen('duyet') or public.co_quyen('NH'))
  with check (nguoi = auth.uid() and (public.co_quyen('duyet') or (nhap_id is not null and public.co_quyen('NH'))));
drop policy if exists db_mo_lai on public.don_bo;
create policy db_mo_lai on public.don_bo for delete to authenticated using (public.vai_tro() in ('chu','quan_ly'));

-- 16b. Nhận hàng: p_bo = các dòng thiếu không giao nữa (thay cho đóng cả đơn ở 015)
drop function if exists public.nhan_hang(uuid, int, jsonb, boolean);
create or replace function public.nhan_hang(p_don uuid, p_lan int, p_nhap jsonb, p_bo int[] default '{}')
returns text language plpgsql security invoker set search_path = public as $$
declare d public.phieu; n int; moi uuid := gen_random_uuid(); tt text;
begin
  perform pg_advisory_xact_lock(hashtext('don:' || p_don::text));
  select * into d from public.phieu where id = p_don and loai = 'DH';
  if d.id is null then raise exception 'Không tìm thấy đơn đặt hàng'; end if;
  if d.trang_thai <> 'ok' then raise exception 'Đơn đặt hàng này chưa được duyệt'; end if;
  if exists (select 1 from public.don_dong x left join public.phieu p on p.id = x.nhap_id
             where x.don_id = p_don and (x.nhap_id is null or p.trang_thai <> 'tuchoi')) then
    raise exception 'Đơn này đã đóng'; end if;
  select count(*) into n from public.phieu where don_id = p_don and trang_thai <> 'tuchoi';
  if n <> p_lan then raise exception 'Đơn này vừa có người nhận hàng. Mở lại đơn để xem số mới.'; end if;
  if jsonb_typeof(p_nhap->'dong') is distinct from 'array' or jsonb_array_length(p_nhap->'dong') = 0 then
    raise exception 'Chưa có mặt hàng nào được nhận'; end if;
  if exists (select 1 from jsonb_array_elements(p_nhap->'dong') x
             where coalesce((x->>'sl')::numeric, 0) <= 0 or not exists (select 1 from public.hang h where h.ma = x->>'ma')) then
    raise exception 'Có dòng thiếu số lượng hoặc chưa có trong Hàng hóa'; end if;
  if exists (select 1 from unnest(p_bo) k where k is null or k < 0 or k >= jsonb_array_length(d.dong)) then
    raise exception 'Món đóng không có trong đơn'; end if;
  insert into public.phieu (id, so, loai, ngay, ncc, tien, dong, ghi_chu, da_tra, han_tra, don_id)
  values (moi, p_nhap->>'so', 'NH', (p_nhap->>'ngay')::date, d.ncc, coalesce((p_nhap->>'tien')::numeric, 0), p_nhap->'dong',
          nullif(trim(p_nhap->>'ghi_chu'), ''), coalesce((p_nhap->>'da_tra')::numeric, 0), (p_nhap->>'han_tra')::date, p_don);
  if public.vai_tro() = 'chu' then
    update public.phieu set trang_thai = 'ok' where id = moi;
  end if;
  insert into public.don_bo (don_id, k, nhap_id)
  select p_don, k, moi from unnest(p_bo) k group by k
  on conflict (don_id, k) do update set nhap_id = excluded.nhap_id, nguoi = auth.uid(), luc = now();
  select trang_thai into tt from public.phieu where id = moi;
  return tt;
end $$;
revoke all on function public.nhan_hang(uuid, int, jsonb, int[]) from public, anon;
grant execute on function public.nhan_hang(uuid, int, jsonb, int[]) to authenticated;
