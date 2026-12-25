-- 029: sửa đơn đặt hàng đang chờ, và lịch sử đơn (sửa, huỷ, đóng, mở lại).
-- Chạy được nhiều lần. Cần đã chạy 016.

create table if not exists public.don_su_kien (
  id       bigint generated always as identity primary key,
  don_id   uuid not null references public.phieu(id) on delete cascade,
  luc      timestamptz not null default now(),
  nguoi    uuid references public.nguoi_dung(id) on delete set null,
  loai     text not null check (loai in ('sua','dong','mo','huy_mon','mo_mon')),
  ly_do    text,
  chi_tiet jsonb
);
create index if not exists don_su_kien_don on public.don_su_kien (don_id, luc);
alter table public.don_su_kien enable row level security;
revoke all on public.don_su_kien from anon, authenticated;
grant select on public.don_su_kien to authenticated, service_role;
drop policy if exists dsk_doc on public.don_su_kien;
create policy dsk_doc on public.don_su_kien for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly','truong_ca','nhan_vien','xem'));

-- Đóng cả đơn / huỷ món / mở lại: tự ghi vào lịch sử
create or replace function public.ghi_don_sk() returns trigger
language plpgsql security definer set search_path = public as $$
declare r jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
        d uuid := (r->>'don_id')::uuid; m jsonb; l text;
begin
  select dong into m from public.phieu where id = d;
  if m is null then return null; end if;   -- đơn đang bị xoá
  if tg_table_name = 'don_dong' then
    l := case when tg_op = 'DELETE' then 'mo' else 'dong' end;
    insert into public.don_su_kien (don_id, nguoi, loai, ly_do) values (d, auth.uid(), l, case when l = 'dong' then r->>'ly_do' end);
  else
    l := case when tg_op = 'DELETE' then 'mo_mon' else 'huy_mon' end;
    insert into public.don_su_kien (don_id, nguoi, loai, ly_do, chi_tiet)
    values (d, auth.uid(), l, case when l = 'huy_mon' then nullif(current_setting('app.ly_do', true), '') end, m->((r->>'k')::int));
  end if;
  return null;
end $$;
drop trigger if exists don_dong_sk on public.don_dong;
create trigger don_dong_sk after insert or update or delete on public.don_dong for each row execute function public.ghi_don_sk();
drop trigger if exists don_bo_sk on public.don_bo;
create trigger don_bo_sk after insert or delete on public.don_bo for each row execute function public.ghi_don_sk();

-- đơn đã đóng / món đã huỷ trước bản này
insert into public.don_su_kien (don_id, luc, nguoi, loai, ly_do)
select x.don_id, x.luc, x.nguoi, 'dong', x.ly_do from public.don_dong x
where not exists (select 1 from public.don_su_kien s where s.don_id = x.don_id);
insert into public.don_su_kien (don_id, luc, nguoi, loai, chi_tiet)
select x.don_id, x.luc, x.nguoi, 'huy_mon', p.dong->x.k from public.don_bo x join public.phieu p on p.id = x.don_id
where not exists (select 1 from public.don_su_kien s where s.don_id = x.don_id and s.loai = 'huy_mon');

-- như 015, thêm lối cho sua_don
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
  -- chỉ rpc sua_don bật cờ này, sau khi đã kiểm quyền và ghi lịch sử
  if old.loai = 'DH' and new.loai = 'DH' and new.trang_thai = old.trang_thai and current_setting('app.sua_don', true) = old.id::text then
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

-- Sửa đơn. p_truoc: các dòng người sửa đang thấy (chống ghi đè). p_dong: dòng mới, giữ nguyên thứ tự dòng cũ
-- (phiếu nhập nối theo thứ tự), chỉ đổi số lượng / giá và thêm món ở cuối. p_huy: dòng không giao nữa.
create or replace function public.sua_don(p_don uuid, p_truoc jsonb, p_dong jsonb, p_huy int[], p_ly_do text)
returns void language plpgsql security definer set search_path = public as $$
declare d public.phieu; r text := coalesce(public.vai_tro(), ''); n int; i int; k int;
        cu jsonb; moi jsonb; h public.hang; sl numeric; gia numeric; da numeric; kq jsonb := '[]';
        sua jsonb := '[]'; them jsonb := '[]'; chenh numeric := 0;
