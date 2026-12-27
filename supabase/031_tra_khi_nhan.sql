-- 031: Nhận hàng được ghi "trả lại ngay" (hàng lỗi). Dòng trả hết có sl = 0, tra > 0: không cộng kho.
-- Chạy được nhiều lần. Cần đã chạy 016.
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
             where coalesce((x->>'sl')::numeric, 0) < 0
                or coalesce((x->>'tra')::numeric, 0) < 0
                or (coalesce((x->>'sl')::numeric, 0) = 0 and coalesce((x->>'tra')::numeric, 0) = 0)
                or not exists (select 1 from public.hang h where h.ma = x->>'ma')) then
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
