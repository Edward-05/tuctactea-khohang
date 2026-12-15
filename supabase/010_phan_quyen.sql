-- 010: Vai trò Trưởng ca, quyền riêng từng tài khoản, phiếu Đặt hàng (order), quản lý không được xóa.
-- Chạy được nhiều lần.
--
-- Vai trò:
--   chu       Chủ quán: toàn quyền, kể cả xóa.
--   quan_ly   Quản lý: làm được mọi việc như chủ (duyệt, sửa danh mục, chốt ca, tạo tài khoản
--             trưởng ca / nhân viên) nhưng KHÔNG xóa gì và không đụng tới tài khoản chủ / quản lý.
--   truong_ca Trưởng ca: gửi phiếu theo quyền được tick, có thể được cấp quyền duyệt phiếu thường.
--   nhan_vien Nhân viên: gửi phiếu theo quyền được tick (kiểm kê, nhập hàng, order...).
--   xem       Chỉ xem.   moi  Chờ cấp quyền / đã khóa.
-- Phiếu Hủy đơn POS (HD) chỉ chủ hoặc quản lý duyệt.
--
-- Mã quyền trong nguoi_dung.quyen:
--   NH XD KK HH HD TR DH KH  = được gửi phiếu loại đó
--   chot_ca  = được chốt ca (nhập doanh thu cuối ngày)
--   xem_dt   = được xem doanh thu mọi ngày
--   duyet    = được duyệt / từ chối phiếu (trừ Hủy đơn POS)

-- 10a. Vai trò trưởng ca
do $$ declare c text; begin
  for c in select conname from pg_constraint
    where conrelid = 'public.nguoi_dung'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%vai_tro%'
  loop execute format('alter table public.nguoi_dung drop constraint %I', c); end loop;
end $$;
alter table public.nguoi_dung add constraint nguoi_dung_vai_tro_check
  check (vai_tro in ('chu','quan_ly','truong_ca','nhan_vien','xem','moi'));

-- 10b. Quyền riêng từng người
alter table public.nguoi_dung add column if not exists quyen text[] not null default '{}';

create or replace function public.quyen_mac_dinh(p_vai_tro text) returns text[]
language sql immutable as $$
  select case p_vai_tro
    when 'truong_ca' then array['NH','XD','KK','HH','HD','TR','DH','KH','chot_ca','xem_dt','duyet']
    when 'nhan_vien' then array['NH','XD','KK','HH','HD','TR','DH','KH','chot_ca']
    else '{}'::text[] end
$$;
update public.nguoi_dung set quyen = public.quyen_mac_dinh(vai_tro)
  where vai_tro in ('truong_ca','nhan_vien') and quyen = '{}';

create or replace function public.quyen_cua_toi() returns text[]
language sql stable security definer set search_path = public as
$$ select coalesce((select quyen from public.nguoi_dung where id = auth.uid()), '{}') $$;

-- Chủ / quản lý: mọi quyền. Trưởng ca / nhân viên: theo danh sách được tick.
create or replace function public.co_quyen(p text) returns boolean
language sql stable security definer set search_path = public as $$
  select case when public.vai_tro() in ('chu','quan_ly') then true
              when public.vai_tro() in ('truong_ca','nhan_vien') then p = any(public.quyen_cua_toi())
              else false end
$$;
grant execute on function public.quyen_cua_toi(), public.co_quyen(text), public.quyen_mac_dinh(text) to authenticated;

-- 10c. Ai được đổi vai trò / quyền của ai
create or replace function public.kiem_nguoi_dung() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro();
begin
  -- Edge Function tạo tài khoản chạy bằng service_role và tự kiểm quyền người gọi
  if coalesce(auth.role(),'') = 'service_role' then return new; end if;
  if new.id <> old.id
     or coalesce(new.ten_dang_nhap,'') <> coalesce(old.ten_dang_nhap,'')
     or (coalesce(new.email,'') <> coalesce(old.email,'')
         and coalesce(current_setting('kho.dong_bo_email', true),'') <> '1') then
    raise exception 'Không được đổi id/email/tên đăng nhập';
  end if;
  if new.vai_tro is distinct from old.vai_tro or new.quyen is distinct from old.quyen then
    if r not in ('chu','quan_ly') then raise exception 'Chỉ chủ quán hoặc quản lý được cấp quyền'; end if;
    if old.id = auth.uid() then raise exception 'Không tự đổi vai trò / quyền của chính mình'; end if;
    if r = 'quan_ly' and (old.vai_tro in ('chu','quan_ly') or new.vai_tro in ('chu','quan_ly')) then
      raise exception 'Quản lý chỉ cấp quyền cho trưởng ca, nhân viên, chỉ xem';
    end if;
    new.quyen := array(select distinct x from unnest(new.quyen) x
      where x in ('NH','XD','KK','HH','HD','TR','DH','KH','chot_ca','xem_dt','duyet'));
  end if;
  return new;