begin
  perform pg_advisory_xact_lock(hashtext('don:' || p_don::text));
  select * into d from public.phieu where id = p_don and loai = 'DH' for update;
  if d.id is null then raise exception 'Không tìm thấy đơn đặt hàng'; end if;
  if not (r = 'chu'
          or (r in ('quan_ly','truong_ca') and public.co_quyen('duyet') and d.nguoi_gui <> auth.uid())
          or (r <> '' and d.trang_thai = 'cho' and d.nguoi_gui = auth.uid())) then
    raise exception 'Bạn không sửa được đơn này. Nhờ chủ quán hoặc leader.';
  end if;
  if d.trang_thai not in ('ok','cho') then raise exception 'Đơn này đã bị từ chối'; end if;
  if exists (select 1 from public.don_dong x left join public.phieu p on p.id = x.nhap_id
             where x.don_id = p_don and (x.nhap_id is null or p.trang_thai <> 'tuchoi')) then
    raise exception 'Đơn này đã đóng'; end if;
  if coalesce(trim(p_ly_do), '') = '' then raise exception 'Ghi lý do sửa đơn'; end if;
  if d.dong is distinct from p_truoc then raise exception 'Đơn này vừa được sửa. Mở lại đơn để xem số mới.'; end if;
  n := jsonb_array_length(d.dong);
  if jsonb_typeof(p_dong) is distinct from 'array' or jsonb_array_length(p_dong) < n then
    raise exception 'Không được bỏ dòng, chỉ đánh dấu không giao nữa'; end if;

  for i in 0 .. jsonb_array_length(p_dong) - 1 loop
    moi := p_dong->i;
    sl := (moi->>'sl')::numeric; gia := coalesce((moi->>'don_gia')::numeric, 0);
    if sl is null or sl <= 0 then raise exception 'Số lượng phải lớn hơn 0'; end if;
    if gia < 0 then raise exception 'Giá không hợp lệ'; end if;
    if i < n then
      cu := d.dong->i;
      select coalesce(sum((x->>'sl')::numeric), 0) into da from public.phieu p cross join lateral jsonb_array_elements(p.dong) x
        where p.don_id = p_don and p.trang_thai <> 'tuchoi' and (x->>'k')::int = i;
      if sl < da then raise exception '% đã nhận %, không đặt ít hơn được', cu->>'ten', da; end if;
      if sl <> (cu->>'sl')::numeric or gia <> coalesce((cu->>'don_gia')::numeric, 0) then
        sua := sua || jsonb_build_object('ten', cu->>'ten', 'dvt', cu->>'dvt', 'sl_cu', cu->'sl', 'sl_moi', sl,
                                         'gia_cu', coalesce(cu->'don_gia', '0'), 'gia_moi', gia);
        chenh := chenh + sl * gia - (cu->>'sl')::numeric * coalesce((cu->>'don_gia')::numeric, 0);
        cu := cu || jsonb_build_object('sl', sl);
        cu := case when gia > 0 then cu || jsonb_build_object('don_gia', gia) else cu - 'don_gia' end;
      end if;
      kq := kq || jsonb_build_array(cu);
    else
      select * into h from public.hang where ma = moi->>'ma';
      if h.ma is null then raise exception 'Món thêm vào chưa có trong Hàng hóa'; end if;
      cu := jsonb_build_object('ma', h.ma, 'ten', h.ten, 'nhom', h.nhom, 'dvt', coalesce(h.dvt, ''), 'sl', sl, 'ghi_chu', '');
      if gia > 0 then cu := cu || jsonb_build_object('don_gia', gia); end if;
      kq := kq || jsonb_build_array(cu);
      them := them || jsonb_build_object('ten', h.ten, 'dvt', h.dvt, 'sl', sl, 'gia', gia);
      chenh := chenh + sl * gia;
    end if;
  end loop;
  if sua = '[]' and them = '[]' and coalesce(cardinality(p_huy), 0) = 0 then raise exception 'Chưa thay đổi gì'; end if;

  if sua <> '[]' or them <> '[]' then
    perform set_config('app.sua_don', p_don::text, true);
    update public.phieu set dong = kq, tien = greatest(0, round(coalesce(tien, 0) + chenh)) where id = p_don;
    perform set_config('app.sua_don', '', true);
    insert into public.don_su_kien (don_id, nguoi, loai, ly_do, chi_tiet)
    values (p_don, auth.uid(), 'sua', trim(p_ly_do), jsonb_build_object('sua', sua, 'them', them,
            'tien_cu', d.tien, 'tien_moi', greatest(0, round(coalesce(d.tien, 0) + chenh))));
  end if;

  perform set_config('app.ly_do', trim(p_ly_do), true);
  foreach k in array coalesce(p_huy, '{}') loop
    if k < 0 or k >= jsonb_array_length(kq) then raise exception 'Dòng huỷ không hợp lệ'; end if;
    insert into public.don_bo (don_id, k, nguoi) values (p_don, k, auth.uid()) on conflict do nothing;
  end loop;
  perform set_config('app.ly_do', '', true);
end $$;
revoke all on function public.sua_don(uuid, jsonb, jsonb, int[], text) from public, anon;
grant execute on function public.sua_don(uuid, jsonb, jsonb, int[], text) to authenticated;
