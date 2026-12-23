-- 020: Trưởng ca duyệt được yêu cầu hủy đơn POS; khoản chi của trưởng ca, nhân viên phải được duyệt;
-- đặt lại quyền mẫu của Trưởng ca và Nhân viên (chủ quán duyệt 2026-12-24). Chạy MỘT lần:
-- chạy lại sẽ ghi đè quyền mẫu mà chủ quán đã tự chỉnh sau đó.

-- 1. Hủy đơn POS: trưởng ca có quyền duyệt cũng duyệt được (vẫn không tự duyệt phiếu của mình)
drop policy if exists phieu_duyet on public.phieu;
create policy phieu_duyet on public.phieu for update to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or (public.vai_tro() = 'truong_ca' and public.co_quyen('duyet')))
  with check (public.vai_tro() in ('chu','quan_ly') or (public.vai_tro() = 'truong_ca' and public.co_quyen('duyet')));

-- 2. Quyền mẫu
create or replace function public.quyen_mac_dinh(p_vai_tro text) returns text[]
language sql immutable as $$
  select case p_vai_tro
    when 'truong_ca' then array['NH','XD','KK','HH','HD','TR','DH','chot_ca','duyet']
    when 'nhan_vien' then array['NH','XD','KK','HH','HD','DH','chot_ca']
    else '{}'::text[] end
$$;
update public.chuc_vu set quyen = public.quyen_mac_dinh(cap)
  where (ten = 'Trưởng ca' and cap = 'truong_ca') or (ten = 'Nhân viên' and cap = 'nhan_vien');

-- 3. Duyệt khoản chi
alter table public.thu_chi add column if not exists trang_thai text not null default 'ok'
  check (trang_thai in ('cho','ok','tuchoi'));
alter table public.thu_chi add column if not exists nguoi_duyet uuid references public.nguoi_dung(id) on delete set null;
alter table public.thu_chi add column if not exists duyet_luc timestamptz;
alter table public.thu_chi add column if not exists ly_do_duyet text;

create or replace function public.kiem_thu_chi() returns trigger
language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro();
begin
  if tg_op = 'INSERT' then
    new.nguoi := auth.uid(); new.luc := now();
    new.nguoi_duyet := null; new.duyet_luc := null; new.ly_do_duyet := null;
    new.trang_thai := case when new.loai = 'chi' and auth.uid() is not null and coalesce(r,'') not in ('chu','quan_ly')
                           then 'cho' else 'ok' end;
  else
    new.nguoi := old.nguoi; new.luc := old.luc;
    -- trạng thái duyệt chỉ đổi qua duyet_thu_chi (khóa ngoại gỡ người duyệt thì vẫn cho)
    if coalesce(current_setting('kho.duyet_chi', true),'') <> '1' and
       (new.trang_thai is distinct from old.trang_thai or new.duyet_luc is distinct from old.duyet_luc) then
      raise exception 'Chỉ duyệt khoản chi bằng nút Duyệt';
    end if;
  end if;
  new.ncc := nullif(trim(new.ncc), '');
  return new;
end $$;

create or replace function public.duyet_thu_chi(p_id uuid, p_ok boolean, p_ly_do text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r text := public.vai_tro(); t public.thu_chi;
begin
  if r is null or not (r in ('chu','quan_ly') or (r = 'truong_ca' and public.co_quyen('duyet'))) then
    raise exception 'Bạn không có quyền duyệt khoản chi';
  end if;
  select * into t from public.thu_chi where id = p_id for update;
  if not found then raise exception 'Không tìm thấy khoản chi'; end if;
  if t.trang_thai <> 'cho' and r <> 'chu' then raise exception 'Khoản này đã được xử lý'; end if;
  if t.nguoi = auth.uid() and r <> 'chu' then raise exception 'Không tự duyệt khoản của mình'; end if;
  if p_ok is null then raise exception 'Thiếu kết quả duyệt'; end if;
  if not p_ok and coalesce(trim(p_ly_do),'') = '' then raise exception 'Từ chối phải ghi lý do'; end if;
  perform set_config('kho.duyet_chi','1', true);
  update public.thu_chi set trang_thai = case when p_ok then 'ok' else 'tuchoi' end,
    nguoi_duyet = auth.uid(), duyet_luc = now(), ly_do_duyet = nullif(trim(p_ly_do),'')
    where id = p_id;
  perform set_config('kho.duyet_chi','', true);
end $$;
revoke all on function public.duyet_thu_chi(uuid, boolean, text) from public, anon;
grant execute on function public.duyet_thu_chi(uuid, boolean, text) to authenticated;

drop policy if exists thu_chi_doc on public.thu_chi;
create policy thu_chi_doc on public.thu_chi for select to authenticated
  using (public.vai_tro() in ('chu','quan_ly') or public.co_quyen('xem_dt') or nguoi = auth.uid()
         or (public.vai_tro() = 'truong_ca' and public.co_quyen('duyet') and (trang_thai = 'cho' or nguoi_duyet = auth.uid())));
