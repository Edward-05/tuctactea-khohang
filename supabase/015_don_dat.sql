-- 015: Đơn đặt hàng: đặt có giá, theo dõi chờ giao, nhận hàng thì tạo phiếu Nhập hàng nối với đơn.
-- Chạy được nhiều lần. Cần đã chạy 010, 012.

-- 15a. Phiếu Nhập hàng biết mình thuộc đơn đặt nào
alter table public.phieu add column if not exists don_id uuid references public.phieu(id) on delete set null;
create index if not exists phieu_don on public.phieu (don_id) where don_id is not null;

-- 15b. Đơn không chờ giao nữa. nhap_id: đóng khi nhận thiếu (phiếu nhập đó bị từ chối thì đơn mở lại).
create table if not exists public.don_dong (
  don_id  uuid primary key references public.phieu(id) on delete cascade,
  nhap_id uuid references public.phieu(id) on delete cascade,
  ly_do   text,
  nguoi   uuid default auth.uid() references public.nguoi_dung(id) on delete set null,
  luc     timestamptz not null default now()
);
alter table public.don_dong enable row level security;
revoke all on public.don_dong from anon, authenticated;
grant select, insert, update, delete on public.don_dong to authenticated;
drop policy if exists dd_doc on public.don_dong;
create policy dd_doc on public.don_dong for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists dd_them on public.don_dong;
create policy dd_them on public.don_dong for insert to authenticated
  with check (nguoi = auth.uid() and (public.co_quyen('duyet') or (nhap_id is not null and public.co_quyen('NH'))));
drop policy if exists dd_sua on public.don_dong;
create policy dd_sua on public.don_dong for update to authenticated
  using (public.co_quyen('duyet') or public.co_quyen('NH'))
  with check (nguoi = auth.uid() and (public.co_quyen('duyet') or (nhap_id is not null and public.co_quyen('NH'))));
drop policy if exists dd_mo_lai on public.don_dong;
create policy dd_mo_lai on public.don_dong for delete to authenticated using (public.vai_tro() in ('chu','quan_ly'));

-- 15c. Như 008, thêm: chủ quán đặt hàng thì khỏi tự duyệt; không đổi được đơn / tiền đã trả khi duyệt
create or replace function public.kiem_phieu() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro();
begin
  if tg_op = 'INSERT' then
    new.nguoi_gui := auth.uid(); new.gui_luc := now(); new.trang_thai := 'cho';
    new.nguoi_duyet := null; new.duyet_luc := null; new.ghi_chu_duyet := null;
    if new.loai in ('HD','HH','TR') and coalesce(trim(new.ghi_chu),'') = '' then
      raise exception 'Phiếu hủy / hư hỏng / trả hàng phải ghi lý do';
    end if;
    if new.don_id is not null and (new.loai <> 'NH' or not exists (select 1 from public.phieu where id = new.don_id and loai = 'DH')) then
      raise exception 'Chỉ phiếu Nhập hàng mới nối được với đơn đặt hàng';
    end if;
    if new.loai = 'DH' and r = 'chu' then
      new.trang_thai := 'ok'; new.nguoi_duyet := auth.uid(); new.duyet_luc := now();
    end if;
    return new;
  end if;
  -- Xóa đơn đặt thì phiếu nhập của đơn đó tự bỏ nối (khóa ngoại), không phải sửa nội dung
  if new.don_id is null and old.don_id is not null and not exists (select 1 from public.phieu where id = old.don_id) then
    return new;
  end if;
  if (new.so, new.loai, new.ngay, new.ncc, new.ma_don, new.tien, new.dong, new.ghi_chu, new.nguoi_gui, new.gui_luc, new.da_tra, new.han_tra, new.don_id)
     is distinct from
     (old.so, old.loai, old.ngay, old.ncc, old.ma_don, old.tien, old.dong, old.ghi_chu, old.nguoi_gui, old.gui_luc, old.da_tra, old.han_tra, old.don_id) then
    raise exception 'Không được sửa nội dung phiếu đã gửi. Từ chối và gửi phiếu mới.';
  end if;
  if old.trang_thai <> 'cho' and r <> 'chu' then
    raise exception 'Phiếu đã được xử lý, chỉ chủ quán mới đổi lại được';
  end if;
  if old.nguoi_gui = auth.uid() and r <> 'chu' then
    raise exception 'Không tự duyệt phiếu của chính mình';
  end if;
  if new.trang_thai = 'tuchoi' and coalesce(trim(new.ghi_chu_duyet),'') = '' then
    raise exception 'Từ chối phải ghi lý do';
  end if;
  if new.trang_thai = 'cho' then
    new.nguoi_duyet := null; new.duyet_luc := null;
  else
    new.nguoi_duyet := auth.uid(); new.duyet_luc := now();
  end if;
  return new;
end $$;

-- 15d. Nhận hàng của một đơn. Chủ quán: duyệt luôn, vào kho ngay. Người khác: chờ duyệt như phiếu nhập thường.
--      p_lan = số lần nhận người dùng đang thấy; lệch nghĩa là có người vừa nhận trước, dừng lại để khỏi nhập trùng.
create or replace function public.nhan_hang(p_don uuid, p_lan int, p_nhap jsonb, p_dong_don boolean default false)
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
  insert into public.phieu (id, so, loai, ngay, ncc, tien, dong, ghi_chu, da_tra, han_tra, don_id)
  values (moi, p_nhap->>'so', 'NH', (p_nhap->>'ngay')::date, d.ncc, coalesce((p_nhap->>'tien')::numeric, 0), p_nhap->'dong',
          nullif(trim(p_nhap->>'ghi_chu'), ''), coalesce((p_nhap->>'da_tra')::numeric, 0), (p_nhap->>'han_tra')::date, p_don);
  if public.vai_tro() = 'chu' then
    update public.phieu set trang_thai = 'ok' where id = moi;
  end if;
  if p_dong_don then
    insert into public.don_dong (don_id, nhap_id, ly_do) values (p_don, moi, 'Phần thiếu không giao nữa')
    on conflict (don_id) do update set nhap_id = excluded.nhap_id, ly_do = excluded.ly_do, nguoi = auth.uid(), luc = now();
  end if;
  select trang_thai into tt from public.phieu where id = moi;
  return tt;
end $$;
revoke all on function public.nhan_hang(uuid, int, jsonb, boolean) from public, anon;
grant execute on function public.nhan_hang(uuid, int, jsonb, boolean) to authenticated;