end $$;

drop policy if exists nd_doc on public.nguoi_dung;
create policy nd_doc on public.nguoi_dung for select to authenticated
  using (id = auth.uid() or public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists nd_sua on public.nguoi_dung;
create policy nd_sua on public.nguoi_dung for update to authenticated
  using (public.vai_tro() = 'chu' or id = auth.uid()
         or (public.vai_tro() = 'quan_ly' and vai_tro not in ('chu','quan_ly')))
  with check (public.vai_tro() = 'chu' or id = auth.uid()
         or (public.vai_tro() = 'quan_ly' and vai_tro not in ('chu','quan_ly')));
drop policy if exists nd_xoa on public.nguoi_dung;
create policy nd_xoa on public.nguoi_dung for delete to authenticated
  using (public.vai_tro() = 'chu' and id <> auth.uid());

-- 10d. Danh mục: chủ + quản lý thêm/sửa, chỉ chủ xóa
drop policy if exists hang_doc on public.hang;
create policy hang_doc on public.hang for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists hang_ghi on public.hang;
drop policy if exists hang_them on public.hang;
create policy hang_them on public.hang for insert to authenticated
  with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists hang_sua on public.hang;
create policy hang_sua on public.hang for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')) with check (public.vai_tro() in ('chu','quan_ly'));
drop policy if exists hang_xoa on public.hang;
create policy hang_xoa on public.hang for delete to authenticated using (public.vai_tro() = 'chu');

-- 10e. Phiếu: loại DH = Đặt hàng (order) nhà cung cấp, không làm đổi tồn kho
do $$ declare c text; begin
  for c in select conname from pg_constraint
    where conrelid = 'public.phieu'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%loai%'
  loop execute format('alter table public.phieu drop constraint %I', c); end loop;
end $$;
alter table public.phieu add constraint phieu_loai_check check (loai in ('NH','KK','HH','HD','XD','TR','DH','KH'));

drop policy if exists phieu_doc on public.phieu;
create policy phieu_doc on public.phieu for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));
drop policy if exists phieu_gui on public.phieu;
create policy phieu_gui on public.phieu for insert to authenticated
  with check (public.co_quyen(loai));
drop policy if exists phieu_duyet on public.phieu;
create policy phieu_duyet on public.phieu for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or (loai <> 'HD' and public.vai_tro() = 'truong_ca' and public.co_quyen('duyet')))
  with check (public.vai_tro() in ('chu','quan_ly') or (loai <> 'HD' and public.vai_tro() = 'truong_ca' and public.co_quyen('duyet')));
-- Xóa phiếu: người gửi rút phiếu đang chờ của mình, hoặc chủ quán. Quản lý không xóa.
drop policy if exists phieu_rut on public.phieu;
create policy phieu_rut on public.phieu for delete to authenticated
  using ((nguoi_gui = auth.uid() and trang_thai = 'cho') or public.vai_tro() = 'chu');

-- 10f. Chốt ca theo quyền
drop policy if exists cc_doc on public.chot_ca;
create policy cc_doc on public.chot_ca for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','xem') or public.co_quyen('xem_dt')
         or (public.vai_tro() in ('truong_ca','nhan_vien') and nguoi_tao = auth.uid()));
drop policy if exists cc_them on public.chot_ca;
create policy cc_them on public.chot_ca for insert to authenticated
  with check (public.co_quyen('chot_ca'));
drop policy if exists cc_sua on public.chot_ca;
create policy cc_sua on public.chot_ca for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly')
         or (public.co_quyen('chot_ca') and nguoi_tao = auth.uid() and ngay = (now() at time zone 'Asia/Ho_Chi_Minh')::date))
  with check (public.co_quyen('chot_ca'));
drop policy if exists cc_xoa on public.chot_ca;
create policy cc_xoa on public.chot_ca for delete to authenticated using (public.vai_tro() = 'chu');

-- 10g. Thông báo đẩy cho trưởng ca
create or replace function public.dang_ky_push(p_endpoint text, p_p256dh text, p_auth text, p_thiet_bi text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null or public.vai_tro() not in ('chu','quan_ly','truong_ca','nhan_vien','xem') then
    raise exception 'Không có quyền';
  end if;
  if p_endpoint !~ '^https://' then raise exception 'endpoint không hợp lệ'; end if;
  insert into public.push_sub (endpoint, nguoi, p256dh, auth, thiet_bi)
  values (p_endpoint, auth.uid(), p_p256dh, p_auth, left(p_thiet_bi, 200))
  on conflict (endpoint) do update set nguoi = excluded.nguoi, p256dh = excluded.p256dh,
    auth = excluded.auth, thiet_bi = excluded.thiet_bi, tao_luc = now();
end $$;

-- 10h. Edge Function tai-khoan (service_role) cần sửa vai trò / quyền / tên
grant update (vai_tro, quyen, ten) on public.nguoi_dung to service_role;
